// Fresco — network side of the conductor: finds nodes, keeps them in the wanted state, sends files.
// Runs on its own queue. The UI talks to it with small value types only.
import Foundation
import Network

/// What the UI sees of one node connection.
struct EngineNode: Equatable {
    var serviceName: String
    var nodeID: String?
    var connected: Bool          // control link up and accepted
    var rejected: String?        // "owned" or "locked" when the node refuses us
    var status: NodeStatus?
    var statusAge: Double        // seconds since the last status
}

final class ConductorEngine {
    let queue = DispatchQueue(label: "fresco.engine", qos: .userInitiated)
    let clockServer = ClockServer()
    let token: String
    let conductorName: String

    private final class Link {
        let serviceName: String
        let endpoint: NWEndpoint
        let frame: FrameLink
        var ready = false
        var takeOver = false
        var nodeID: String?
        var status: NodeStatus?
        var rejected: String?
        var lastStatus = 0.0
        var sentSetup: NodeSetup?
        var sentProgram: Program?
        var sentOverlay: Overlay?
        var sentLock: Bool?

        init(serviceName: String, endpoint: NWEndpoint, frame: FrameLink) {
            self.serviceName = serviceName
            self.endpoint = endpoint
            self.frame = frame
        }
    }

    private var browser: NWBrowser?
    private var services: [String: NWEndpoint] = [:]
    private var links: [String: Link] = [:]
    private var takeOverRequests: Set<String> = []
    private var timer: DispatchSourceTimer?
    private var publishScheduled = false
    private var transfers: [String: TransferSender] = [:]

    // Wanted state, by node ID
    private var setups: [String: NodeSetup] = [:]
    private var programs: [String: Program]?     // nil: leave the nodes' programs alone
    private var overlays: [String: Overlay] = [:]
    private var lock: Bool?                      // nil: leave the nodes' lock alone

    /// Called on the main queue with a fresh snapshot, at most 5 times a second.
    var onUpdate: (([EngineNode]) -> Void)?

    init(token: String, conductorName: String) {
        self.token = token
        self.conductorName = conductorName
    }

