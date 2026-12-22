// Fresco — show state on the MacBook: layout, alignment, master video, prepare, play, lock.
import Foundation
import AppKit
import SwiftUI
import SystemConfiguration

struct RenderRecord: Codable, Equatable {
    var file: String             // file name on the node
    var path: String             // file on this Mac
    var hash: String
    var size: Int64
    var fileRect: CanvasRect
    var masterSignature: String
    var codec: String
}

struct ShowDocument: Codable {
    var token: String
    var canvasWidth = 5800.0
    var canvasHeight = 3400.0
    var blendGamma = 2.2
    var blendCurve = 1.0
    var order: [String] = []
    var nodes: [String: NodeConfig] = [:]
    var names: [String: String] = [:]
    var arrangeCols = 2
    var arrangeRows = 2
    var arrangeOverlap = 15.0
    var masterPath: String?
    var masterInfo: MasterInfo?
    var masterSignature: String?
    var renders: [String: RenderRecord] = [:]
    var loop = false
    var frameBlend = false
    var design = DesignDocument()

    init(token: String) { self.token = token }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        token = try c.decode(String.self, forKey: .token)
        canvasWidth = try c.decodeIfPresent(Double.self, forKey: .canvasWidth) ?? 5800
        canvasHeight = try c.decodeIfPresent(Double.self, forKey: .canvasHeight) ?? 3400
        blendGamma = try c.decodeIfPresent(Double.self, forKey: .blendGamma) ?? 2.2
        blendCurve = try c.decodeIfPresent(Double.self, forKey: .blendCurve) ?? 1
        order = try c.decodeIfPresent([String].self, forKey: .order) ?? []
        nodes = try c.decodeIfPresent([String: NodeConfig].self, forKey: .nodes) ?? [:]
        names = try c.decodeIfPresent([String: String].self, forKey: .names) ?? [:]
        arrangeCols = try c.decodeIfPresent(Int.self, forKey: .arrangeCols) ?? 2
        arrangeRows = try c.decodeIfPresent(Int.self, forKey: .arrangeRows) ?? 2
        arrangeOverlap = try c.decodeIfPresent(Double.self, forKey: .arrangeOverlap) ?? 15
        masterPath = try c.decodeIfPresent(String.self, forKey: .masterPath)
        masterInfo = try c.decodeIfPresent(MasterInfo.self, forKey: .masterInfo)
        masterSignature = try c.decodeIfPresent(String.self, forKey: .masterSignature)
        renders = try c.decodeIfPresent([String: RenderRecord].self, forKey: .renders) ?? [:]
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop) ?? false
        frameBlend = try c.decodeIfPresent(Bool.self, forKey: .frameBlend) ?? false
        design = (try? c.decodeIfPresent(DesignDocument.self, forKey: .design)) ?? DesignDocument()
        order = order.filter { nodes[$0] != nil }
    }
}

enum ShowMode: Equatable {
    case black
    case pattern(String)
    case armed
    case playing(start: Double)
}

enum PreparePhase: Equatable {
    case idle
    case rendering(Double)
    case sending
    case done(String)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .rendering, .sending: return true
        default: return false
        }
    }
}

struct AlertInfo: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var confirm: String? = nil
    var destructive = false
    var action: (() -> Void)? = nil
}

/// One row in the node list.
struct NodeRow: Identifiable, Equatable {
    var id: String
    var number: Int
    var name: String
    var hue: Double
    var engine: EngineNode?

    var connected: Bool { engine?.connected ?? false }
    var status: NodeStatus? { engine?.status }
    var stale: Bool { (engine?.statusAge ?? 99) > 3 }
}

@MainActor
final class ShowModel: ObservableObject {
    @Published var doc: ShowDocument
    @Published private(set) var engineNodes: [EngineNode] = []
    @Published var selectedID: String? { didSet { selectedPoint = -1; schedulePush() } }
    @Published var selectedPoint = -1 { didSet { schedulePush() } }
    @Published var warpOnProjector = false { didSet { schedulePush() } }
    @Published var identify = false { didSet { schedulePush() } }
    @Published private(set) var locked = false
    @Published private(set) var mode = ShowMode.black
    @Published private(set) var preparePhase = PreparePhase.idle
    @Published private(set) var transferProgress: [String: Double] = [:]
    @Published private(set) var transferErrors: [String: String] = [:]
    @Published var alert: AlertInfo?
    @Published private(set) var now = hostNow()
    /// False after launch: Fresco leaves the nodes' program and lock alone until the operator acts.
    /// So a restart of Fresco during a show never stops or unlocks the show.
    @Published private(set) var inControl = false

