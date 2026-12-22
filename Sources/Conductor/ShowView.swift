// Fresco — the show: choose the video, prepare the nodes, play, lock and unlock.
import SwiftUI
import UniformTypeIdentifiers

struct ShowView: View {
    @EnvironmentObject var model: ShowModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox("Show video") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            if let url = model.masterURL {
                                Text(url.lastPathComponent).font(.headline)
                            } else {
                                Text("No video chosen").foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Choose Video…") { chooseVideo() }
                                .disabled(model.locked || model.preparePhase.isBusy)
                        }
                        if let info = model.doc.masterInfo {
                            Text("\(info.width) × \(info.height), \(String(format: "%.3g", info.fps)) fps, \(timeText(info.duration)), \(info.codec)")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(model.masterProblems, id: \.self) { p in
                            Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        ForEach(refreshWarnings, id: \.self) { w in
                            Label(w, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        Toggle("Loop the video (for tests only — the show plays once and ends on black)", isOn: Binding(
                            get: { model.doc.loop }, set: { model.doc.loop = $0; model.changed() }))
                            .disabled(model.locked)
                    }
                    .padding(6)
                }

                GroupBox("Prepare") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Prepare renders one file per node from the show video on this Mac, sends each file to its node, and checks it. Nodes that already have the right file are skipped.")
                            .font(.callout).foregroundStyle(.secondary)
                        HStack {
                            Button("Prepare Show") { model.prepare() }
                                .disabled(model.locked || model.preparePhase.isBusy)
                            if model.preparePhase.isBusy {
                                Button("Cancel") { model.cancelPrepare() }
                            }
                            phaseView
                            Spacer()
                        }
                    }
                    .padding(6)
                }

                GroupBox("Nodes") {
                    VStack(spacing: 0) {
                        if let spread = model.phaseSpread {
                            HStack {
                                Text(String(format: "Refresh timing differs up to %.1f ms between projectors.", spread))
                                Text("Macs cannot lock their refresh (no genlock). Content at the projector refresh rate keeps this small.")
                                    .foregroundStyle(.secondary).font(.caption)
                                Spacer()
                            }
                            .padding(.bottom, 6)
                        }
                        ForEach(model.rows) { row in
                            NodeShowRow(row: row)
                            Divider()
                        }
                    }
                    .padding(6)
                }

                GroupBox("Play") {
                    HStack(spacing: 14) {
                        Button { model.play() } label: {
                            Label("Play", systemImage: "play.fill").font(.title2.weight(.bold)).frame(minWidth: 140, minHeight: 36)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .disabled(model.mode != .armed)

                        if case .playing = model.mode {
                            Button("Arm Again") { model.armAgain() }
                                .disabled(!model.hasEnded)
                        } else if model.mode != .armed {
                            Button("Arm") { model.armAgain() }
                                .disabled(model.preparePhase.isBusy || model.doc.renders.isEmpty)
                        }
                        Spacer()
                        if model.locked {
                            Button("Unlock iMacs…") { model.unlock() }
                        } else {
                            Button("Lock iMacs") { model.lockNow() }
                        }
                    }
                    .padding(6)
                    Text("Play starts all projectors together \(Int(Fresco.startLead)) seconds after you press it, and locks the iMacs. At the end, all projectors go black. The iMacs stay locked until you unlock them.")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.bottom, 6)
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder private var phaseView: some View {
        switch model.preparePhase {
        case .idle: EmptyView()
        case .rendering(let p):
            ProgressView(value: p).frame(width: 200)
            Text("Rendering \(Int(p * 100)) %").monospacedDigit()
        case .sending:
            ProgressView().controlSize(.small)
            Text("Sending files…")
        case .done(let m):
            Label(m, systemImage: "checkmark.circle").foregroundStyle(.green)
        case .failed(let m):
            Label(m, systemImage: "xmark.octagon").foregroundStyle(.red)
        }
    }

    /// Projectors with a different refresh rate, or a frame rate that does not fit it, give uneven motion.
    private var refreshWarnings: [String] {
        let refreshes = Set(model.rows.compactMap { row -> Int? in
            guard let s = row.status, s.outputScreen >= 0, s.outputScreen < s.screens.count else { return nil }
            return s.screens[s.outputScreen].refresh
        })
        var w: [String] = []
        if refreshes.count > 1 { w.append("The projectors run at different refresh rates: \(refreshes.sorted().map { "\($0) Hz" }.joined(separator: ", ")).") }
        if let r = refreshes.first, refreshes.count == 1, let fps = model.doc.masterInfo?.fps, fps > 0 {
            let ratio = Double(r) / fps
            if abs(ratio - ratio.rounded()) > 0.01 {
                w.append("\(String(format: "%.3g", fps)) fps does not fit \(r) Hz evenly. Motion can stutter.")
            }
        }
        return w
    }

    private func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .quickTimeMovie, .mpeg4Movie]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { model.chooseMaster(url) }
    }
}

struct NodeShowRow: View {
    @EnvironmentObject var model: ShowModel
    let row: NodeRow

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(Color.node(row.hue))
                Text("\(row.number)").font(.headline).foregroundStyle(.black)
            }
            .frame(width: 26, height: 26)
            Text(row.name).frame(width: 160, alignment: .leading).lineLimit(1)
            transfer.frame(width: 190, alignment: .leading)
            if let why = model.readiness(row) {
                Label(why, systemImage: "circle.fill").foregroundStyle(row.connected ? .orange : .red).font(.callout)
                    .frame(width: 200, alignment: .leading).lineLimit(1)
            } else {
                Label(row.status?.programState ?? "", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
                    .frame(width: 200, alignment: .leading)
            }
            if let s = row.status, row.connected {
                if let p = model.phaseOffsets[row.id] {
                    Text(String(format: "%+.1f ms", p)).monospacedDigit().foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
                        .help("Refresh moment compared with node 1")
                }
                Text(String(format: "%.0f fps", s.fps)).monospacedDigit().frame(width: 60, alignment: .trailing)
                Text("\(s.dropped) dropped").monospacedDigit().foregroundStyle(s.dropped > 0 ? .orange : .secondary).frame(width: 90, alignment: .trailing)
                Text(String(format: "%.0f GB free", s.freeDiskGB)).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                if s.thermal >= 2 { Label("hot", systemImage: "thermometer.high").foregroundStyle(.red) }
                if s.inputLock != "full" { Label("basic lock", systemImage: "lock.trianglebadge.exclamationmark").foregroundStyle(.orange).font(.caption) }
            }
            Spacer()
        }
        .padding(.vertical, 5)
    }

    @ViewBuilder private var transfer: some View {
        if let e = model.transferErrors[row.id] {
            Text(e).foregroundStyle(.red).font(.callout).lineLimit(1)
        } else if let p = model.transferProgress[row.id], p < 1 {
            ProgressView(value: p).frame(width: 150)
        } else if let inc = row.status?.incoming {
            Text("receiving \(Int(Double(inc.received) / Double(max(inc.total, 1)) * 100)) %").font(.callout)
        } else if model.doc.renders[row.id] != nil {
            Text(model.needsRender(row.id) ? "file out of date" : "file ready")
                .foregroundStyle(model.needsRender(row.id) ? .orange : .secondary).font(.callout)
        } else {
            Text("no file yet").foregroundStyle(.secondary).font(.callout)
        }
    }
}
