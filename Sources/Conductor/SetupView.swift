// Fresco — setup: patterns, canvas, arrangement, blend, and the selected node's alignment.
import SwiftUI

struct SetupView: View {
    @EnvironmentObject var model: ShowModel
    @State private var canvasW = 0.0
    @State private var canvasH = 0.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.locked {
                    Label("The iMacs are locked. Unlock them in the Show menu to change the setup.", systemImage: "lock.fill")
                        .foregroundStyle(.red)
                }
                GroupBox("Test patterns") {
                    HStack {
                        ForEach(["sync", "grid", "white", "bars"], id: \.self) { p in
                            Button(p.capitalized) { model.showPattern(p) }
                                .buttonStyle(.bordered)
                                .tint(model.mode == .pattern(p) ? .accentColor : nil)
                        }
                        Divider().frame(height: 20)
                        Toggle("Identify", isOn: $model.identify).toggleStyle(.button)
                        Spacer()
                    }
                    .padding(6)
                    .disabled(model.locked)
                }

                GroupBox("Canvas and blend") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Canvas")
                            TextField("Width", value: $canvasW, format: .number.grouping(.never)).frame(width: 80)
                            Text("×")
                            TextField("Height", value: $canvasH, format: .number.grouping(.never)).frame(width: 80)
                            Text("pixels")
                            Button("Apply") { model.setCanvas(width: canvasW, height: canvasH) }
                                .disabled(canvasW == model.doc.canvasWidth && canvasH == model.doc.canvasHeight)
                            Spacer()
                        }
                        HStack {
                            Text("Arrange")
                            Stepper("\(model.doc.arrangeCols) columns", value: $model.doc.arrangeCols, in: 1...10)
                            Stepper("\(model.doc.arrangeRows) rows", value: $model.doc.arrangeRows, in: 1...10)
                            Text("overlap")
                            TextField("", value: $model.doc.arrangeOverlap, format: .number).frame(width: 50)
                            Text("%")
                            Button("Arrange Nodes") { model.arrange() }
                            Spacer()
                        }
                        Text("Arrange puts the nodes in the tiles in show order: left to right, then top to bottom.")
                            .font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Text("Blend gamma")
                            Slider(value: Binding(get: { model.doc.blendGamma }, set: { model.doc.blendGamma = $0; model.changed() }), in: 1...3)
                                .frame(width: 180)
                            Text(String(format: "%.2f", model.doc.blendGamma)).monospacedDigit().frame(width: 40)
                            Text("Curve")
                            Slider(value: Binding(get: { model.doc.blendCurve }, set: { model.doc.blendCurve = $0; model.changed() }), in: 0...1)
                                .frame(width: 140)
                            Text(String(format: "%.2f", model.doc.blendCurve)).monospacedDigit().frame(width: 40)
                            Spacer()
                        }
                        Toggle("Frame blending: mix the two nearest video frames at each refresh (smoother timing between projectors, slightly softer motion)",
                               isOn: Binding(get: { model.doc.frameBlend }, set: { model.doc.frameBlend = $0; model.changed() }))
                        CanvasPreview()
                            .frame(height: 260)
                    }
                    .padding(6)
                    .disabled(model.locked)
                }

                if let id = model.selectedID, model.doc.nodes[id] != nil {
                    NodeDetailView(id: id)
                        .disabled(model.locked)
                } else {
                    Text("Select a node in the list to align it.").foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .onAppear { syncCanvasFields() }
        .onChange(of: model.doc.canvasWidth) { syncCanvasFields() }
        .onChange(of: model.doc.canvasHeight) { syncCanvasFields() }
        .onChange(of: model.doc.arrangeCols) { model.save() }
        .onChange(of: model.doc.arrangeRows) { model.save() }
    }

    private func syncCanvasFields() {
        canvasW = model.doc.canvasWidth
        canvasH = model.doc.canvasHeight
    }
}

/// The canvas with every node's region. Click a region to select the node.
struct CanvasPreview: View {
    @EnvironmentObject var model: ShowModel

    var body: some View {
        GeometryReader { geo in
            let W = model.doc.canvasWidth, H = model.doc.canvasHeight
            let k = min(geo.size.width / W, geo.size.height / H)
            let ox = (geo.size.width - W * k) / 2, oy = (geo.size.height - H * k) / 2
            let rows = model.rows
            Canvas { ctx, _ in
                ctx.fill(Path(CGRect(x: ox, y: oy, width: W * k, height: H * k)), with: .color(Color(white: 0.12)))
                for row in rows {
                    guard let r = model.doc.nodes[row.id]?.region else { continue }
                    let rect = CGRect(x: ox + r.x0 * k, y: oy + r.y0 * k, width: r.width * k, height: r.height * k)
                    let selected = row.id == model.selectedID
                    ctx.fill(Path(rect), with: .color(Color.node(row.hue).opacity(selected ? 0.35 : 0.15)))
                    ctx.stroke(Path(rect), with: .color(Color.node(row.hue)), lineWidth: selected ? 3 : 1)
                    ctx.draw(Text("\(row.number)").font(.title.bold()).foregroundColor(Color.node(row.hue)),
                             at: CGPoint(x: rect.midX, y: rect.midY))
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { value in
                let x = (value.location.x - ox) / k, y = (value.location.y - oy) / k
                // Smallest region under the click wins (overlaps).
                let hits = rows.compactMap { row -> (String, Double)? in
                    guard let r = model.doc.nodes[row.id]?.region, x >= r.x0, x <= r.x1, y >= r.y0, y <= r.y1 else { return nil }
                    let cx = (r.x0 + r.x1) / 2, cy = (r.y0 + r.y1) / 2
                    return (row.id, (x - cx) * (x - cx) + (y - cy) * (y - cy))
                }
                if let best = hits.min(by: { $0.1 < $1.1 }) { model.selectedID = best.0 }
            })
        }
    }
}

struct NodeDetailView: View {
    @EnvironmentObject var model: ShowModel
    let id: String

