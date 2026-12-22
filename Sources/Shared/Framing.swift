// Fresco — length-prefixed frames over a TCP connection.
//
// Frame: [UInt32 big-endian payload length][UInt8 kind][payload]
// Kinds: 1 = JSON message, 2 = file data, 3 = end of file.
// Frames larger than `maxPayload` close the connection (protects against bad or hostile peers).
import Foundation
import Network

enum FrameKind: UInt8 {
    case json = 1
    case data = 2
    case end = 3
}

enum FrameCodec {
    static let headerSize = 5
    static let maxPayload = 4 << 20

    static func header(kind: FrameKind, length: Int) -> Data {
        let n = UInt32(length)
        return Data([UInt8(n >> 24 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF), kind.rawValue])
    }

    /// Returns kind and payload length, or nil if the header is not acceptable.
    static func parseHeader(_ bytes: [UInt8]) -> (FrameKind, Int)? {
        guard bytes.count == headerSize, let kind = FrameKind(rawValue: bytes[4]) else { return nil }
        let n = Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
        guard n <= maxPayload else { return nil }
        return (kind, n)
    }

    static func frame(kind: FrameKind, payload: Data) -> Data {
        var d = header(kind: kind, length: payload.count)
        d.append(payload)
        return d
    }
}

final class FrameLink {
    let connection: NWConnection
    let queue: DispatchQueue
    private var closed = false

    var onReady: (() -> Void)?
    var onFrame: ((FrameKind, Data) -> Void)?
    var onClose: (() -> Void)?

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    var isClosed: Bool { closed }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.onReady?()
            case .failed, .waiting, .cancelled: self.close()
            default: break
            }
        }
        connection.start(queue: queue)
        readHeader()
    }

    private func readHeader() {
        connection.receive(minimumIncompleteLength: FrameCodec.headerSize, maximumLength: FrameCodec.headerSize) { [weak self] data, _, _, error in
            guard let self, !self.closed else { return }
            guard error == nil, let data, data.count == FrameCodec.headerSize,
                  let parsed = FrameCodec.parseHeader([UInt8](data)) else {
                self.close()
                return
            }
            let kind = parsed.0, length = parsed.1
            if length == 0 {
                self.onFrame?(kind, Data())
                self.readHeader()
            } else {
                self.readBody(kind: kind, length: length)
            }
        }
    }

    private func readBody(kind: FrameKind, length: Int) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] data, _, _, error in
            guard let self, !self.closed else { return }
            guard error == nil, let data, data.count == length else {
                self.close()
                return
            }
            self.onFrame?(kind, data)
            self.readHeader()
        }
    }

    func send(kind: FrameKind, payload: Data, completion: ((Bool) -> Void)? = nil) {
        guard !closed else {
            completion?(false)
            return
        }
        connection.send(content: FrameCodec.frame(kind: kind, payload: payload), completion: .contentProcessed { error in
            completion?(error == nil)
        })
    }

    func send<T: Encodable>(json value: T, completion: ((Bool) -> Void)? = nil) {
        guard let data = JSON.encode(value) else {
            completion?(false)
            return
        }
        send(kind: .json, payload: data, completion: completion)
    }

    func close() {
        if closed { return }
        closed = true
        connection.cancel()
        onClose?()
        onClose = nil
        onFrame = nil
        onReady = nil
    }
}
