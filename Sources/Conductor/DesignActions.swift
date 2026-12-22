// Fresco — Design tab actions: analysis, automatic placement, push/pull, scan import, apply to nodes, template.
import Foundation
import AppKit
import ModelIO
import UniformTypeIdentifiers
import ImageIO
import simd

extension ShowModel {
    var design: DesignDocument { doc.design }

    /// Changes the design, then saves and recalculates.
    func updateDesign(_ body: (inout DesignDocument) -> Void) {
        var d = doc.design
        body(&d)
        guard d.ceiling.isValid else { return }
        // Keep the projection area inside the ceiling.
        d.ceiling.areaX0 = min(max(d.ceiling.areaX0, 0), d.ceiling.length - 0.5)
        d.ceiling.areaX1 = min(max(d.ceiling.areaX1, d.ceiling.areaX0 + 0.5), d.ceiling.length)
        d.ceiling.areaS0 = min(max(d.ceiling.areaS0, 0), 0.99)
        d.ceiling.areaS1 = min(max(d.ceiling.areaS1, d.ceiling.areaS0 + 0.01), 1)
        guard d != doc.design else { return }
        doc.design = d
        save()
        scheduleDesignAnalysis()
    }

    func updateProjector(_ id: String, _ body: (inout VirtualProjector) -> Void) {
        updateDesign { d in
            guard let i = d.projectors.firstIndex(where: { $0.id == id }) else { return }
            var p = d.projectors[i]
            body(&p)
            p.throwRatio = min(max(p.throwRatio, p.model.throwMin), p.model.throwMax)
            if [p.x, p.y, p.z, p.yaw, p.pitch, p.roll].allSatisfy({ $0.isFinite }) { d.projectors[i] = p }
        }
    }

