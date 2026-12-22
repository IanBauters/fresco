// Fresco — Design tab: plan the ceiling and the projectors before going on site.
import SwiftUI
import UniformTypeIdentifiers

struct DesignView: View {
    @EnvironmentObject var model: ShowModel
    @State private var mode = DesignViewMode.projectors
    @State private var flip = false
    @State private var tool = DesignTool.look
    @State private var radius = 2.0
    @State private var strength = 1.0
    @State private var cameraToken = 0
    @State private var showScanOptions = false
    @State private var scanOptions = ShowModel.ScanOptions()

    var body: some View {
        HSplitView {
            ZStack(alignment: .topLeading) {
                DesignSceneView(model: model, mode: mode, flipPreview: flip, sculpting: tool == .sculpt, aiming: tool == .aim,
                                brushRadius: radius, brushStrength: strength, resetCamera: cameraToken)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Picker("", selection: $mode) {
                            ForEach(DesignViewMode.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 440)
                        Button("Reset View") { cameraToken += 1 }
                    }
                    HStack(spacing: 10) {
                        Picker("", selection: $tool) {
                            ForEach(DesignTool.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 300)
                        if mode == .canvas || mode == .video {
                            Toggle("Flip preview", isOn: $flip)
                        }
                    }
                    if let hint = hint {
                        Text(hint).font(.caption).foregroundStyle(.white.opacity(0.85))
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.62)))
                .environment(\.colorScheme, .dark)
                .padding(10)
            }
            .frame(minWidth: 520)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    summary
                    ceilingSection
                    roomSection
                    zoneSection
                    sculptSection
                    projectorsSection
                    if let id = model.designSelection, model.design.projectors.contains(where: { $0.id == id }) {
                        ProjectorEditor(id: id)
                    }
                    applySection
                }
                .padding(12)
            }
            .frame(minWidth: 340, idealWidth: 380, maxWidth: 460)
        }
        .sheet(isPresented: $showScanOptions) { scanSheet }
    }

    private var hint: String? {
        switch tool {
        case .sculpt: return "Push/pull: drag up on the ceiling to raise it, drag down to lower it."
        case .aim:
            return model.designSelection == nil ? "Aim: first select a projector in the list."
                                                : "Aim: click a point on the ceiling. The selected projector turns to it."
        case .look:
            return mode == .brightness ? "Blue: dark · green · yellow · red: 400 lux and more" : nil
        }
    }

    // MARK: Summary

    private var summary: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                if let a = model.designAnalysis, !model.design.projectors.isEmpty {
                    Text(String(format: "%.0f %% of the projection area is lit", a.coveredFraction * 100)).font(.headline)
                    Text(String(format: "Darkest lit point %.0f lux, average %.0f lux", a.minLux, a.meanLux)).foregroundStyle(.secondary)
                } else {
                    Text("Add projectors, or place them automatically.").foregroundStyle(.secondary)
                }
                if model.designBusy { ProgressView().controlSize(.small) }
                ForEach(model.designWarnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }

    // MARK: Ceiling

    private func ceilingValue(_ kp: WritableKeyPath<CeilingModel, Double>) -> Binding<Double> {
        Binding(get: { model.design.ceiling[keyPath: kp] }, set: { v in model.updateDesign { $0.ceiling[keyPath: kp] = v } })
    }

    private var ceilingSection: some View {
        GroupBox("Ceiling") {
            VStack(alignment: .leading, spacing: 8) {
                if !model.design.ceiling.scan.isEmpty {
                    HStack {
                        Label("Shape from an imported scan", systemImage: "cube.transparent")
                        Spacer()
                        Button("Remove Scan") { model.removeScan() }
                    }
                } else {
                    Picker("Shape", selection: Binding(get: { model.design.ceiling.kind }, set: { v in model.updateDesign { $0.ceiling.kind = v } })) {
                        ForEach(VaultKind.allCases) { Text($0.title).tag($0) }
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    metres("Length", \.length)
                    metres("Width", \.width)
                    if model.design.ceiling.scan.isEmpty {
                        metres(model.design.ceiling.kind == .flat ? "Ceiling height" : "Wall height", \.wallHeight)
                        if model.design.ceiling.kind != .flat { metres("Vault rise", \.rise) }
                        if model.design.ceiling.kind == .roundCross || model.design.ceiling.kind == .pointedCross {
                            GridRow {
                                Text("Bays")
                                Stepper("\(model.design.ceiling.bays)", value: Binding(get: { model.design.ceiling.bays },
                                                                                       set: { v in model.updateDesign { $0.ceiling.bays = max(1, v) } }), in: 1...40)
                            }
                        }
                    }
                }
                Text("Wall height: floor to where the vault starts. Rise: from there to the top of the vault.")
                    .font(.caption).foregroundStyle(.secondary)

                Divider()
                Text("Projection area").font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                    metres("From (along)", \.areaX0)
                    metres("To (along)", \.areaX1)
                    GridRow {
                        Text("Across")
                        HStack {
                            TextField("", value: Binding(get: { model.design.ceiling.areaS0 * 100 }, set: { v in model.updateDesign { $0.ceiling.areaS0 = v / 100 } }),
                                      format: .number.precision(.fractionLength(0))).frame(width: 50)
                            Text("% to")
                            TextField("", value: Binding(get: { model.design.ceiling.areaS1 * 100 }, set: { v in model.updateDesign { $0.ceiling.areaS1 = v / 100 } }),
                                      format: .number.precision(.fractionLength(0))).frame(width: 50)
                            Text("% of the curve")
                        }
                    }
                }
                let size = CeilingSurface(model.design.ceiling).areaSize
                Text(String(format: "Area: %.1f m along × %.1f m across the curve", size.along, size.across)).foregroundStyle(.secondary)
                if !model.canvasMatchesArea {
                    HStack {
                        Label("The canvas has a different shape than the area.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
                        Button("Fix Canvas") { model.fitCanvasToArea() }.disabled(model.locked)
                    }
                }
            }
            .padding(4)
        }
    }

    @ViewBuilder private func metres(_ label: String, _ kp: WritableKeyPath<CeilingModel, Double>) -> some View {
        GridRow {
            Text(label)
            HStack {
                TextField("", value: ceilingValue(kp), format: .number.precision(.fractionLength(0...2))).frame(width: 70)
                Text("m")
            }
        }
    }

    // MARK: Side aisles and keep-free zone

    private var roomSection: some View {
        GroupBox("Side aisles and arcades") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Side aisles behind arcades (both sides)", isOn: Binding(
                    get: { model.design.ceiling.aisleDepth > 0 },
                    set: { on in model.updateDesign { $0.ceiling.aisleDepth = on ? max($0.ceiling.aisleDepth, 4) : 0 } }))
                if model.design.ceiling.aisleDepth > 0 {
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                        metres("Aisle depth", \.aisleDepth)
                        metres("Arch opening width", \.archWidth)
                        metres("Pier width", \.pierWidth)
                        metres("Arch height (top)", \.archHeight)
                        metres("First opening at", \.arcadeStart)
                    }
                    Text("Measure the arch height from the floor to the top of the opening. Fresco warns when light hits a pier or the wall above the arches.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(4)
        }
    }

    private var zoneSection: some View {
        GroupBox("Keep-free zone (audience and orchestra)") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Use a keep-free zone", isOn: Binding(get: { model.design.ceiling.zoneOn },
                                                             set: { v in model.updateDesign { $0.ceiling.zoneOn = v } }))
                if model.design.ceiling.zoneOn {
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                        metres("From (along)", \.zoneX0)
                        metres("To (along)", \.zoneX1)
                        metres("From (across)", \.zoneY0)
                        metres("To (across)", \.zoneY1)
                        metres("Height", \.zoneHeight)
                    }
                    Button("Whole Nave") {
                        model.updateDesign { d in
                            d.ceiling.zoneX0 = 0; d.ceiling.zoneX1 = d.ceiling.length
                            d.ceiling.zoneY0 = 0; d.ceiling.zoneY1 = d.ceiling.width
                        }
                    }
                    Text("Across is measured from the left arcade line (0) to the right one. Use the height of standing people, music stands and the tallest instruments.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(4)
        }
    }

    // MARK: Push / pull

    private var sculptSection: some View {
        GroupBox("Push and pull") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Choose Push/pull above the 3D view, then drag on the ceiling.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Brush")
                    Slider(value: $radius, in: 0.3...8)
                    Text(String(format: "%.1f m", radius)).monospacedDigit().frame(width: 50)
                }
                HStack {
                    Text("Strength")
                    Slider(value: $strength, in: 0.1...3)
                    Text(String(format: "%.1f×", strength)).monospacedDigit().frame(width: 50)
                }
                HStack {
                    Button("Undo Last Stroke") { model.undoSculpt() }.disabled(model.sculptUndo == nil)
                    Button("Reset Push/Pull") { model.resetSculpt() }.disabled(model.design.ceiling.sculpt.isEmpty)
                }
                Divider()
                HStack {
                    Button("Import Scan…") { showScanOptions = true }
                    Text("OBJ, USDZ, PLY or STL").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(4)
        }
    }

    private var scanSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import a 3D scan of the ceiling").font(.headline)
            Picker("Up axis", selection: $scanOptions.zUp) {
                Text("Y up (most OBJ and USDZ files)").tag(false)
                Text("Z up").tag(true)
            }
            Picker("Unit", selection: $scanOptions.unitScale) {
                Text("Metres").tag(1.0)
                Text("Centimetres").tag(0.01)
                Text("Millimetres").tag(0.001)
            }
            Toggle("Turn 90° (length and width the other way round)", isOn: $scanOptions.swapAxes)
            HStack {
                Text("Lowest point of the scan is")
                TextField("", value: $scanOptions.lowestPointHeight, format: .number).frame(width: 60)
                Text("m above the floor (0 if the floor is in the scan)")
            }
            Text("Fresco uses the highest surface that faces down at each place, so lamps under the vault are ignored. The scan replaces the vault shape.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { showScanOptions = false }
                Button("Choose File…") {
                    showScanOptions = false
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = ["obj", "usdz", "usd", "ply", "stl"].compactMap { UTType(filenameExtension: $0) }
                    if panel.runModal() == .OK, let url = panel.url { model.importScan(url, options: scanOptions) }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    // MARK: Projectors

    private var projectorsSection: some View {
        GroupBox("Projectors") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("Place Automatically") { model.autoPlaceProjectors() }
                    Menu("Add") {
                        ForEach(ProjectorModel.presets, id: \.self) { p in
                            Button(p.name) { model.addProjector(p) }
                        }
                    }
                    .frame(width: 80)
                }
                Picker("Placement", selection: Binding(get: { model.design.placement }, set: { v in model.updateDesign { $0.placement = v } })) {
                    ForEach(PlacementMode.allCases) { Text($0.title).tag($0) }
                }
                Text(model.design.placement == .crossed
                     ? "Place Automatically gives each tile of the Arrange grid (Setup tab: \(model.doc.arrangeCols) × \(model.doc.arrangeRows), \(Int(model.doc.arrangeOverlap)) % overlap) a projector on the opposite side of the room, aimed across. With side aisles, each lens goes to the centre of an arch opening."
                     : "Place Automatically puts one projector under each tile of the Arrange grid (Setup tab: \(model.doc.arrangeCols) × \(model.doc.arrangeRows), \(Int(model.doc.arrangeOverlap)) % overlap), pointing up.")
                    .font(.caption).foregroundStyle(.secondary)
                if model.design.placement == .crossed {
                    HStack {
                        Text("Lens")
                        TextField("", value: Binding(get: { model.design.sideSetback }, set: { v in model.updateDesign { $0.sideSetback = v } }),
                                  format: .number.precision(.fractionLength(0...2))).frame(width: 60)
                        Text("m behind the arcade line (negative: in the nave)")
                    }
                }
                Text("Lens height above the floor:").font(.caption).foregroundStyle(.secondary)
                HStack {
                    TextField("", value: Binding(get: { model.design.floorHeight }, set: { v in model.updateDesign { $0.floorHeight = max(0, v) } }),
                              format: .number.precision(.fractionLength(0...2))).frame(width: 60)
                    Text("m above the floor")
                }
                ForEach(Array(model.design.projectors.enumerated()), id: \.element.id) { i, p in
                    projectorRow(p, index: i)
                }
            }
            .padding(4)
        }
    }

    private func projectorRow(_ p: VirtualProjector, index: Int) -> some View {
        let row = p.nodeID.flatMap { model.row($0) }
        let hue = row?.hue ?? nodeHue(index: index)
        let plan = model.designPlans[p.id]
        return HStack {
            Circle().fill(Color.node(hue)).frame(width: 12, height: 12)
            Text(p.name).fontWeight(model.designSelection == p.id ? .bold : .regular)
            Text(row.map { "→ node \($0.number)" } ?? "no node").foregroundStyle(.secondary).font(.caption)
            Spacer()
            if let plan {
                Text(String(format: "%.1f m", plan.distance)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if !plan.warnings.isEmpty { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.designSelection = p.id }
        .padding(.vertical, 2)
        .background(model.designSelection == p.id ? Color.accentColor.opacity(0.15) : .clear)
    }

    // MARK: Apply

    private var applySection: some View {
        GroupBox("Use the design") {
            VStack(alignment: .leading, spacing: 8) {
                Button("Send Starting Warp to Nodes…") { model.applyDesignToNodes() }
                    .disabled(model.locked)
                Text("Gives each linked node the region and warp from the design. On site, you only fine-tune.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Export Content Template…") { model.exportTemplate() }
                Text("A PNG at canvas size with a 1 m grid, the bays and the node regions, for the people who make the video.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(4)
        }
    }
}

enum DesignTool: String, CaseIterable, Identifiable {
    case look, sculpt, aim
    var id: String { rawValue }
    var title: String {
        switch self {
        case .look: return "Look around"
        case .sculpt: return "Push/pull"
        case .aim: return "Aim"
        }
    }
}

struct ProjectorEditor: View {
    @EnvironmentObject var model: ShowModel
    let id: String

    private var p: VirtualProjector? { model.design.projectors.first { $0.id == id } }

    private func value(_ kp: WritableKeyPath<VirtualProjector, Double>) -> Binding<Double> {
        Binding(get: { p?[keyPath: kp] ?? 0 }, set: { v in model.updateProjector(id) { $0[keyPath: kp] = v } })
    }

    var body: some View {
        if let p {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("Name", text: Binding(get: { p.name }, set: { v in model.updateProjector(id) { $0.name = v } }))
                            .font(.headline)
                        Button("Duplicate") { model.duplicateProjector(id) }
                        Button("Delete", role: .destructive) { model.deleteProjector(id) }
                    }
                    Picker("Node", selection: Binding(get: { p.nodeID ?? "" }, set: { v in model.updateProjector(id) { $0.nodeID = v.isEmpty ? nil : v } })) {
                        Text("None").tag("")
                        ForEach(model.rows) { r in Text("\(r.number): \(r.name)").tag(r.id) }
                    }
                    Text("\(p.model.name): \(p.model.pixelsWide) × \(p.model.pixelsHigh), \(Int(p.model.lumens)) lumens")
                        .font(.caption).foregroundStyle(.secondary)
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                        number("Along (x)", \.x, "m")
                        number("Across (y)", \.y, "m")
                        number("Height (z)", \.z, "m")
                        angle("Turn", \.yaw, -180...180)
                        angle("Tilt", \.pitch, -90...90)
                        angle("Roll", \.roll, -180...180)
                        GridRow {
                            Text("Zoom")
                            HStack {
                                Slider(value: value(\.throwRatio), in: p.model.throwMin...p.model.throwMax)
                                Text(String(format: "%.2f:1", p.throwRatio)).monospacedDigit().frame(width: 60)
                            }
                        }
                    }
                    Text("Tilt 90° points straight up. The zoom is the throw ratio: distance ÷ image width.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let plan = model.designPlans[id] {
                        let w = plan.distance / p.throwRatio
                        Text(String(format: "%.1f m to the ceiling, image about %.1f × %.1f m, %.1f mm per pixel",
                                    plan.distance, w, w * p.model.aspect, w / Double(p.model.pixelsWide) * 1000))
                            .font(.caption)
                        ForEach(plan.warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption) }
                    }
                }
                .padding(4)
            }
        }
    }

    @ViewBuilder private func number(_ label: String, _ kp: WritableKeyPath<VirtualProjector, Double>, _ unit: String) -> some View {
        GridRow {
            Text(label)
            HStack {
                TextField("", value: value(kp), format: .number.precision(.fractionLength(0...2))).frame(width: 70)
                Stepper("", value: value(kp), step: 0.1).labelsHidden()
                Text(unit)
            }
        }
    }

    @ViewBuilder private func angle(_ label: String, _ kp: WritableKeyPath<VirtualProjector, Double>, _ range: ClosedRange<Double>) -> some View {
        GridRow {
            Text(label)
            HStack {
                Slider(value: value(kp), in: range)
                TextField("", value: value(kp), format: .number.precision(.fractionLength(0...1))).frame(width: 55)
                Text("°")
            }
        }
    }
}
