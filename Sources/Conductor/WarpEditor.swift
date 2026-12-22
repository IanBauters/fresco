// Fresco — warp editor: drag control points, nudge with the arrow keys. Changes show live on the projector.
import SwiftUI

struct WarpEditor: View {
    @EnvironmentObject var model: ShowModel
    let id: String
    @State private var dragging: Int?
    @FocusState private var focused: Bool

    private let margin = 0.08

    private var outputAspect: Double {
        if let s = model.row(id)?.status, s.outputWidth > 0, s.outputHeight > 0 {
            return Double(s.outputWidth) / Double(s.outputHeight)
        }
        return 16.0 / 10.0
    }

    private var outputPixels: (Double, Double) {
        if let s = model.row(id)?.status, s.outputWidth > 0, s.outputHeight > 0 {
            return (Double(s.outputWidth), Double(s.outputHeight))
        }
        return (1920, 1200)
    }

    var body: some View {
        GeometryReader { geo in
            let box = outputBox(in: geo.size)
            let warp = model.doc.nodes[id]?.warp ?? .identity()
            let hue = model.row(id)?.hue ?? 0
            Canvas { ctx, _ in
                ctx.fill(Path(box), with: .color(Color(white: 0.1)))
                ctx.stroke(Path(box), with: .color(.gray), lineWidth: 1)
                guard warp.isValid else { return }
                let grid = MeshBuilder.ExtendedGrid(warp)
                let steps = 12
                func pt(_ p: SIMD2<Double>) -> CGPoint { CGPoint(x: box.minX + p.x * box.width, y: box.minY + p.y * box.height) }
                for r in 0..<warp.rows {
                    var path = Path()
                    for i in 0...((warp.cols - 1) * steps) {
                        let p = pt(grid.position(gx: Double(i) / Double(steps), gy: Double(r)))
                        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                    ctx.stroke(path, with: .color(Color.node(hue).opacity(0.9)), lineWidth: 1.2)
                }
                for c in 0..<warp.cols {
                    var path = Path()
                    for i in 0...((warp.rows - 1) * steps) {
                        let p = pt(grid.position(gx: Double(c), gy: Double(i) / Double(steps)))
                        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                    ctx.stroke(path, with: .color(Color.node(hue).opacity(0.9)), lineWidth: 1.2)
                }
                for (i, p) in warp.points.enumerated() {
                    let c = pt(SIMD2(p[0], p[1]))
                    let sel = i == model.selectedPoint
                    let r = sel ? 7.0 : 4.5
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                             with: .color(sel ? .red : .white))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    focused = true
                    if dragging == nil {
                        dragging = nearestPoint(to: value.startLocation, box: box, warp: warp)
                        model.selectedPoint = dragging ?? -1
                    }
                    guard let i = dragging else { return }
                    let x = (value.location.x - box.minX) / box.width
                    let y = (value.location.y - box.minY) / box.height
                    model.update(id) { cfg in
                        cfg.warp.points[i] = [min(max(x, -0.25), 1.25), min(max(y, -0.25), 1.25)]
                    }
                }
                .onEnded { _ in dragging = nil })
        }
        .aspectRatio(outputAspect, contentMode: .fit)
        .frame(maxWidth: 900)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, "[", "]"]) { press in
            handleKey(press)
        }
    }

    private func outputBox(in size: CGSize) -> CGRect {
        let w = size.width / (1 + 2 * margin), h = size.height / (1 + 2 * margin)
        return CGRect(x: w * margin, y: h * margin, width: w, height: h)
    }

    private func nearestPoint(to p: CGPoint, box: CGRect, warp: Warp) -> Int? {
        var best: Int?
        var bestD = 16.0
        for (i, q) in warp.points.enumerated() {
            let d = hypot(box.minX + q[0] * box.width - p.x, box.minY + q[1] * box.height - p.y)
            if d < bestD {
                bestD = d
                best = i
            }
        }
        return best
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard let warp = model.doc.nodes[id]?.warp else { return .ignored }
        let n = warp.points.count
        if press.key == "]" {
            model.selectedPoint = (model.selectedPoint + 1) % n
            return .handled
        }
        if press.key == "[" {
            model.selectedPoint = (model.selectedPoint - 1 + n) % n
            return .handled
        }
        let i = model.selectedPoint
        guard i >= 0, i < n else { return .ignored }
        let (pw, ph) = outputPixels
        let k = press.modifiers.contains(.shift) ? 10.0 : 1.0
        var dx = 0.0, dy = 0.0
        switch press.key {
        case .leftArrow: dx = -k / pw
        case .rightArrow: dx = k / pw
        case .upArrow: dy = -k / ph
        case .downArrow: dy = k / ph
        default: return .ignored
        }
        model.update(id) { cfg in
            let p = cfg.warp.points[i]
            cfg.warp.points[i] = [min(max(p[0] + dx, -0.25), 1.25), min(max(p[1] + dy, -0.25), 1.25)]
        }
        return .handled
    }
}
