// Fresco Node — ties together windows, renderer, network, playback and the input lock. Main thread only.
import AppKit

@MainActor
final class NodeController {
    private let library = MediaLibrary()
    private let network: NodeNetwork
    private let renderer: Renderer
    private let outputView = MetalView(frame: NSRect(x: 0, y: 0, width: 960, height: 600))
    private let inputLock = InputLock()
    private let outputWindow: ShowWindow
    private let statusWindow: ShowWindow
    private let statusView = StatusView()
    private var statusTimer: Timer?
    private var activity: NSObjectProtocol?

    private var setup = NodeSetup.empty
    private var program = Program.black
    private var overlay = Overlay.none
    private var locked = false
    private var decoder: VideoDecoder?
    private var decoderKey = ""
    private var programError = ""
    private var projectorScreenIndex = -1

    init?() {
        network = NodeNetwork(library: library)
        guard let r = Renderer(clock: network.clock, layer: outputView.metalLayer) else { return nil }
        renderer = r

        outputWindow = ShowWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        outputWindow.backgroundColor = .black
        outputWindow.isReleasedWhenClosed = false
        outputWindow.contentView = outputView
        outputWindow.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        statusWindow = ShowWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
        statusWindow.backgroundColor = .black
        statusWindow.isReleasedWhenClosed = false
        statusWindow.contentView = statusView
        statusWindow.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
    }

