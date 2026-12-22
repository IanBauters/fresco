// Fresco Node — Bonjour service, conductor ownership, control link and file reception.
import Foundation
import Network
import SystemConfiguration
import IOKit

enum NodeIdentity {
    /// Stable ID of this Mac for Fresco: the hardware UUID. It stays the same when the Mac is renamed,
    /// and it is different on every Mac, also when a disk image was cloned to several Macs.
    static let id: String = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }
        if service != 0,
           let value = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
           !value.isEmpty {
            return value
        }
        let key = "NodeID"
        if let s = UserDefaults.standard.string(forKey: key), !s.isEmpty { return s }
        let s = UUID().uuidString
        UserDefaults.standard.set(s, forKey: key)
        return s
    }()

    /// Name shown in Fresco. Override: defaults write be.filmwright.fresco.node NodeName "Fresco-03"
    static let name: String = {
        if let n = UserDefaults.standard.string(forKey: "NodeName"), !n.isEmpty { return n }
        if let n = SCDynamicStoreCopyComputerName(nil, nil) as String?, !n.isEmpty { return n }
        return ProcessInfo.processInfo.hostName
    }()
}

final class NodeNetwork {
    let clock = ClockClient()
    let library: MediaLibrary
    private let queue = DispatchQueue(label: "fresco.node.net", qos: .userInitiated)
    private var listener: NWListener?
    private var control: FrameLink?
    private var receiving: TransferReceiver?
    private var receivingLink: FrameLink?
    /// Every open connection, so it stays alive until it closes.
    private var connections: [ObjectIdentifier: FrameLink] = [:]
    private var ownerToken: String?
    private let lockedFlag = Locked(false)
    private let connectedName = Locked<String?>(nil)
    private let incoming = Locked<TransferProgress?>(nil)
    private let rejected = Locked(false)

    // Called on the network queue.
    var onSetup: ((NodeSetup) -> Void)?
    var onProgram: ((Program) -> Void)?
    var onOverlay: ((Overlay) -> Void)?
    var onLock: ((Bool) -> Void)?
    var onDeleteMedia: (([String]) -> Void)?
    var onMediaChanged: (() -> Void)?

    init(library: MediaLibrary) {
        self.library = library
        ownerToken = UserDefaults.standard.string(forKey: "OwnerToken")
    }

    /// Name of the conductor that controls this node, nil if none is connected.
    var conductorName: String? { connectedName.get() }
    var transferProgress: TransferProgress? { incoming.get() }
    var isRejected: Bool { rejected.get() }

    /// The node does not accept a new owner while it is locked.
    func setLocked(_ v: Bool) { lockedFlag.set(v) }

    func start() {
        queue.async { self.startListener() }
    }