    /// Coverage, brightness and node plans, calculated off the main thread. Only the newest result is kept.
    func scheduleDesignAnalysis() {
        designWork?.cancel()
        designGeneration += 1
        let generation = designGeneration
        let design = doc.design
        let W = doc.canvasWidth, H = doc.canvasHeight
        designBusy = true
        let work = DispatchWorkItem {
            let surface = CeilingSurface(design.ceiling)
            let analysis = DesignAnalysis.compute(surface: surface, projectors: design.projectors)
            var plans: [String: NodePlan] = [:]
            var warnings: [String] = []
            for p in design.projectors {
                if let plan = DesignPlanner.plan(p, surface: surface, canvasWidth: W, canvasHeight: H) {
                    plans[p.id] = plan
                    warnings += plan.warnings.map { "\(p.name): \($0)" }
                } else {
                    warnings.append("\(p.name): its image does not land on the projection area.")
                }
            }
            Task { @MainActor [weak self] in
                guard let self, generation == self.designGeneration else { return }
                self.designAnalysis = analysis
                self.designPlans = plans
                self.designWarnings = warnings
                self.designBusy = false
                self.designAnalysisVersion += 1
            }
        }
        designWork = work
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    // MARK: Projectors

    func addProjector(_ model: ProjectorModel) {
        var p = VirtualProjector()
        let c = design.ceiling
        p.name = "P\(design.projectors.count + 1)"
        p.model = model
        p.throwRatio = model.throwMin
        p.x = (c.areaX0 + c.areaX1) / 2
        p.y = c.width / 2
        p.z = design.floorHeight
        updateDesign { $0.projectors.append(p) }
        designSelection = p.id
    }

    func duplicateProjector(_ id: String) {
        guard var p = design.projectors.first(where: { $0.id == id }) else { return }
        p.id = UUID().uuidString
        p.name += " copy"
        p.nodeID = nil
        p.x = min(p.x + 2, design.ceiling.length)
        updateDesign { $0.projectors.append(p) }
        designSelection = p.id
    }

    func deleteProjector(_ id: String) {
        updateDesign { $0.projectors.removeAll { $0.id == id } }
        if designSelection == id { designSelection = nil }
    }

    func autoPlaceProjectors() {
        let run = { [weak self] in
            guard let self else { return }
            let surface = CeilingSurface(self.design.ceiling)
            let model = self.design.projectors.first?.model ?? .epsonEBL260F
            let placed = DesignPlanner.autoPlace(surface: surface, cols: max(1, self.doc.arrangeCols), rows: max(1, self.doc.arrangeRows),
                                                 overlap: self.doc.arrangeOverlap / 100, lensHeight: self.design.floorHeight,
                                                 model: model, nodeIDs: self.doc.order,
                                                 mode: self.design.placement, setback: self.design.sideSetback)
            self.updateDesign { $0.projectors = placed.projectors }
            self.designSelection = placed.projectors.first?.id
            if !placed.warnings.isEmpty {
                self.alert = AlertInfo(title: "Placed, with warnings", message: placed.warnings.joined(separator: "\n"))
            }
        }
        if design.projectors.isEmpty {
            run()
        } else {
            alert = AlertInfo(title: "Replace all virtual projectors?",
                              message: "Fresco places \(max(1, doc.arrangeCols) * max(1, doc.arrangeRows)) projectors (\(doc.arrangeCols) × \(doc.arrangeRows), the Arrange grid of the Setup tab): \(design.placement == .crossed ? "crossed, from the sides of the room" : "under the projection area, pointing up").",
                              confirm: "Place", destructive: true, action: run)
        }
    }

    /// Turns the selected projector so the centre of its image lands on the ceiling at (x, y).
    /// The width of the image keeps its direction as far as possible. The zoom does not change.
    func aimSelected(x: Double, y: Double) {
        guard let id = designSelection, let p = design.projectors.first(where: { $0.id == id }) else { return }
        let surface = CeilingSurface(design.ceiling)
        let target = surface.point(x, y)
        let right = ProjectorFrame(p).right
        updateProjector(id) { Aim.aim(&$0, at: target, widthAxis: right) }
    }

    // MARK: Push and pull

    func beginSculpt() {
        sculptUndo = design.ceiling
    }

    /// Raises (+) or lowers (−) the ceiling around (x, y), with a soft round brush.
    func sculpt(x: Double, y: Double, amount: Double, radius: Double) {
        updateDesign { d in
            var c = d.ceiling
            if c.sculpt.isEmpty {
                c.sculptCols = 145
                c.sculptRows = 89
                c.sculpt = [Float](repeating: 0, count: c.sculptCols * c.sculptRows)
            }
            let sigma = max(radius / 2, 0.05)
            for j in 0..<c.sculptRows {
                let gy = c.width * Double(j) / Double(c.sculptRows - 1)
                guard abs(gy - y) <= radius else { continue }
                for i in 0..<c.sculptCols {
                    let gx = c.length * Double(i) / Double(c.sculptCols - 1)
                    guard abs(gx - x) <= radius else { continue }
                    let d2 = (gx - x) * (gx - x) + (gy - y) * (gy - y)
                    guard d2 <= radius * radius else { continue }
                    let k = j * c.sculptCols + i
                    c.sculpt[k] = max(-20, min(20, c.sculpt[k] + Float(amount * exp(-d2 / (2 * sigma * sigma)))))
                }
            }
            d.ceiling = c
        }
    }

    func undoSculpt() {
        guard let u = sculptUndo else { return }
        updateDesign { $0.ceiling = u }
        sculptUndo = nil
    }

    func resetSculpt() {
        sculptUndo = design.ceiling
        updateDesign { d in
            d.ceiling.sculpt = []
            d.ceiling.sculptCols = 0
            d.ceiling.sculptRows = 0
        }
    }

    // MARK: Canvas and nodes

    /// Canvas height that matches the shape of the projection area, keeping the canvas width.
    var areaCanvasHeight: Double {
        let size = CeilingSurface(design.ceiling).areaSize
        return (doc.canvasWidth * size.across / max(size.along, 0.01)).rounded()
    }

    var canvasMatchesArea: Bool {
        abs(areaCanvasHeight - doc.canvasHeight) / doc.canvasHeight < 0.02
    }

    func fitCanvasToArea() {
        setCanvas(width: doc.canvasWidth, height: areaCanvasHeight)
        scheduleDesignAnalysis()
    }

    /// Sends the region and starting warp of every linked virtual projector to its node.
    func applyDesignToNodes() {
        let linked = design.projectors.filter { p in p.nodeID.map { doc.nodes[$0] != nil } ?? false }
        guard !linked.isEmpty else {
            alert = AlertInfo(title: "No projectors are linked to nodes",
                              message: "Select a virtual projector and choose its node, or use Place Automatically.")
            return
        }
        guard !designBusy else {
            alert = AlertInfo(title: "Still calculating", message: "Wait a moment, then try again.")
            return
        }
        alert = AlertInfo(title: "Send the design to \(linked.count) nodes?",
                          message: "Their region and warp are replaced by the values from the design. You then fine-tune them on site in the Setup tab.",
                          confirm: "Send", destructive: true) { [weak self] in
            guard let self else { return }
            var missing: [String] = []
            for p in linked {
                guard let id = p.nodeID, let plan = self.designPlans[p.id] else {
                    missing.append(p.name)
                    continue
                }
                self.update(id) { cfg in
                    cfg.region = plan.region
                    cfg.warp = plan.warp
                }
            }
            if !missing.isEmpty {
                self.alert = AlertInfo(title: "Some projectors were skipped", message: "\(missing.joined(separator: ", ")): their image does not land on the projection area.")
            }
        }
    }

    // MARK: Scan import

    struct ScanOptions {
        var zUp = false              // false: Y up (OBJ, USDZ), true: Z up
        var unitScale = 1.0          // 1 = metres, 0.01 = centimetres, 0.001 = millimetres
        var swapAxes = false         // length and width the other way round
        var lowestPointHeight = 0.0  // m above the floor of the lowest point in the scan (0 if the floor is in the scan)
    }

    func importScan(_ url: URL, options: ScanOptions) {
        designBusy = true
        let path = url.path
        DispatchQueue.global(qos: .userInitiated).async {
            let result = ShowModel.loadScan(URL(fileURLWithPath: path), options: options)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.designBusy = false
                guard let r = result else {
                    self.alert = AlertInfo(title: "Cannot use this scan",
                                           message: "Fresco found no ceiling in the file. Check the up axis and the unit, and use OBJ, USDZ, PLY or STL.")
                    return
                }
                self.updateDesign { d in
                    d.ceiling.length = r.length
                    d.ceiling.width = r.width
                    d.ceiling.scanCols = 161
                    d.ceiling.scanRows = 97
                    d.ceiling.scan = r.heights
                    d.ceiling.sculpt = []
                    d.ceiling.sculptCols = 0
                    d.ceiling.sculptRows = 0
                    d.ceiling.areaX0 = 0
                    d.ceiling.areaX1 = r.length
                    d.ceiling.areaS0 = 0
                    d.ceiling.areaS1 = 1
                }
            }
        }
    }