    func start() {
        clockServer.start()
        queue.async { [self] in
            let params = NWParameters.tcp
            params.includePeerToPeer = false
            let b = NWBrowser(for: .bonjour(type: Fresco.bonjourType, domain: nil), using: params)
            b.browseResultsChangedHandler = { [weak self] results, _ in
                guard let self else { return }
                var map: [String: NWEndpoint] = [:]
                for r in results {
                    if case .service(let name, _, _, _) = r.endpoint { map[name] = r.endpoint }
                }
                self.services = map
                self.connectMissing()
                self.schedulePublish()
            }
            b.stateUpdateHandler = { state in
                if case .failed(let e) = state { NSLog("Fresco: Bonjour browse failed: \(e)") }
            }
            b.start(queue: queue)
            browser = b

            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 1, repeating: 1)
            t.setEventHandler { [weak self] in
                guard let self else { return }
                self.connectMissing()
                self.schedulePublish()
            }
            t.resume()
            timer = t
        }
    }

    // MARK: - Wanted state (call from any thread)

    func setSetups(_ s: [String: NodeSetup]) {
        queue.async { [self] in setups = s; syncAll() }
    }

    func setPrograms(_ p: [String: Program]) {
        queue.async { [self] in programs = p; syncAll() }
    }

    func setOverlays(_ o: [String: Overlay]) {
        queue.async { [self] in overlays = o; syncAll() }
    }

    func setLock(_ l: Bool) {
        queue.async { [self] in lock = l; syncAll() }
    }

    func takeOver(serviceName: String) {
        queue.async { [self] in
            takeOverRequests.insert(serviceName)
            links[serviceName]?.frame.close()
        }
    }

    func deleteMedia(nodeID: String, files: [String]) {
        queue.async { [self] in
            guard let l = links.values.first(where: { $0.nodeID == nodeID && $0.ready }) else { return }
            l.frame.send(json: Message(type: "deleteMedia", files: files))
        }
    }

    // MARK: - Connections

    private func connectMissing() {
        for (name, endpoint) in services where links[name] == nil {
            connect(serviceName: name, endpoint: endpoint)
        }
        // Drop links whose node stopped talking (keepalive also closes dead sockets).
        for l in links.values where l.ready && l.lastStatus > 0 && hostNow() - l.lastStatus > 6 {
            l.frame.close()
        }
    }

    private func connect(serviceName: String, endpoint: NWEndpoint) {
        let params = NWParameters.tcp
        params.includePeerToPeer = false
        if let tcp = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcp.noDelay = true
            tcp.enableKeepalive = true
            tcp.keepaliveIdle = 5
            tcp.keepaliveInterval = 2
            tcp.keepaliveCount = 3
            tcp.connectionTimeout = 5
        }
        let frame = FrameLink(NWConnection(to: endpoint, using: params), queue: queue)
        let link = Link(serviceName: serviceName, endpoint: endpoint, frame: frame)
        link.takeOver = takeOverRequests.remove(serviceName) != nil
        links[serviceName] = link
        frame.onReady = { [weak self, weak link] in
            guard let self, let link else { return }
            link.frame.send(json: Message(type: "hello", hello: Hello(token: self.token, conductorName: self.conductorName,
                                                                       clockPort: Fresco.clockPort, takeOver: link.takeOver)))
        }
        frame.onFrame = { [weak self, weak link] kind, data in
            guard let self, let link, kind == .json, let m = JSON.decode(Message.self, data) else { return }
            self.handle(m, from: link)
        }
        frame.onClose = { [weak self, weak link] in
            guard let self, let link, self.links[link.serviceName] === link else { return }
            self.links[link.serviceName] = nil
            self.schedulePublish()
        }
        frame.start()
    }

    private func handle(_ m: Message, from link: Link) {
        switch m.type {
        case "status":
            guard let s = m.status else { return }
            let first = !link.ready
            link.status = s
            link.nodeID = s.id
            link.rejected = nil
            link.lastStatus = hostNow()
            if first {
                link.ready = true
                link.sentSetup = nil
                link.sentProgram = nil
                link.sentOverlay = nil
                link.sentLock = nil
                // Another link for the same node (renamed Mac, stale service): keep only this one.
                for other in links.values where other !== link && other.nodeID == s.id { other.frame.close() }
                sync(link)
            }
            schedulePublish()
        case "reject":
            link.rejected = m.reason ?? "owned"
            link.ready = false
            schedulePublish()
        default:
            break
        }
    }

    // MARK: - Sending wanted state

    private func syncAll() {
        for l in links.values where l.ready { sync(l) }
    }

    /// Sends only what changed since the last message to this node. Lock goes first, so a
    /// node is locked before it starts playing.
    private func sync(_ l: Link) {
        guard l.ready, let id = l.nodeID else { return }
        if let lock, l.sentLock != lock {
            l.frame.send(json: Message(type: "lock", lock: lock))
            l.sentLock = lock
        }
        let setup = setups[id] ?? NodeSetup.empty
        if l.sentSetup != setup {
            l.frame.send(json: Message(type: "setup", setup: setup))
            l.sentSetup = setup
        }
        if let programs {
            let program = programs[id] ?? Program.black
            if l.sentProgram != program {
                l.frame.send(json: Message(type: "program", program: program))
                l.sentProgram = program
            }
        }
        let overlay = overlays[id] ?? Overlay.none
        if l.sentOverlay != overlay {
            l.frame.send(json: Message(type: "overlay", overlay: overlay))
            l.sentOverlay = overlay
        }
    }

    // MARK: - Snapshots for the UI

    private func schedulePublish() {
        guard !publishScheduled else { return }
        publishScheduled = true
        queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.publishScheduled = false
            let now = hostNow()
            var nodes = self.links.values.map {
                EngineNode(serviceName: $0.serviceName, nodeID: $0.nodeID, connected: $0.ready, rejected: $0.rejected,
                           status: $0.status, statusAge: $0.lastStatus > 0 ? now - $0.lastStatus : 99)
            }
            for name in self.services.keys where self.links[name] == nil {
                nodes.append(EngineNode(serviceName: name, nodeID: nil, connected: false, rejected: nil, status: nil, statusAge: 99))
            }
            let cb = self.onUpdate
            DispatchQueue.main.async { cb?(nodes) }
        }
    }

    // MARK: - File transfer

    /// Sends a file to a node. Callbacks arrive on the main queue.
    func send(file url: URL, name: String, hash: String, size: Int64, to nodeID: String,
              progress: @escaping (Double) -> Void, done: @escaping (String?) -> Void) {
        queue.async { [self] in
            guard let link = links.values.first(where: { $0.nodeID == nodeID && $0.ready }) else {
                DispatchQueue.main.async { done("not connected") }
                return
            }
            transfers[nodeID]?.cancel()
            let header = TransferHeader(token: token, name: name, size: size, sha256: hash)
            let sender = TransferSender(endpoint: link.endpoint, header: header, fileURL: url)
            transfers[nodeID] = sender
            var lastReport = 0.0
            sender.onProgress = { sent in
                let now = hostNow()
                guard now - lastReport > 0.25 else { return }
                lastReport = now
                let f = Double(sent) / Double(max(size, 1))
                DispatchQueue.main.async { progress(f) }
            }
            sender.onDone = { [weak self] result in
                self?.queue.async { self?.transfers[nodeID] = nil }
                let error: String?
                switch result {
                case .success: error = nil
                case .failure(let e): error = e.description
                }
                DispatchQueue.main.async { done(error) }
            }
            sender.start()
        }
    }

    func cancelTransfers() {
        queue.async { [self] in
            for t in transfers.values { t.cancel() }
            transfers.removeAll()
        }
    }
}
