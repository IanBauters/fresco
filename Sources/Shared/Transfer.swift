// Fresco — file transfer on its own TCP connection, so video data never delays control messages.
//
// Conductor → node: JSON TransferHeader. Node → conductor: JSON TransferReply (accept or refuse).
// Conductor → node: data frames of 1 MiB (max 4 in flight), then an end frame.
// Node → conductor: JSON TransferReply after it checked size and SHA-256.
import Foundation
import Network
import CryptoKit

struct TransferFailure: Error, CustomStringConvertible {
    var description: String
    init(_ d: String) { description = d }
}

// MARK: - Sender (conductor)

final class TransferSender {
    static let chunkSize = 1 << 20
    static let window = 4
    static let stallTimeout: Double = 20

    private enum Stage { case connecting, waitingAccept, streaming, waitingResult, done }

    private let queue: DispatchQueue
    private let link: FrameLink
    private let header: TransferHeader
    private let fileURL: URL
    private var handle: FileHandle?
    private var stage = Stage.connecting
    private var inFlight = 0
    private var sent: Int64 = 0
    private var reachedEOF = false
    private var lastProgress = hostNow()
    private var watchdog: DispatchSourceTimer?

    var onProgress: ((Int64) -> Void)?
    var onDone: ((Result<Void, TransferFailure>) -> Void)?

    init(endpoint: NWEndpoint, header: TransferHeader, fileURL: URL) {
        queue = DispatchQueue(label: "fresco.transfer.send", qos: .userInitiated)
        let params = NWParameters.tcp
        params.includePeerToPeer = false
        link = FrameLink(NWConnection(to: endpoint, using: params), queue: queue)
        self.header = header
        self.fileURL = fileURL
    }

    func start() {
        queue.async { [self] in
            do {
                handle = try FileHandle(forReadingFrom: fileURL)
            } catch {
                finish(.failure(TransferFailure("cannot read \(fileURL.lastPathComponent)")))
                return
            }
            link.onReady = { [weak self] in
                guard let self else { return }
                self.stage = .waitingAccept
                self.link.send(json: self.header)
            }
            link.onFrame = { [weak self] kind, data in self?.handleFrame(kind, data) }
            link.onClose = { [weak self] in
                guard let self, self.stage != .done else { return }
                self.finish(.failure(TransferFailure("connection lost")))
            }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 2, repeating: 2)
            t.setEventHandler { [weak self] in
                guard let self, self.stage != .done else { return }
                if hostNow() - self.lastProgress > TransferSender.stallTimeout {
                    self.finish(.failure(TransferFailure("transfer stalled")))
                }
            }
            t.resume()
            watchdog = t
            link.start()
        }
    }

    func cancel() {
        queue.async { [self] in finish(.failure(TransferFailure("cancelled"))) }
    }

    private func handleFrame(_ kind: FrameKind, _ data: Data) {
        guard kind == .json, let reply = JSON.decode(TransferReply.self, data) else { return }
        lastProgress = hostNow()
        switch stage {
        case .waitingAccept:
            if reply.ok {
                stage = .streaming
                pump()
            } else {
                finish(.failure(TransferFailure(reply.error ?? "refused")))
            }
        case .waitingResult:
            finish(reply.ok ? .success(()) : .failure(TransferFailure(reply.error ?? "verification failed")))
        default:
            break
        }
    }

    /// Keeps up to `window` chunks queued; reads the next chunk only when one has been handed to the network.
    private func pump() {
        guard stage == .streaming, let handle else { return }
        while inFlight < TransferSender.window && !reachedEOF {
            let chunk: Data?
            do {
                chunk = try autoreleasepool { try handle.read(upToCount: TransferSender.chunkSize) }
            } catch {
                finish(.failure(TransferFailure("read error")))
                return
            }
            guard let chunk, !chunk.isEmpty else {
                reachedEOF = true
                break
            }
            inFlight += 1
            let n = Int64(chunk.count)
            link.send(kind: .data, payload: chunk) { [weak self] ok in
                self?.queue.async {
                    guard let self else { return }
                    self.inFlight -= 1
                    guard ok else {
                        self.finish(.failure(TransferFailure("send failed")))
                        return
                    }
                    self.sent += n
                    self.lastProgress = hostNow()
                    self.onProgress?(self.sent)
                    self.pump()
                }
            }
        }
        if reachedEOF && inFlight == 0 && stage == .streaming {
            stage = .waitingResult
            link.send(kind: .end, payload: Data())
        }
    }

    private func finish(_ result: Result<Void, TransferFailure>) {
        guard stage != .done else { return }
        stage = .done
        watchdog?.cancel()
        watchdog = nil
        try? handle?.close()
        handle = nil
        link.close()
        let done = onDone
        onDone = nil
        onProgress = nil
        done?(result)
    }
}