    func start() {
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .latencyCritical, .userInitiated],
            reason: "Fresco projection output")

        network.onSetup = { @Sendable [weak self] s in DispatchQueue.main.async { self?.apply(setup: s) } }
        network.onProgram = { @Sendable [weak self] p in DispatchQueue.main.async { self?.apply(program: p) } }
        network.onOverlay = { @Sendable [weak self] o in DispatchQueue.main.async { self?.apply(overlay: o) } }
        network.onLock = { @Sendable [weak self] l in DispatchQueue.main.async { self?.apply(lock: l) } }
        network.onDeleteMedia = { @Sendable [weak self] f in DispatchQueue.main.async { self?.deleteMedia(f) } }
        network.onMediaChanged = { @Sendable [weak self] in DispatchQueue.main.async { self?.mediaChanged() } }
        network.start()

        placeWindows()
        renderer.start()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.placeWindows() }
        }
        statusTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        inputLock.requestAccessOnce()
        tick()
    }

    var isLocked: Bool { locked }

    // MARK: - Commands from the conductor

    private func apply(setup s: NodeSetup) {
        guard s != setup else { return }
        let screenChanged = s.config?.outputScreen != setup.config?.outputScreen
        setup = s
        renderer.update { $0.setup = s }
        if screenChanged { placeWindows() }
        tick()
    }

    private func apply(overlay o: Overlay) {
        overlay = o
        renderer.update { $0.overlay = o }
    }

    private func apply(lock l: Bool) {
        guard l != locked else { return }
        locked = l
        network.setLocked(l)
        if l {
            statusWindow.level = .screenSaver
            statusWindow.makeKeyAndOrderFront(nil)
            inputLock.engage()
        } else {
            inputLock.release()
            statusWindow.level = .normal
        }
        renderer.update { $0.locked = l }
        tick()
    }

    private func apply(program p: Program) {
        program = p
        programError = ""
        guard p.kind == .video else {
            stopDecoder()
            renderer.update { $0.program = p; $0.decoder = nil }
            return
        }
        guard let name = MediaName.sanitize(p.file), let item = library.item(named: name), item.hash == p.fileHash else {
            stopDecoder()
            programError = "video file missing or out of date"
            renderer.update { $0.program = .black; $0.decoder = nil }
            return
        }
        let key = "\(name)|\(p.fileHash)|\(p.loop)"
        let elapsed = p.start.map { network.clock.sharedNow() - $0 } ?? 0
        if let d = decoder, decoderKey == key, case .failed = d.state {
            stopDecoder()
        }
        if decoder == nil || decoderKey != key {
            // New file: decode from the start, or from the current position when joining late.
            startDecoder(url: library.url(for: name), key: key, loop: p.loop, at: elapsed > 0.5 ? elapsed + 0.5 : 0)
        } else if let d = decoder, elapsed > 1.0, d.startAt == 0, !d.isReady {
            // The show is running and this decoder never got going (node restarted): jump ahead.
            startDecoder(url: library.url(for: name), key: key, loop: p.loop, at: elapsed + 0.5)
        } else if p.start == nil, let d = decoder, d.startAt != 0 {
            // Armed again after a show: preload from the first frame.
            startDecoder(url: library.url(for: name), key: key, loop: p.loop, at: 0)
        }
        let d = decoder
        renderer.update { $0.program = p; $0.decoder = d }
    }

    private func startDecoder(url: URL, key: String, loop: Bool, at position: Double) {
        decoder?.cancel()
        decoder = VideoDecoder(url: url, loop: loop, startAt: position)
        decoderKey = key
    }

    private func stopDecoder() {
        decoder?.cancel()
        decoder = nil
        decoderKey = ""
    }

    private func deleteMedia(_ files: [String]) {
        guard !locked else { return }
        for f in files where f != MediaName.sanitize(program.file) {
            library.remove(f)
        }
        tick()
    }

    private func mediaChanged() {
        // A file that was missing may have arrived: re-check the current program.
        if program.kind == .video { apply(program: program) }
        tick()
    }

    // MARK: - Windows

    private func displayID(_ s: NSScreen) -> CGDirectDisplayID {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func isBuiltIn(_ s: NSScreen) -> Bool { CGDisplayIsBuiltin(displayID(s)) != 0 }

    private func placeWindows() {
        let screens = NSScreen.screens
        var projector: Int? = nil
        if let wanted = setup.config?.outputScreen, wanted >= 0, wanted < screens.count {
            projector = wanted
        } else if screens.count > 1 {
            projector = screens.firstIndex { !isBuiltIn($0) } ?? (screens.count - 1)
        }
        projectorScreenIndex = projector ?? -1

        if let p = projector {
            let screen = screens[p]
            outputWindow.styleMask = [.borderless]
            outputWindow.level = .screenSaver
            outputWindow.setFrame(screen.frame, display: true)
            outputWindow.orderFrontRegardless()
            // Status goes on another screen, never on the projector.
            if let s = screens.indices.first(where: { $0 != p && isBuiltIn(screens[$0]) }) ?? screens.indices.first(where: { $0 != p }) {
                statusWindow.setFrame(screens[s].frame, display: true)
                statusWindow.level = locked ? .screenSaver : .normal
                statusWindow.makeKeyAndOrderFront(nil)
            } else {
                statusWindow.orderOut(nil)
            }
        } else {
            // Test mode: no projector. Output in a normal window, no full-screen status.
            statusWindow.orderOut(nil)
            outputWindow.styleMask = [.titled, .miniaturizable, .resizable]
            outputWindow.level = .normal
            outputWindow.title = "Fresco Node — no projector connected"
            if let main = NSScreen.main {
                let v = main.visibleFrame
                outputWindow.setFrame(NSRect(x: v.midX - 480, y: v.midY - 300, width: 960, height: 600), display: true)
            }
            outputWindow.makeKeyAndOrderFront(nil)
        }
        outputView.updateDrawableSize()
    }

    // MARK: - Status

    private func programState() -> (String, String, String) {
        if !programError.isEmpty { return ("error", programError, "") }
        switch program.kind {
        case .black: return ("idle", "black", "")
        case .pattern: return ("idle", "pattern \(program.pattern)", "")
        case .video:
            guard let d = decoder else { return ("error", "no decoder", "") }
            if case .failed(let why) = d.state { return ("error", why, "") }
            guard d.isReady else { return ("loading", program.file, "") }
            guard let start = program.start else { return ("armed", program.file, program.fileHash) }
            let t = network.clock.sharedNow() - start
            if t < 0 { return ("armed", String(format: "starts in %.1f s", -t), program.fileHash) }
            if !program.loop && t >= program.duration { return ("ended", program.file, program.fileHash) }
            return ("playing", String(format: "%.0f / %.0f s", t, program.duration), program.fileHash)
        }
    }

    private func tick() {
        let clock = network.clock
        let stats = renderer.stats.get()
        let (state, detail, armedHash) = programState()
        let screens = NSScreen.screens.map {
            ScreenInfo(name: $0.localizedName, width: Int($0.frame.width * $0.backingScaleFactor),
                       height: Int($0.frame.height * $0.backingScaleFactor), builtIn: isBuiltIn($0),
                       refresh: $0.maximumFramesPerSecond)
        }
        let status = NodeStatus(
            id: NodeIdentity.id, name: NodeIdentity.name, version: Fresco.version,
            ownership: network.isRejected ? .other : .ours,
            synced: clock.synced, rttMs: clock.rtt * 1000, jitterUs: clock.jitter * 1_000_000,
            fps: stats.fps, dropped: (decoder?.dropped ?? 0) + stats.lateFrames,
            outputWidth: stats.outputWidth, outputHeight: stats.outputHeight,
            outputScreen: projectorScreenIndex, screens: screens,
            programState: state, programDetail: detail, armedHash: armedHash,
            locked: locked, inputLock: inputLock.levelDescription,
            media: library.items, freeDiskGB: Double(library.freeSpace) / 1e9,
            thermal: ProcessInfo.processInfo.thermalState.rawValue,
            incoming: network.transferProgress,
            autoStart: AutoStart.isManaged,
            phaseMs: stats.phaseMs,
            refreshHz: stats.refreshHz)
        network.send(status: status)
        updateStatusView(status)
    }

    private func updateStatusView(_ s: NodeStatus) {
        var lines: [String] = []
        if let c = network.conductorName {
            lines.append("Fresco:    connected to \(c)")
        } else if network.isRejected {
            lines.append("Fresco:    controlled by another Fresco")
        } else {
            lines.append("Fresco:    waiting for the conductor")
        }
        lines.append(s.synced ? String(format: "Clock:     synced, %.2f ms, ±%.0f µs", s.rttMs, s.jitterUs) : "Clock:     not synced")
        if s.outputScreen >= 0, s.outputScreen < s.screens.count {
            let p = s.screens[s.outputScreen]
            lines.append("Projector: \(p.name), \(s.outputWidth) × \(s.outputHeight), \(p.refresh) Hz, \(String(format: "%.0f", s.fps)) fps")
        } else {
            lines.append("Projector: none found (test window)")
        }
        lines.append("Show:      \(s.programState) — \(s.programDetail)")
        if let inc = s.incoming {
            lines.append(String(format: "Receiving: %@ %.0f %%", inc.name, Double(inc.received) / Double(max(inc.total, 1)) * 100))
        }
        lines.append(String(format: "Disk:      %.0f GB free", s.freeDiskGB))

        var warnings: [String] = []
        if !AutoStart.isInApplications { warnings.append("Move Fresco Node to the Applications folder for automatic start.") }
        if !inputLock.fullLockAvailable { warnings.append("Input lock is basic. Allow Fresco Node in Privacy & Security › Accessibility.") }
        if s.thermal >= 2 { warnings.append("This Mac is too hot.") }
        if s.freeDiskGB < 10 { warnings.append("Disk almost full.") }

        statusView.content = StatusContent(number: setup.number, hue: nodeHue(index: max(setup.selfIndex, 0)),
                                           name: NodeIdentity.name, lines: lines, warnings: warnings, locked: locked)
    }
}
