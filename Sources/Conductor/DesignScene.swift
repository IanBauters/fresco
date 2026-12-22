// Fresco — 3D view of the design (SceneKit): the vault, the projection area, the projectors and their light.
import SwiftUI
import SceneKit
import AVFoundation

enum DesignViewMode: String, CaseIterable, Identifiable {
    case projectors, brightness, canvas, video
    var id: String { rawValue }

    var title: String {
        switch self {
        case .projectors: return "Projectors"
        case .brightness: return "Brightness"
        case .canvas: return "Canvas template"
        case .video: return "Show video"
        }
    }
}

/// SCNView with push/pull on the ceiling and click-to-select on projectors.
final class DesignSCNView: SCNView {
    var sculptMode = false
    var aimMode = false
    var onAim: ((Double, Double) -> Void)?
    var onSculptBegin: (() -> Void)?
    var onSculpt: ((Double, Double, Double) -> Void)?
    var onSelectProjector: ((String) -> Void)?
    private var sculptPoint: (Double, Double)?

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let hits = hitTest(p, options: [SCNHitTestOption.searchMode: SCNHitTestSearchMode.all.rawValue])
        if aimMode, let h = hits.first(where: { $0.node.name == "surface" }) {
            let w = h.worldCoordinates
            onAim?(Double(w.x), -Double(w.z))
            return
        }
        if sculptMode, let h = hits.first(where: { $0.node.name == "surface" }) {
            let w = h.worldCoordinates
            sculptPoint = (Double(w.x), -Double(w.z))
            onSculptBegin?()
            return
        }
        if let h = hits.first(where: { $0.node.name?.hasPrefix("projector:") == true }), let name = h.node.name {
            onSelectProjector?(String(name.dropFirst("projector:".count)))
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let sp = sculptPoint {
            // Drag up: the ceiling goes up. Drag down: it comes down.
            onSculpt?(sp.0, sp.1, Double(-event.deltaY) * 0.01)
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if sculptPoint != nil {
            sculptPoint = nil
            return
        }
        super.mouseUp(with: event)
    }
}

@inline(__always) private func scn(_ v: Vec3) -> SCNVector3 {
    SCNVector3(CGFloat(v.x), CGFloat(v.z), CGFloat(-v.y))
}

struct DesignSceneView: NSViewRepresentable {
    @ObservedObject var model: ShowModel
    var mode: DesignViewMode
    var flipPreview: Bool
    var sculpting: Bool
    var aiming: Bool
    var brushRadius: Double
    var brushStrength: Double
    var resetCamera: Int

    func makeCoordinator() -> DesignSceneCoordinator { DesignSceneCoordinator() }

    func makeNSView(context: Context) -> DesignSCNView {
        let v = DesignSCNView(frame: .zero)
        v.scene = context.coordinator.scene
        v.allowsCameraControl = true
        v.backgroundColor = NSColor(calibratedWhite: 0.05, alpha: 1)
        v.antialiasingMode = .multisampling4X
        v.rendersContinuously = false
        context.coordinator.view = v
        return v
    }

    func updateNSView(_ v: DesignSCNView, context: Context) {
        let model = self.model
        let radius = brushRadius, strength = brushStrength
        v.sculptMode = sculpting
        v.aimMode = aiming
        v.onAim = { x, y in model.aimSelected(x: x, y: y) }
        v.allowsCameraControl = true
        v.onSculptBegin = { model.beginSculpt() }
        v.onSculpt = { x, y, amount in model.sculpt(x: x, y: y, amount: amount * strength, radius: radius) }
        v.onSelectProjector = { id in model.designSelection = id }
        context.coordinator.update(model: model, mode: mode, flip: flipPreview, resetCamera: resetCamera)
    }
}

@MainActor
final class DesignSceneCoordinator {
    let scene = SCNScene()
    weak var view: SCNView?

    private let surfaceNode = SCNNode()
    private let roomNode = SCNNode()
    private let areaNode = SCNNode()
    private let projectorsNode = SCNNode()
    private let cameraNode = SCNNode()
    private let material = SCNMaterial()

    private var surface: CeilingSurface?
    private var ceiling: CeilingModel?
    private var projectors: [VirtualProjector] = []
    private var cameraToken = -1
    private var player: AVPlayer?
    private var playerURL: URL?
    private var loopObserver: NSObjectProtocol?