// MARK: - Receiver (node)

final class TransferReceiver {
    private let link: FrameLink
    private let library: MediaLibrary
    private let header: TransferHeader
    private let name: String
    private let partURL: URL
    private var handle: FileHandle?
    private var hasher = SHA256()
    private var received: Int64 = 0
    private var lastReport: Int64 = 0
    private var finished = false

    var onProgress: ((TransferProgress?) -> Void)?
    var onFinished: ((Bool) -> Void)?

    /// Safety margin kept free on the node's disk.
    static let reserveBytes: Int64 = 4 << 30

    /// Checks the header and opens the temporary file. Returns an error text if the transfer must be refused.
    static func make(link: FrameLink, header: TransferHeader, library: MediaLibrary) -> (TransferReceiver?, String?) {
        guard let name = MediaName.sanitize(header.name) else { return (nil, "bad file name") }
        guard header.size > 0, header.size < (1 << 40) else { return (nil, "bad size") }
        guard header.sha256.count == 64 else { return (nil, "bad hash") }
        guard library.freeSpace - header.size > reserveBytes else { return (nil, "not enough disk space") }
        let part = library.incomingURL(for: name)
        try? FileManager.default.removeItem(at: part)
        guard FileManager.default.createFile(atPath: part.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: part) else { return (nil, "cannot write file") }
        let r = TransferReceiver(link: link, header: header, library: library, name: name, partURL: part, handle: handle)
        return (r, nil)
    }

    private init(link: FrameLink, header: TransferHeader, library: MediaLibrary, name: String, partURL: URL, handle: FileHandle) {
        self.link = link
        self.header = header
        self.library = library
        self.name = name
        self.partURL = partURL
        self.handle = handle
    }

    func handle(_ kind: FrameKind, _ data: Data) {
        guard !finished else { return }
        switch kind {
        case .data:
            received += Int64(data.count)
            guard received <= header.size else {
                fail("more data than announced")
                return
            }
            do {
                try handle?.write(contentsOf: data)
            } catch {
                fail("disk write failed")
                return
            }
            hasher.update(data: data)
            if received - lastReport >= 16 << 20 || received == header.size {
                lastReport = received
                onProgress?(TransferProgress(name: name, received: received, total: header.size))
            }
        case .end:
            complete()
        case .json:
            break
        }
    }

    /// The connection closed before the end frame.
    func connectionLost() {
        guard !finished else { return }
        finished = true
        cleanUp()
        onProgress?(nil)
        onFinished?(false)
    }

    private func complete() {
        try? handle?.synchronize()
        try? handle?.close()
        handle = nil
        let hash = Hashing.hex(hasher.finalize())
        guard received == header.size else {
            fail("size mismatch")
            return
        }
        guard hash == header.sha256.lowercased() else {
            fail("checksum mismatch")
            return
        }
        do {
            try library.commit(partURL: partURL, name: name, hash: hash, size: received)
        } catch {
            fail("cannot store file")
            return
        }
        finished = true
        link.send(json: TransferReply(ok: true, error: nil))
        onProgress?(nil)
        onFinished?(true)
    }

    private func fail(_ reason: String) {
        guard !finished else { return }
        finished = true
        cleanUp()
        link.send(json: TransferReply(ok: false, error: reason)) { [weak link = self.link] _ in link?.close() }
        onProgress?(nil)
        onFinished?(false)
    }

    private func cleanUp() {
        try? handle?.close()
        handle = nil
        try? FileManager.default.removeItem(at: partURL)
    }
}