    func removeScan() {
        updateDesign { d in
            d.ceiling.scan = []
            d.ceiling.scanCols = 0
            d.ceiling.scanRows = 0
        }
    }

    nonisolated static func loadScan(_ url: URL, options: ScanOptions) -> (length: Double, width: Double, heights: [Float])? {
        let asset = MDLAsset(url: url)
        let meshes = asset.childObjects(of: MDLMesh.self).compactMap { $0 as? MDLMesh }
        var triangles: [(Vec3, Vec3, Vec3)] = []
        triangles.reserveCapacity(200_000)
        for mesh in meshes {
            guard let attr = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3) else { continue }
            let m = MDLTransform.globalTransform(with: mesh, atTime: 0)
            let count = mesh.vertexCount
            var verts = [Vec3]()
            verts.reserveCapacity(count)
            for i in 0..<count {
                let p = attr.dataStart.advanced(by: i * attr.stride).assumingMemoryBound(to: Float.self)
                let v = m * SIMD4<Float>(p[0], p[1], p[2], 1)
                var x = Double(v.x) * options.unitScale
                var y = Double(options.zUp ? v.y : -v.z) * options.unitScale
                let z = Double(options.zUp ? v.z : v.y) * options.unitScale
                if options.swapAxes { swap(&x, &y) }
                verts.append(Vec3(x, y, z))
            }
            for case let sub as MDLSubmesh in mesh.submeshes ?? [] where sub.geometryType == .triangles {
                let buffer = sub.indexBuffer.map()
                let n = sub.indexCount
                func index(_ k: Int) -> Int {
                    switch sub.indexType {
                    case .uInt16: return Int(buffer.bytes.assumingMemoryBound(to: UInt16.self)[k])
                    case .uInt8: return Int(buffer.bytes.assumingMemoryBound(to: UInt8.self)[k])
                    default: return Int(buffer.bytes.assumingMemoryBound(to: UInt32.self)[k])
                    }
                }
                var k = 0
                while k + 2 < n {
                    let a = index(k), b = index(k + 1), c = index(k + 2)
                    if a < count, b < count, c < count { triangles.append((verts[a], verts[b], verts[c])) }
                    k += 3
                }
            }
        }
        guard let grid = ScanImport.heightGrid(triangles: triangles) else { return nil }
        // Floor at z = 0.
        let floorZ = grid.minZ - options.lowestPointHeight
        return (grid.length, grid.width, grid.heights.map { $0 - Float(floorZ) })
    }

    // MARK: Content template

    /// The canvas as an image: 1 m grid on the ceiling, bays, node regions and numbers.
    func templateImage(maxWidth: Int) -> CGImage? {
        let W = doc.canvasWidth, H = doc.canvasHeight
        let scale = min(1, Double(maxWidth) / W)
        let w = Int(W * scale), h = Int(H * scale)
        guard w > 16, h > 16,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // Draw with y down, in canvas pixels.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        ctx.setFillColor(CGColor(gray: 0.08, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

        let c = design.ceiling
        let surface = CeilingSurface(c)
        let size = surface.areaSize
        let px = W / max(size.along, 0.01)        // canvas pixels per metre along
        let py = H / max(size.across, 0.01)       // per metre across
        ctx.setLineWidth(max(1, 2 / scale))
        ctx.setStrokeColor(CGColor(gray: 0.35, alpha: 1))
        var m = 0.0
        while m <= size.along + 0.001 {
            ctx.move(to: CGPoint(x: m * px, y: 0)); ctx.addLine(to: CGPoint(x: m * px, y: H)); m += 1
        }
        m = 0
        while m <= size.across + 0.001 {
            ctx.move(to: CGPoint(x: 0, y: m * py)); ctx.addLine(to: CGPoint(x: W, y: m * py)); m += 1
        }
        ctx.strokePath()

        if c.kind == .roundCross || c.kind == .pointedCross {
            ctx.setStrokeColor(CGColor(red: 0.9, green: 0.75, blue: 0.3, alpha: 1))
            ctx.setLineWidth(max(2, 5 / scale))
            let bay = c.length / Double(max(c.bays, 1))
            var bx = ceil(c.areaX0 / bay) * bay
            while bx <= c.areaX1 + 0.001 {
                let x = (bx - c.areaX0) * px
                ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: H))
                bx += bay
            }
            ctx.strokePath()
        }

        for row in rows {
            guard let r = doc.nodes[row.id]?.region else { continue }
            let colour = NSColor(calibratedHue: CGFloat(row.hue), saturation: 0.75, brightness: 1, alpha: 1).cgColor
            ctx.setStrokeColor(colour)
            ctx.setLineWidth(max(2, 6 / scale))
            ctx.stroke(CGRect(x: r.x0, y: r.y0, width: r.width, height: r.height))
            let label = NSAttributedString(string: "\(row.number)", attributes: [
                .font: NSFont.systemFont(ofSize: CGFloat(min(r.width, r.height) * 0.25), weight: .heavy),
                .foregroundColor: NSColor(cgColor: colour) ?? .white
            ])
            ctx.saveGState()
            ctx.translateBy(x: CGFloat((r.x0 + r.x1) / 2), y: CGFloat((r.y0 + r.y1) / 2))
            ctx.scaleBy(x: 1, y: -1)
            let line = CTLineCreateWithAttributedString(label)
            let b = CTLineGetImageBounds(line, ctx)
            ctx.textPosition = CGPoint(x: -b.midX, y: -b.midY)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }

        let note = NSAttributedString(string: String(format: "  Fresco canvas %d × %d px  ·  %.1f m along × %.1f m across the vault  ·  1 m grid  ·  left edge = %.1f m from the start of the church",
                                                     Int(W), Int(H), size.along, size.across, c.areaX0),
                                      attributes: [.font: NSFont.systemFont(ofSize: CGFloat(H * 0.018), weight: .medium), .foregroundColor: NSColor.white])
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(H * 0.03))
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(CTLineCreateWithAttributedString(note), ctx)
        ctx.restoreGState()
        return ctx.makeImage()
    }

    func exportTemplate() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Fresco canvas template.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let image = templateImage(maxWidth: 8192),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            alert = AlertInfo(title: "Cannot make the template", message: "The canvas is too large or not valid.")
            return
        }
        CGImageDestinationAddImage(dest, image, nil)
        if !CGImageDestinationFinalize(dest) {
            alert = AlertInfo(title: "Cannot save the template", message: url.path)
        }
    }
}