    private func startListener() {
        do {
            let params = NWParameters.tcp
            params.includePeerToPeer = false
            if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
                tcp.noDelay = true
                tcp.enableKeepalive = true
                tcp.keepaliveIdle = 5
                tcp.keepaliveInterval = 2
                tcp.keepaliveCount = 3
            }
            let l = try NWListener(using: params)
            l.service = NWListener.Service(name: NodeIdentity.name, type: Fresco.bonjourType)
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                if case .failed(let error) = state {
                    NSLog("Fresco: listener failed (\(error)), restarting")
                    self.listener?.cancel()
                    self.listener = nil
                    self.queue.asyncAfter(deadline: .now() + 2) { self.startListener() }
                }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            NSLog("Fresco: cannot listen: \(error)")
            queue.asyncAfter(deadline: .now() + 2) { self.startListener() }
        }
    }

    /// Each connection gets its own queue, so a file transfer never delays control messages.
    private func accept(_ c: NWConnection) {
        let connQueue = DispatchQueue(label: "fresco.node.conn", qos: .userInitiated)
        let link = FrameLink(c, queue: connQueue)
        let key = ObjectIdentifier(link)
        queue.async { self.connections[key] = link }
        link.onClose = { [weak self] in self?.queue.async { self?.connectionClosed(key) } }
        var identified = false
        link.onFrame = { [weak self, weak link] kind, data in
            guard let self, let link else { return }
            if !identified {
                identified = true
                if kind == .json, let header = JSON.decode(TransferHeader.self, data) {
                    self.queue.async { self.beginTransfer(link: link, header: header) }
                    return
                }
            }
            guard kind == .json, let m = JSON.decode(Message.self, data) else { return }
            self.queue.async { self.handle(m, from: link) }
        }
        link.start()
    }

    // MARK: control

    private func handle(_ m: Message, from link: FrameLink) {
        if m.type == "hello", let hello = m.hello {
            accept(hello: hello, from: link)
            return
        }
        guard link === control else { return }
        switch m.type {
        case "setup": if let s = m.setup { onSetup?(s) }
        case "program": if let p = m.program { onProgram?(p) }
        case "overlay": if let o = m.overlay { onOverlay?(o) }
        case "lock": if let l = m.lock { onLock?(l) }
        case "deleteMedia": if let f = m.files { onDeleteMedia?(f) }
        default: break
        }
    }

    private func accept(hello: Hello, from link: FrameLink) {
        let allowed: Bool
        if ownerToken == nil || ownerToken == hello.token {
            allowed = true
        } else {
            allowed = hello.takeOver && !lockedFlag.get()
        }
        guard allowed else {
            rejected.set(true)
            link.send(json: Message(type: "reject", reason: lockedFlag.get() ? "locked" : "owned"))
            return
        }
        if ownerToken != hello.token {
            ownerToken = hello.token
            UserDefaults.standard.set(hello.token, forKey: "OwnerToken")
        }
        rejected.set(false)
        if let old = control, old !== link { old.close() }
        control = link
        connectedName.set(hello.conductorName)
        if case .hostPort(let host, _) = link.connection.endpoint {
            clock.start(host: host, port: hello.clockPort)
        }
    }

    private func connectionClosed(_ key: ObjectIdentifier) {
        guard let link = connections.removeValue(forKey: key) else { return }
        if control === link {
            control = nil
            connectedName.set(nil)
        }
        if receivingLink === link {
            receiving?.connectionLost()
            receiving = nil
            receivingLink = nil
            incoming.set(nil)
        }
    }

    func send(status: NodeStatus) {
        queue.async {
            var s = status
            if self.rejected.get() && self.control == nil { s.ownership = .other }
            self.control?.send(json: Message(type: "status", status: s))
        }
    }

    // MARK: transfer

    private func beginTransfer(link: FrameLink, header: TransferHeader) {
        guard let owner = ownerToken, header.token == owner, control != nil else {
            link.send(json: TransferReply(ok: false, error: "not the owner")) { [weak link] _ in link?.close() }
            return
        }
        guard receiving == nil else {
            link.send(json: TransferReply(ok: false, error: "busy")) { [weak link] _ in link?.close() }
            return
        }
        guard !lockedFlag.get() else {
            link.send(json: TransferReply(ok: false, error: "locked")) { [weak link] _ in link?.close() }
            return
        }
        let (receiver, error) = TransferReceiver.make(link: link, header: header, library: library)
        guard let receiver else {
            link.send(json: TransferReply(ok: false, error: error ?? "refused")) { [weak link] _ in link?.close() }
            return
        }
        receiving = receiver
        receivingLink = link
        receiver.onProgress = { [weak self] p in self?.incoming.set(p) }
        receiver.onFinished = { [weak self] ok in
            self?.queue.async {
                guard let self else { return }
                self.receiving = nil
                self.receivingLink = nil
                self.incoming.set(nil)
                if ok { self.onMediaChanged?() }
            }
        }
        // Data frames are handled on the connection's own queue (disk writes never block control).
        link.onFrame = { [weak receiver] kind, data in receiver?.handle(kind, data) }
        incoming.set(TransferProgress(name: header.name, received: 0, total: header.size))
        link.send(json: TransferReply(ok: true, error: nil))
    }
}