    private let cols = 161, rows = 97

    init() {
        surfaceNode.name = "surface"
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.diffuse.wrapS = .clamp
        material.diffuse.wrapT = .clamp
        scene.rootNode.addChildNode(surfaceNode)
        scene.rootNode.addChildNode(roomNode)
        scene.rootNode.addChildNode(areaNode)
        scene.rootNode.addChildNode(projectorsNode)
        let camera = SCNCamera()
        camera.fieldOfView = 70
        camera.zNear = 0.05
        camera.zFar = 300
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
    }

    func update(model: ShowModel, mode: DesignViewMode, flip: Bool, resetCamera: Int) {
        let design = model.doc.design
        var ceilingChanged = false
        if design.ceiling != ceiling {
            ceiling = design.ceiling
            surface = CeilingSurface(design.ceiling)
            rebuildSurface()
            rebuildRoom()
            ceilingChanged = true
        }
        guard let surface else { return }
        if ceilingChanged || resetCamera != cameraToken {
            if cameraToken == -1 || resetCamera != cameraToken { placeCamera(surface) }
            cameraToken = resetCamera
        }
        let hues = model.rows.map { "\($0.id)=\($0.hue)" }.joined(separator: ",")
        let projectorKey = hues + "|" + (model.designSelection ?? "")
        if ceilingChanged || design.projectors != projectors || projectorKey != lastProjectorKey {
            projectors = design.projectors
            lastProjectorKey = projectorKey
            rebuildProjectors(surface, model: model)
        }
        var key = "\(model.designAnalysisVersion)|\(mode.rawValue)|\(flip)|\(hues)"
        if mode == .canvas {
            key += "|\(model.doc.canvasWidth)x\(model.doc.canvasHeight)|" + model.doc.order.compactMap { model.doc.nodes[$0]?.region }
                .map { "\($0.x0),\($0.y0),\($0.x1),\($0.y1)" }.joined(separator: ";")
        }
        if ceilingChanged || key != lastColourKey {
            lastColourKey = key
            recolour(surface, model: model, mode: mode, flip: flip)
        }
        updateMaterial(model: model, mode: mode)
        view?.needsDisplay = true
    }

    private var lastColourKey = ""
    private var lastProjectorKey = ""

    // MARK: Geometry

    private var uvs: [SIMD2<Float>] = []

    private func rebuildSurface() {
        guard let surface else { return }
        var positions: [SCNVector3] = []
        var normals: [SCNVector3] = []
        positions.reserveCapacity(cols * rows)
        uvs = []
        uvs.reserveCapacity(cols * rows)
        for j in 0..<rows {
            let y = surface.width * Double(j) / Double(rows - 1)
            for i in 0..<cols {
                let x = surface.length * Double(i) / Double(cols - 1)
                positions.append(scn(surface.point(x, y)))
                normals.append(scn(surface.normal(x, y)))
                let (u, v) = surface.worldToCanvas(x, y)
                uvs.append(SIMD2(Float(u), Float(v)))
            }
        }
        var indices: [UInt32] = []
        indices.reserveCapacity((cols - 1) * (rows - 1) * 6)
        for j in 0..<(rows - 1) {
            for i in 0..<(cols - 1) {
                let a = UInt32(j * cols + i), b = a + 1, c = UInt32((j + 1) * cols + i), d = c + 1
                indices.append(contentsOf: [a, c, b, b, c, d])
            }
        }
        surfacePositions = positions
        surfaceNormals = normals
        surfaceIndices = indices
        surfaceNode.geometry = nil
    }

    private var surfacePositions: [SCNVector3] = []
    private var surfaceNormals: [SCNVector3] = []
    private var surfaceIndices: [UInt32] = []