    private func value(_ kp: WritableKeyPath<NodeConfig, Double>) -> Binding<Double> {
        Binding(get: { model.doc.nodes[id]?[keyPath: kp] ?? 0 },
                set: { v in model.update(id) { $0[keyPath: kp] = v } })
    }

    var body: some View {
        let row = model.row(id)
        let cfg = model.doc.nodes[id]!
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ZStack {
                        Circle().fill(Color.node(row?.hue ?? 0))
                        Text("\(row?.number ?? 0)").font(.headline).foregroundStyle(.black)
                    }
                    .frame(width: 28, height: 28)
                    Text(row?.name ?? "Node").font(.title3.weight(.semibold))
                    Spacer()
                    Button("Forget Node", role: .destructive) {
                        model.alert = AlertInfo(title: "Forget \(row?.name ?? "this node")?",
                                                message: "Its alignment is deleted. If it connects again, it comes back with default settings.",
                                                confirm: "Forget", destructive: true) { model.forget(id) }
                    }
                }

                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow {
                        Text("Tile")
                        Menu("Put in tile…") {
                            let n = max(1, model.doc.arrangeCols) * max(1, model.doc.arrangeRows)
                            ForEach(0..<n, id: \.self) { i in
                                Button("Tile \(i + 1) (row \(i / max(1, model.doc.arrangeCols) + 1), column \(i % max(1, model.doc.arrangeCols) + 1))") {
                                    model.update(id) { $0.region = model.tileRect(i) }
                                }
                            }
                        }
                        .frame(width: 200)
                    }
                    GridRow {
                        Text("Region")
                        HStack {
                            TextField("x0", value: value(\.region.x0), format: .number.grouping(.never)).frame(width: 70)
                            TextField("y0", value: value(\.region.y0), format: .number.grouping(.never)).frame(width: 70)
                            Text("to")
                            TextField("x1", value: value(\.region.x1), format: .number.grouping(.never)).frame(width: 70)
                            TextField("y1", value: value(\.region.y1), format: .number.grouping(.never)).frame(width: 70)
                            if model.doc.renders[id] != nil && model.needsRender(id) {
                                Label("Prepare again", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
                            }
                        }
                    }
                    GridRow {
                        Text("Projector")
                        Picker("", selection: Binding(get: { cfg.outputScreen }, set: { v in model.update(id) { $0.outputScreen = v } })) {
                            Text("Automatic").tag(-1)
                            ForEach(Array((row?.status?.screens ?? []).enumerated()), id: \.offset) { i, s in
                                Text("\(i + 1): \(s.name)\(s.builtIn ? " (built in)" : "") \(s.width)×\(s.height) \(s.refresh) Hz").tag(i)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 360)
                    }
                    GridRow {
                        Text("Delay")
                        HStack {
                            TextField("", value: value(\.delayMs), format: .number).frame(width: 60)
                            Text("ms — use if this projector shows the image later than the others").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    colourRow("Brightness", \.color.brightness, 0...1.5)
                    colourRow("Red", \.color.red, 0...1.5)
                    colourRow("Green", \.color.green, 0...1.5)
                    colourRow("Blue", \.color.blue, 0...1.5)
                    colourRow("Gamma", \.color.gamma, 0.5...2)
                }

                Divider()
                HStack {
                    Text("Warp").font(.headline)
                    Toggle("Show grid on projector", isOn: $model.warpOnProjector).toggleStyle(.button)
                    Stepper("\(cfg.warp.cols) × \(cfg.warp.rows) points", onIncrement: { resize(1) }, onDecrement: { resize(-1) })
                    Button("Reset Warp") {
                        model.alert = AlertInfo(title: "Reset the warp of this node?", message: "All points go back to a flat rectangle.",
                                                confirm: "Reset", destructive: true) {
                            model.update(id) { $0.warp = .identity(cols: $0.warp.cols, rows: $0.warp.rows) }
                        }
                    }
                    Spacer()
                }
                WarpEditor(id: id)
                Text("Drag the points. Click the editor, then use the arrow keys to move the selected point by 1 projector pixel (Shift: 10 pixels). [ and ] select the previous or next point.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(6)
        }
    }

    private func colourRow(_ label: String, _ kp: WritableKeyPath<NodeConfig, Double>, _ range: ClosedRange<Double>) -> some View {
        GridRow {
            Text(label)
            HStack {
                Slider(value: value(kp), in: range).frame(width: 220)
                Text(String(format: "%.2f", model.doc.nodes[id]?[keyPath: kp] ?? 0)).monospacedDigit().frame(width: 40)
                Button("Reset") { model.update(id) { $0[keyPath: kp] = 1 } }.buttonStyle(.borderless).font(.caption)
            }
        }
    }

    /// Changes the number of warp points in both directions, keeping the current shape.
    private func resize(_ delta: Int) {
        model.update(id) { cfg in
            let cols = min(max(cfg.warp.cols + delta, 2), 17)
            let rows = min(max(cfg.warp.rows + delta, 2), 17)
            if cols != cfg.warp.cols || rows != cfg.warp.rows { cfg.warp = cfg.warp.resampled(cols: cols, rows: rows) }
        }
        model.selectedPoint = -1
    }
}