    // Design tab
    @Published var designSelection: String?
    @Published var designAnalysis: DesignAnalysis?
    @Published var designPlans: [String: NodePlan] = [:]
    @Published var designWarnings: [String] = []
    @Published var designBusy = false
    @Published var designAnalysisVersion = 0
    var designGeneration = 0
    var designWork: DispatchWorkItem?
    var sculptUndo: CeilingModel?

    let engine: ConductorEngine
    private let cancelRender = Locked(false)
    private var pushScheduled = false
    private var saveWork: DispatchWorkItem?
    private var ticker: Timer?

    static var storeURL: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Fresco", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("show.json")
    }

    static var renderFolder: URL {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Fresco Renders", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        let doc: ShowDocument
        if let data = try? Data(contentsOf: ShowModel.storeURL), let d = JSON.decode(ShowDocument.self, data) {
            doc = d
        } else {
            doc = ShowDocument(token: UUID().uuidString + UUID().uuidString)
        }
        self.doc = doc
        engine = ConductorEngine(token: doc.token, conductorName: (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "Fresco")
        engine.onUpdate = { [weak self] nodes in self?.engineUpdated(nodes) }
        engine.start()
        scheduleDesignAnalysis()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { @Sendable [weak self] _ in
            Task { @MainActor in self?.now = hostNow() }
        }
        schedulePush()
    }

    // MARK: - Derived

    var rows: [NodeRow] {
        let byID = Dictionary(engineNodes.compactMap { n in n.nodeID.map { ($0, n) } }, uniquingKeysWith: { a, b in a.connected ? a : b })
        return doc.order.enumerated().map { i, id in
            NodeRow(id: id, number: i + 1, name: byID[id]?.status?.name ?? doc.names[id] ?? "Node", hue: nodeHue(index: i), engine: byID[id])
        }
    }

    /// Nodes on the network that refuse this conductor (another Fresco owns them).
    var foreignNodes: [EngineNode] { engineNodes.filter { $0.rejected != nil } }

    var selectedConfig: NodeConfig? { selectedID.flatMap { doc.nodes[$0] } }

    func row(_ id: String) -> NodeRow? { rows.first { $0.id == id } }

    var masterURL: URL? { doc.masterPath.map { URL(fileURLWithPath: $0) } }

    var playElapsed: Double? {
        if case .playing(let start) = mode { return now - start }
        return nil
    }

    var hasEnded: Bool {
        guard let t = playElapsed, let d = doc.masterInfo?.duration, !doc.loop else { return false }
        return t >= d
    }

    // MARK: - Engine updates

    private func engineUpdated(_ nodes: [EngineNode]) {
        engineNodes = nodes.sorted { $0.serviceName < $1.serviceName }
        var changed = false
        for n in nodes where n.connected {
            guard let id = n.nodeID, let s = n.status else { continue }
            if doc.nodes[id] == nil {
                doc.nodes[id] = NodeConfig(region: CanvasRect(x0: 0, y0: 0, x1: doc.canvasWidth, y1: doc.canvasHeight),
                                           warp: .identity(), color: .neutral, outputScreen: -1, delayMs: 0)
                changed = true
            }
            if !doc.order.contains(id), doc.order.count < Fresco.maxNodes {
                doc.order.append(id)
                changed = true
            }
            if doc.names[id] != s.name {
                doc.names[id] = s.name
                changed = true
            }
        }
        if !inControl, !locked, nodes.contains(where: { $0.connected && $0.status?.locked == true }) {
            locked = true
        }
        if changed {
            save()
            schedulePush()
        }
    }

    /// The operator acted: from now on Fresco sets program and lock on every node.
    private func takeControl() {
        inControl = true
    }

    // MARK: - Sending to the nodes

    /// Coalesces changes: at most one update to the nodes every 30 ms (smooth warp dragging).
    func schedulePush() {
        guard !pushScheduled else { return }
        pushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pushScheduled = false
                self.pushNow()
            }
        }
    }

    private func pushNow() {
        let order = doc.order
        let regions = order.compactMap { doc.nodes[$0]?.region }
        var setups: [String: NodeSetup] = [:]
        var overlays: [String: Overlay] = [:]
        for (i, id) in order.enumerated() {
            setups[id] = NodeSetup(number: i + 1, canvasWidth: doc.canvasWidth, canvasHeight: doc.canvasHeight,
                                   blendGamma: doc.blendGamma, blendCurve: doc.blendCurve, config: doc.nodes[id],
                                   regions: regions, selfIndex: i, frameBlend: doc.frameBlend)
            let editing = !locked && warpOnProjector && selectedID == id
            overlays[id] = Overlay(identify: identify && !locked, warpGrid: editing, selectedPoint: editing ? selectedPoint : -1)
        }
        engine.setSetups(setups)
        engine.setOverlays(overlays)
        if inControl { engine.setPrograms(programs()) }
    }

    private func programs() -> [String: Program] {
        var out: [String: Program] = [:]
        for id in doc.order {
            switch mode {
            case .black:
                out[id] = .black
            case .pattern(let name):
                var p = Program.pattern(name)
                p.start = patternStart
                out[id] = p
            case .armed, .playing:
                guard let rec = doc.renders[id], let info = doc.masterInfo else {
                    out[id] = .black
                    continue
                }
                var start: Double? = nil
                if case .playing(let s) = mode { start = s }
                out[id] = Program(kind: .video, pattern: "", start: start, loop: doc.loop, duration: info.duration,
                                  file: rec.file, fileHash: rec.hash, fileRect: rec.fileRect)
            }
        }
        return out
    }

    private var patternStart = hostNow()

    // MARK: - Saving

    func save() {
        saveWork?.cancel()
        let snapshot = doc
        let work = DispatchWorkItem {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: ShowModel.storeURL, options: .atomic)
            }
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Changes a node's settings, then sends and saves.
    func update(_ id: String, _ body: (inout NodeConfig) -> Void) {
        guard var cfg = doc.nodes[id] else { return }
        body(&cfg)
        guard cfg.isValid else { return }
        doc.nodes[id] = cfg
        changed()
    }

    func changed() {
        schedulePush()
        save()
    }

    // MARK: - Layout

    func moveNodes(from source: IndexSet, to destination: Int) {
        guard !locked else { return }
        doc.order.move(fromOffsets: source, toOffset: destination)
        changed()
    }

    func tileRect(_ index: Int) -> CanvasRect {
        let cols = max(1, doc.arrangeCols), rows = max(1, doc.arrangeRows)
        let ov = min(0.5, max(0, doc.arrangeOverlap / 100))
        let W = doc.canvasWidth, H = doc.canvasHeight
        let w = W / (Double(cols) - Double(cols - 1) * ov)
        let h = H / (Double(rows) - Double(rows - 1) * ov)
        let c = index % cols, r = index / cols
        let x0 = (Double(c) * w * (1 - ov)).rounded(), y0 = (Double(r) * h * (1 - ov)).rounded()
        return CanvasRect(x0: x0, y0: y0, x1: c == cols - 1 ? W : (x0 + w).rounded(), y1: r == rows - 1 ? H : (y0 + h).rounded())
    }

    func arrange() {
        guard !locked else { return }
        let n = max(1, doc.arrangeCols) * max(1, doc.arrangeRows)
        for (i, id) in doc.order.enumerated() where i < n {
            doc.nodes[id]?.region = tileRect(i)
        }
        changed()
    }

    func setCanvas(width: Double, height: Double) {
        guard !locked, width >= 16, height >= 16, width <= 32768, height <= 32768 else { return }
        let sx = width / doc.canvasWidth, sy = height / doc.canvasHeight
        doc.canvasWidth = width
        doc.canvasHeight = height
        // Keep every region in the same place relative to the canvas.
        for id in doc.order {
            guard let r = doc.nodes[id]?.region else { continue }
            doc.nodes[id]?.region = CanvasRect(x0: (r.x0 * sx).rounded(), y0: (r.y0 * sy).rounded(),
                                               x1: (r.x1 * sx).rounded(), y1: (r.y1 * sy).rounded())
        }
        changed()
    }

    func forget(_ id: String) {
        guard !locked else { return }
        doc.order.removeAll { $0 == id }
        doc.nodes[id] = nil
        doc.renders[id] = nil
        if selectedID == id { selectedID = nil }
        changed()
    }

    func takeOver(_ node: EngineNode) {
        alert = AlertInfo(title: "Take over \(node.serviceName)?",
                          message: "This Mac is controlled by another copy of Fresco. If you take it over, the other copy can no longer control it.",
                          confirm: "Take Over", destructive: true) { [weak self] in
            self?.engine.takeOver(serviceName: node.serviceName)
        }
    }

    // MARK: - Patterns and overlays

    func showBlack() {
        takeControl()
        mode = .black
        schedulePush()
    }

    func showPattern(_ name: String) {
        guard !locked else { return }
        takeControl()
        patternStart = hostNow()
        mode = .pattern(name)
        schedulePush()
    }

    // MARK: - Master video

    func chooseMaster(_ url: URL) {
        guard !locked, !preparePhase.isBusy else { return }
        let path = url.path
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try CropRenderer.inspect(URL(fileURLWithPath: path)) }
            Task { @MainActor [weak self] in self?.masterInspected(path: path, result: result) }
        }
    }

    private func masterInspected(path: String, result: Result<MasterInfo, Error>) {
        switch result {
        case .failure(let e):
            alert = AlertInfo(title: "This video cannot be used", message: "\(e)")
        case .success(let info):
            doc.masterPath = path
            doc.masterInfo = info
            doc.masterSignature = ShowModel.signature(of: URL(fileURLWithPath: path))
            if mode == .armed { mode = .black }
            changed()
            if Double(info.width) != doc.canvasWidth || Double(info.height) != doc.canvasHeight {
                alert = AlertInfo(title: "Use the video size for the canvas?",
                                  message: "The video is \(info.width) × \(info.height). The canvas is \(Int(doc.canvasWidth)) × \(Int(doc.canvasHeight)). The canvas and the video must have the same aspect ratio.",
                                  confirm: "Use \(info.width) × \(info.height)") { [weak self] in
                    self?.setCanvas(width: Double(info.width), height: Double(info.height))
                }
            }
        }
    }

    static func signature(of url: URL) -> String? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (a[.size] as? NSNumber)?.int64Value, let date = a[.modificationDate] as? Date else { return nil }
        return "\(size)-\(Int64(date.timeIntervalSince1970 * 1000))"
    }

    /// Problems that stop Prepare or Play, as short sentences.
    var masterProblems: [String] {
        var p: [String] = []
        guard let info = doc.masterInfo, let url = masterURL else { return ["Choose the show video."] }
        if !FileManager.default.fileExists(atPath: url.path) { p.append("The show video is missing on this Mac.") }
        else if ShowModel.signature(of: url) != doc.masterSignature { p.append("The show video changed. Choose it again.") }
        let videoAspect = Double(info.width) / Double(info.height)
        let canvasAspect = doc.canvasWidth / doc.canvasHeight
        if abs(videoAspect - canvasAspect) / canvasAspect > 0.01 { p.append("The video and the canvas have a different aspect ratio.") }
        return p
    }

    // MARK: - Prepare: render, send, arm

    func needsRender(_ id: String) -> Bool {
        guard let cfg = doc.nodes[id], let rec = doc.renders[id] else { return true }
        return rec.masterSignature != doc.masterSignature
            || !rec.fileRect.contains(cfg.region)
            || !FileManager.default.fileExists(atPath: rec.path)
    }

    func prepare() {
        guard !locked, !preparePhase.isBusy else { return }
        let problems = masterProblems
        guard problems.isEmpty, let master = masterURL, let info = doc.masterInfo, let signature = doc.masterSignature else {
            alert = AlertInfo(title: "Cannot prepare the show", message: problems.joined(separator: "\n"))
            return
        }
        guard !doc.order.isEmpty else {
            alert = AlertInfo(title: "Cannot prepare the show", message: "No nodes are in the show.")
            return
        }
        takeControl()
        mode = .black
        schedulePush()
        transferErrors = [:]
        transferProgress = [:]

        let folder = ShowModel.renderFolder
        let tag = String(signature.filter(\.isNumber).suffix(8))
        var jobs: [CropJob] = []
        var rects: [String: CanvasRect] = [:]
        var estimate: Int64 = 0
        for (i, id) in doc.order.enumerated() where needsRender(id) {
            guard let cfg = doc.nodes[id] else { continue }
            let rect = CropPlanner.fileRect(for: cfg.region, canvasWidth: doc.canvasWidth, canvasHeight: doc.canvasHeight)
            let size = CropPlanner.outputSize(for: rect, canvasToSource: Double(info.width) / doc.canvasWidth)
            let name = String(format: "fresco-%02d-%@-%@.mov", i + 1, String(id.prefix(8)), tag)
            jobs.append(CropJob(key: id, fileRect: rect, width: size.width, height: size.height, output: folder.appendingPathComponent(name)))
            rects[id] = rect
            estimate += Int64(Double(CropPlanner.bitrate(width: size.width, height: size.height, fps: info.fps)) * 1.6 / 8 * info.duration)
        }
        if FileInfo.freeSpace(at: folder) < estimate + (2 << 30) {
            alert = AlertInfo(title: "Not enough disk space", message: String(format: "Rendering needs about %.1f GB on this Mac.", Double(estimate) / 1e9))
            return
        }
        guard !jobs.isEmpty else {
            sendFiles()
            return
        }

        cancelRender.set(false)
        preparePhase = .rendering(0)
        let renderer = CropRenderer(master: master, canvasWidth: doc.canvasWidth, canvasHeight: doc.canvasHeight, jobs: jobs)
        let cancel = cancelRender
        let progress: @Sendable (Double) -> Void = { [weak self] p in
            Task { @MainActor in
                guard let self, case .rendering = self.preparePhase else { return }
                self.preparePhase = .rendering(p)
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try renderer.run(progress: progress, isCancelled: { cancel.get() }) }
            Task { @MainActor [weak self] in self?.renderFinished(result, rects: rects, signature: signature) }
        }
    }

    func cancelPrepare() {
        cancelRender.set(true)
        engine.cancelTransfers()
        if preparePhase.isBusy { preparePhase = .failed("Cancelled.") }
    }

    private func renderFinished(_ result: Result<[CropResult], Error>, rects: [String: CanvasRect], signature: String) {
        switch result {
        case .failure(let e):
            preparePhase = .failed("Rendering failed: \(e)")
        case .success(let results):
            for r in results {
                guard let rect = rects[r.key] else { continue }
                if let old = doc.renders[r.key], old.path != r.url.path {
                    try? FileManager.default.removeItem(atPath: old.path)
                }
                doc.renders[r.key] = RenderRecord(file: r.url.lastPathComponent, path: r.url.path, hash: r.hash, size: r.size,
                                                  fileRect: rect, masterSignature: signature, codec: r.codec)
            }
            save()
            sendFiles()
        }
    }

    private var pendingTransfers = 0

    private func sendFiles() {
        preparePhase = .sending
        pendingTransfers = 0
        for row in rows {
            guard let rec = doc.renders[row.id] else {
                transferErrors[row.id] = "no file rendered"
                continue
            }
            guard row.connected, let status = row.status else {
                transferErrors[row.id] = "not connected"
                continue
            }
            if status.media.contains(where: { $0.name == rec.file && $0.hash == rec.hash }) {
                transferProgress[row.id] = 1
                continue
            }
            pendingTransfers += 1
            transferProgress[row.id] = 0
            let id = row.id
            engine.send(file: URL(fileURLWithPath: rec.path), name: rec.file, hash: rec.hash, size: rec.size, to: id,
                        progress: { [weak self] p in self?.transferProgress[id] = p },
                        done: { [weak self] error in self?.transferDone(id, error: error) })
        }
        if pendingTransfers == 0 { arm() }
    }

    private func transferDone(_ id: String, error: String?) {
        if let error {
            transferErrors[id] = error
        } else {
            transferProgress[id] = 1
        }
        pendingTransfers -= 1
        if pendingTransfers == 0 { arm() }
    }

    private func arm() {
        guard preparePhase == .sending else { return }
        mode = .armed
        schedulePush()
        if transferErrors.isEmpty {
            preparePhase = .done("Every node has its file. Wait until all nodes show Armed, then press Play.")
            cleanOldMedia()
        } else {
            preparePhase = .done("Some nodes did not get their file. See the list.")
        }
    }

    /// Removes older Fresco files from the nodes, to keep their disks free.
    private func cleanOldMedia() {
        for row in rows {
            guard let rec = doc.renders[row.id], let media = row.status?.media else { continue }
            let old = media.map(\.name).filter { $0 != rec.file && $0.hasPrefix("fresco-") }
            if !old.isEmpty { engine.deleteMedia(nodeID: row.id, files: old) }
        }
    }

    // MARK: - Play, black, lock

    /// Why a node is not ready to play, or nil.
    func readiness(_ row: NodeRow) -> String? {
        guard row.connected, let s = row.status, !row.stale else { return "not connected" }
        guard s.version == Fresco.version else { return "Fresco Node \(s.version), needs \(Fresco.version)" }
        guard s.synced else { return "clock not synced" }
        guard let rec = doc.renders[row.id] else { return "no file" }
        guard s.armedHash == rec.hash else { return s.programState == "error" ? s.programDetail : "not armed" }
        if s.thermal >= 3 { return "too hot" }
        return nil
    }

    func armAgain() {
        takeControl()
        guard doc.order.allSatisfy({ doc.renders[$0] != nil }) else {
            prepare()
            return
        }
        mode = .armed
        schedulePush()
    }

    func play(force: Bool = false) {
        guard mode == .armed else { return }
        let problems = rows.compactMap { row in readiness(row).map { "\(row.number) \(row.name): \($0)" } }
        if !problems.isEmpty && !force {
            alert = AlertInfo(title: "Not every node is ready",
                              message: problems.joined(separator: "\n") + "\n\nNodes that are not ready stay black.",
                              confirm: "Play Anyway", destructive: true) { [weak self] in self?.play(force: true) }
            return
        }
        takeControl()
        identify = false
        warpOnProjector = false
        locked = true
        engine.setLock(true)
        mode = .playing(start: hostNow() + Fresco.startLead)
        pushNow()
    }

    func lockNow() {
        locked = true
        identify = false
        warpOnProjector = false
        engine.setLock(true)
        pushNow()
    }

    func unlock() {
        alert = AlertInfo(title: "Unlock all iMacs?",
                          message: "Keyboards and mice on the iMacs work again, and the red borders go away. The projectors keep showing what they show now.",
                          confirm: "Unlock") { [weak self] in
            guard let self else { return }
            self.locked = false
            self.engine.setLock(false)
            if !self.inControl {
                // Released after a restart of Fresco: the projectors go black, the setup takes over again.
                self.takeControl()
                self.mode = .black
            }
            if case .playing = self.mode, self.hasEnded { self.mode = .black }
            self.pushNow()
        }
    }

    // MARK: - Refresh phase

    /// Each node's refresh moment relative to the first node, in ms (−period/2 … +period/2).
    var phaseOffsets: [String: Double] {
        let live = rows.compactMap { row -> (String, Double, Double)? in
            guard row.connected, let s = row.status, s.refreshHz > 1 else { return nil }
            return (row.id, s.phaseMs, 1000 / s.refreshHz)
        }
        guard let first = live.first else { return [:] }
        var out: [String: Double] = [:]
        for (id, phase, period) in live {
            var d = (phase - first.1).truncatingRemainder(dividingBy: period)
            if d > period / 2 { d -= period }
            if d < -period / 2 { d += period }
            out[id] = d
        }
        return out
    }

    /// Largest difference in refresh moment between two nodes, in ms.
    var phaseSpread: Double? {
        let v = Array(phaseOffsets.values)
        guard v.count >= 2, let lo = v.min(), let hi = v.max() else { return nil }
        return hi - lo
    }

    // MARK: - Show file backup

    func exportShow(to url: URL) {
        if let data = try? JSONEncoder().encode(doc) { try? data.write(to: url, options: .atomic) }
    }

    func importShow(from url: URL) {
        guard !locked, let data = try? Data(contentsOf: url), let d = JSON.decode(ShowDocument.self, data) else {
            alert = AlertInfo(title: "Cannot open this show file", message: "The file is not a Fresco show file.")
            return
        }
        alert = AlertInfo(title: "Replace the current show?",
                          message: "Fresco quits after the import. Open it again to use the imported show. A show file from another Mac also lets this Mac control (and unlock) the same nodes.",
                          confirm: "Replace and Quit", destructive: true) {
            if let data = try? JSONEncoder().encode(d) { try? data.write(to: ShowModel.storeURL, options: .atomic) }
            NSApp.terminate(nil)
        }
    }
}