    private func makeSurfaceGeometry(colours: [SIMD4<Float>], flip: Bool) {
        let n = surfacePositions.count
        guard n == cols * rows, colours.count == n else { return }
        let texcoords = uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat(flip ? 1 - $0.y : $0.y)) }
        let colourData = colours.withUnsafeBufferPointer { Data(buffer: $0) }
        let colourSource = SCNGeometrySource(data: colourData, semantic: .color, vectorCount: n, usesFloatComponents: true,
                                             componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0,
                                             dataStride: MemoryLayout<SIMD4<Float>>.stride)
        let element = SCNGeometryElement(indices: surfaceIndices, primitiveType: .triangles)
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: surfacePositions), SCNGeometrySource(normals: surfaceNormals),
                                      SCNGeometrySource(textureCoordinates: texcoords), colourSource],
                            elements: [element])
        g.materials = [material]
        surfaceNode.geometry = g
    }

    private func lines(_ points: [Vec3], colour: NSColor) -> SCNNode {
        let v = points.map(scn)
        let idx = (0..<UInt32(v.count)).map { $0 }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v)], elements: [SCNGeometryElement(indices: idx, primitiveType: .line)])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = colour
        g.materials = [m]
        return SCNNode(geometry: g)
    }

    private func rebuildRoom() {
        guard let surface, let c = ceiling else { return }
        roomNode.childNodes.forEach { $0.removeFromParentNode() }
        let aisle = surface.hasAisles ? c.aisleDepth : 0
        let floor = SCNBox(width: CGFloat(c.length), height: 0.02, length: CGFloat(c.width + 2 * aisle), chamferRadius: 0)
        let fm = SCNMaterial()
        fm.lightingModel = .constant
        fm.diffuse.contents = NSColor(calibratedWhite: 0.13, alpha: 1)
        floor.materials = [fm]
        let floorNode = SCNNode(geometry: floor)
        floorNode.position = scn(Vec3(c.length / 2, c.width / 2, -0.01))
        roomNode.addChildNode(floorNode)

        let L = c.length, W = c.width, h = surface.height(0, 0)
        var pts: [Vec3] = []
        if aisle > 0 {
            // Arcades on both sides: the outline of every arch, and the outer walls of the aisles.
            let r = c.archWidth / 2, spring = c.archHeight - r
            for side in [0.0, W] {
                pts += [Vec3(0, side, 0), Vec3(L, side, 0), Vec3(0, side, h), Vec3(L, side, h)]
                for xc in surface.openingCentres {
                    var arch: [Vec3] = [Vec3(xc - r, side, 0), Vec3(xc - r, side, spring)]
                    let steps = 16
                    for k in 0...steps {
                        let a = Double.pi * (1 - Double(k) / Double(steps))
                        arch.append(Vec3(xc + r * cos(a), side, spring + r * sin(a)))
                    }
                    arch.append(Vec3(xc + r, side, 0))
                    for k in 0..<(arch.count - 1) { pts += [arch[k], arch[k + 1]] }
                }
                let outer = side == 0 ? -aisle : W + aisle
                pts += [Vec3(0, outer, 0), Vec3(L, outer, 0), Vec3(0, outer, c.archHeight), Vec3(L, outer, c.archHeight),
                        Vec3(0, outer, 0), Vec3(0, outer, c.archHeight), Vec3(L, outer, 0), Vec3(L, outer, c.archHeight),
                        Vec3(0, outer, c.archHeight), Vec3(0, side, c.archHeight), Vec3(L, outer, c.archHeight), Vec3(L, side, c.archHeight)]
            }
            pts += [Vec3(0, 0, 0), Vec3(0, 0, h), Vec3(L, 0, 0), Vec3(L, 0, h), Vec3(0, W, 0), Vec3(0, W, h), Vec3(L, W, 0), Vec3(L, W, h)]
        } else {
            let corners = [Vec3(0, 0, 0), Vec3(L, 0, 0), Vec3(L, W, 0), Vec3(0, W, 0)]
            for k in 0..<4 {
                let a = corners[k], b = corners[(k + 1) % 4]
                pts += [a, b, a + Vec3(0, 0, h), b + Vec3(0, 0, h), a, a + Vec3(0, 0, h)]
            }
        }
        roomNode.addChildNode(lines(pts, colour: NSColor(calibratedWhite: 0.45, alpha: 1)))

        // Keep-free zone: a see-through orange block.
        if c.zoneOn, c.zoneX1 > c.zoneX0, c.zoneY1 > c.zoneY0, c.zoneHeight > 0 {
            let box = SCNBox(width: CGFloat(c.zoneX1 - c.zoneX0), height: CGFloat(c.zoneHeight),
                             length: CGFloat(c.zoneY1 - c.zoneY0), chamferRadius: 0)
            let zm = SCNMaterial()
            zm.lightingModel = .constant
            zm.diffuse.contents = NSColor.systemOrange.withAlphaComponent(0.18)
            zm.isDoubleSided = true
            zm.writesToDepthBuffer = false
            box.materials = [zm]
            let zn = SCNNode(geometry: box)
            zn.position = scn(Vec3((c.zoneX0 + c.zoneX1) / 2, (c.zoneY0 + c.zoneY1) / 2, c.zoneHeight / 2))
            zn.renderingOrder = 10
            roomNode.addChildNode(zn)
        }

        // Projection area outline, just below the ceiling.
        var area: [Vec3] = []
        let steps = 48
        func edge(_ f: (Double) -> (Double, Double)) {
            for k in 0..<steps {
                let (u0, v0) = f(Double(k) / Double(steps)), (u1, v1) = f(Double(k + 1) / Double(steps))
                area.append(surface.canvasToWorld(u0, v0) - Vec3(0, 0, 0.04))
                area.append(surface.canvasToWorld(u1, v1) - Vec3(0, 0, 0.04))
            }
        }
        edge { ($0, 0) }; edge { (1, $0) }; edge { (1 - $0, 1) }; edge { (0, 1 - $0) }
        areaNode.childNodes.forEach { $0.removeFromParentNode() }
        areaNode.addChildNode(lines(area, colour: .white))
    }

    private func placeCamera(_ surface: CeilingSurface) {
        guard let c = ceiling else { return }
        let target = surface.canvasToWorld(0.5, 0.5)
        let eye = Vec3((c.areaX0 + c.areaX1) / 2 - min(8, c.length / 3), c.width / 2, 1.7)
        cameraNode.position = scn(eye)
        cameraNode.look(at: scn(target), up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
        view?.pointOfView = cameraNode
        view?.defaultCameraController.target = scn(target)
    }

    private func projectorColour(_ p: VirtualProjector, index: Int, model: ShowModel) -> NSColor {
        let hue = p.nodeID.flatMap { id in model.rows.first { $0.id == id }?.hue } ?? nodeHue(index: index)
        return NSColor(calibratedHue: CGFloat(hue), saturation: 0.75, brightness: 1, alpha: 1)
    }

    private func rebuildProjectors(_ surface: CeilingSurface, model: ShowModel) {
        projectorsNode.childNodes.forEach { $0.removeFromParentNode() }
        for (index, p) in projectors.enumerated() {
            let f = ProjectorFrame(p)
            let selected = p.id == model.designSelection
            let colour = selected ? NSColor.white : projectorColour(p, index: index, model: model)
            let box = SCNBox(width: 0.38, height: 0.13, length: 0.3, chamferRadius: 0.02)
            let bm = SCNMaterial()
            bm.lightingModel = .constant
            bm.diffuse.contents = colour
            box.materials = [bm]
            let node = SCNNode(geometry: box)
            node.name = "projector:\(p.id)"
            node.position = scn(f.position)
            node.look(at: scn(f.position + f.forward), up: scn(f.up), localFront: SCNVector3(0, 0, -1))
            projectorsNode.addChildNode(node)

            // Light cone to the corners of the image, and the outline of the image on the ceiling.
            var pts: [Vec3] = []
            func land(_ ox: Double, _ oy: Double) -> Vec3 {
                surface.hit(origin: f.position, direction: f.ray(ox, oy)) ?? f.position + f.ray(ox, oy) * 20
            }
            for (ox, oy) in [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)] {
                pts += [f.position, land(ox, oy)]
            }
            let steps = 16
            let edges: [(Double) -> (Double, Double)] = [{ ($0, 0) }, { (1, $0) }, { (1 - $0, 1) }, { (0, 1 - $0) }]
            for e in edges {
                for k in 0..<steps {
                    let a = e(Double(k) / Double(steps)), b = e(Double(k + 1) / Double(steps))
                    pts += [land(a.0, a.1) - Vec3(0, 0, 0.03), land(b.0, b.1) - Vec3(0, 0, 0.03)]
                }
            }
            projectorsNode.addChildNode(lines(pts, colour: colour.withAlphaComponent(selected ? 1 : 0.8)))
        }
    }

    // MARK: Colours

    private func recolour(_ surface: CeilingSurface, model: ShowModel, mode: DesignViewMode, flip: Bool) {
        let n = cols * rows
        var colours = [SIMD4<Float>](repeating: SIMD4(0.25, 0.25, 0.25, 1), count: n)
        let a = model.designAnalysis
        let valid = a.map { $0.cols == cols && $0.rows == rows } ?? false
        let hues: [SIMD4<Float>] = projectors.enumerated().map { i, p in
            let c = projectorColour(p, index: i, model: model).usingColorSpace(.deviceRGB) ?? .white
            return SIMD4(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent), 1)
        }
        for k in 0..<n {
            let inArea = valid ? a!.inArea[k] : (uvs[k].x >= 0 && uvs[k].x <= 1 && uvs[k].y >= 0 && uvs[k].y <= 1)
            let count = valid ? Int(a!.count[k]) : 0
            switch mode {
            case .projectors:
                if count > 0, valid, Int(a!.brightest[k]) < hues.count {
                    var c = hues[Int(a!.brightest[k])] * (inArea ? 0.85 : 0.45)
                    if count >= 2 { c = c + (SIMD4<Float>(1, 1, 1, 1) - c) * 0.35 }
                    c.w = 1
                    colours[k] = c
                } else {
                    colours[k] = inArea ? SIMD4(0.45, 0.06, 0.06, 1) : SIMD4(0.34, 0.34, 0.36, 1)
                }
            case .brightness:
                let lux = valid ? Double(a!.lux[k]) : 0
                colours[k] = lux > 0 ? heat(lux / 400) : (inArea ? SIMD4(0.3, 0, 0, 1) : SIMD4(0.3, 0.3, 0.32, 1))
            case .canvas, .video:
                if !inArea {
                    colours[k] = SIMD4(0.3, 0.3, 0.32, 1)
                } else {
                    colours[k] = count > 0 || !valid ? SIMD4(1, 1, 1, 1) : SIMD4(0.35, 0.2, 0.2, 1)
                }
            }
        }
        makeSurfaceGeometry(colours: colours, flip: flip)
        if mode == .canvas, let image = model.templateImage(maxWidth: 2048) {
            material.diffuse.contents = image
        }
    }

    /// Blue (dark) → green → yellow → red (bright), for 0…1.
    private func heat(_ t: Double) -> SIMD4<Float> {
        let x = Float(min(max(t, 0), 1))
        let stops: [SIMD4<Float>] = [SIMD4(0.05, 0.1, 0.6, 1), SIMD4(0.1, 0.7, 0.3, 1), SIMD4(0.95, 0.9, 0.2, 1), SIMD4(0.95, 0.2, 0.1, 1)]
        let f = x * Float(stops.count - 1)
        let i = min(Int(f), stops.count - 2)
        let w = f - Float(i)
        return stops[i] + (stops[i + 1] - stops[i]) * w
    }

    private func updateMaterial(model: ShowModel, mode: DesignViewMode) {
        switch mode {
        case .projectors, .brightness:
            stopVideo()
            material.diffuse.contents = NSColor.white
        case .canvas:
            stopVideo()
        case .video:
            guard let url = model.masterURL, FileManager.default.fileExists(atPath: url.path) else {
                stopVideo()
                material.diffuse.contents = NSColor.white
                return
            }
            if playerURL != url {
                stopVideo()
                let p = AVPlayer(url: url)
                p.isMuted = true
                p.actionAtItemEnd = .none
                loopObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { [weak p] _ in
                    p?.seek(to: .zero)
                    p?.play()
                }
                player = p
                playerURL = url
                p.play()
            }
            if !(material.diffuse.contents is AVPlayer) { material.diffuse.contents = player }
            view?.rendersContinuously = true
        }
    }

    private func stopVideo() {
        player?.pause()
        if let o = loopObserver { NotificationCenter.default.removeObserver(o) }
        loopObserver = nil
        player = nil
        playerURL = nil
        view?.rendersContinuously = false
    }
}
