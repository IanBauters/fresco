// Fresco — warp mesh, blend weights and crop planning. Pure maths, used by the apps and the tests.
import Foundation

enum MeshBuilder {
    /// Vertex layout: clipX, clipY, canvasX, canvasY, outputU, outputV (6 floats).
    static let floatsPerVertex = 6

    struct Mesh {
        var vertices: [Float]
        var indices: [UInt32]
    }

    /// Catmull-Rom through p0…p3 at t in 0…1 (curve between p1 and p2).
    @inline(__always)
    static func catmullRom(_ p0: SIMD2<Double>, _ p1: SIMD2<Double>, _ p2: SIMD2<Double>, _ p3: SIMD2<Double>, _ t: Double) -> SIMD2<Double> {
        let t2: Double = t * t
        let t3: Double = t2 * t
        let a: SIMD2<Double> = p1 * 2.0
        let b: SIMD2<Double> = (p2 - p0) * t
        var c: SIMD2<Double> = p0 * 2.0
        c -= p1 * 5.0
        c += p2 * 4.0
        c -= p3
        c *= t2
        var d: SIMD2<Double> = p1 * 3.0
        d -= p0
        d -= p2 * 3.0
        d += p3
        d *= t3
        var sum: SIMD2<Double> = a + b
        sum += c
        sum += d
        return sum * 0.5
    }

    /// Control grid with one ghost row/column on each side, extrapolated linearly.
    /// Linear ghosts make a 2 × 2 grid exactly bilinear (no easing at the edges).
    struct ExtendedGrid {
        let cols: Int
        let rows: Int
        private var g: [SIMD2<Double>]

        init(_ warp: Warp) {
            cols = warp.cols
            rows = warp.rows
            g = [SIMD2<Double>](repeating: .zero, count: (cols + 2) * (rows + 2))
            for r in 0..<rows {
                for c in 0..<cols {
                    g[index(c, r)] = warp.point(c, r)
                }
                g[index(-1, r)] = g[index(0, r)] * 2.0 - g[index(1, r)]
                g[index(cols, r)] = g[index(cols - 1, r)] * 2.0 - g[index(cols - 2, r)]
            }
            for c in -1...cols {
                g[index(c, -1)] = g[index(c, 0)] * 2.0 - g[index(c, 1)]
                g[index(c, rows)] = g[index(c, rows - 1)] * 2.0 - g[index(c, rows - 2)]
            }
        }

        @inline(__always) private func index(_ c: Int, _ r: Int) -> Int { (r + 1) * (cols + 2) + (c + 1) }

        @inline(__always) func at(_ c: Int, _ r: Int) -> SIMD2<Double> { g[index(c, r)] }

        /// Position on the smooth surface at grid coordinates gx in 0…cols-1, gy in 0…rows-1.
        func position(gx: Double, gy: Double) -> SIMD2<Double> {
            let cx = min(max(Int(gx), 0), cols - 2)
            let cy = min(max(Int(gy), 0), rows - 2)
            let tx = gx - Double(cx)
            let ty = gy - Double(cy)
            let c0 = catmullRom(at(cx - 1, cy - 1), at(cx, cy - 1), at(cx + 1, cy - 1), at(cx + 2, cy - 1), tx)
            let c1 = catmullRom(at(cx - 1, cy), at(cx, cy), at(cx + 1, cy), at(cx + 2, cy), tx)
            let c2 = catmullRom(at(cx - 1, cy + 1), at(cx, cy + 1), at(cx + 1, cy + 1), at(cx + 2, cy + 1), tx)
            let c3 = catmullRom(at(cx - 1, cy + 2), at(cx, cy + 2), at(cx + 1, cy + 2), at(cx + 2, cy + 2), tx)
            return catmullRom(c0, c1, c2, c3, ty)
        }
    }

    /// Subdivisions per control cell, so the vertex count stays near 64k for any grid size.
    static func subdivisions(cols: Int, rows: Int) -> Int {
        let cells = max(cols - 1, rows - 1)
        return max(4, min(32, 256 / max(cells, 1)))
    }

    static func build(warp: Warp, region: CanvasRect) -> Mesh? {
        guard warp.isValid, region.isValid else { return nil }
        let grid = ExtendedGrid(warp)
        let C = warp.cols, R = warp.rows
        let S = subdivisions(cols: C, rows: R)
        let nx = (C - 1) * S + 1, ny = (R - 1) * S + 1

        var vertices = [Float]()
        vertices.reserveCapacity(nx * ny * floatsPerVertex)
        for j in 0..<ny {
            let gy = Double(j) / Double(S)
            for i in 0..<nx {
                let gx = Double(i) / Double(S)
                let pos = grid.position(gx: gx, gy: gy)
                vertices.append(Float(pos.x * 2 - 1))
                vertices.append(Float(1 - pos.y * 2))
                vertices.append(Float(region.x0 + gx / Double(C - 1) * region.width))
                vertices.append(Float(region.y0 + gy / Double(R - 1) * region.height))
                vertices.append(Float(pos.x))
                vertices.append(Float(pos.y))
            }
        }

        var indices = [UInt32]()
        indices.reserveCapacity((nx - 1) * (ny - 1) * 6)
        for j in 0..<(ny - 1) {
            for i in 0..<(nx - 1) {
                let a = UInt32(j * nx + i), b = a + 1
                let c = UInt32((j + 1) * nx + i), d = c + 1
                indices.append(contentsOf: [a, b, c, b, d, c])
            }
        }
        return Mesh(vertices: vertices, indices: indices)
    }
}

/// CPU version of the edge blend in Shaders.metal. Keep both in step.
enum BlendMath {
    static func weight(x: Double, y: Double, canvasWidth W: Double, canvasHeight H: Double,
                       regions: [CanvasRect], selfIndex me: Int, gamma: Double, curve: Double) -> Double {
        guard !regions.isEmpty, regions.indices.contains(me) else { return 1 }
        var wm = 0.0, sum = 0.0
        for (i, r) in regions.enumerated() {
            if x < r.x0 || x > r.x1 || y < r.y0 || y > r.y1 { continue }
            let big = 1e9
            let dl = r.x0 <= 0.5 ? big : x - r.x0
            let dr = r.x1 >= W - 0.5 ? big : r.x1 - x
            let dt = r.y0 <= 0.5 ? big : y - r.y0
            let db = r.y1 >= H - 0.5 ? big : r.y1 - y
            let d = max(min(min(dl, dr), min(dt, db)), 0)
            if i == me { wm = d }
            sum += d
        }
        guard sum > 0 else { return 0 }
        var w = min(max(wm / sum, 0), 1)
        let s = w * w * (3 - 2 * w)
        w = w + (s - w) * curve
        return pow(w, 1 / max(gamma, 0.1))
    }
}

enum CropPlanner {
    /// Longest side of a rendered node file. Hardware decoders on the 2019 iMacs handle 4K comfortably.
    static let maxSide = 3840
    /// Extra canvas around a region, so small region changes after Prepare need no new render.
    static let marginFraction = 0.06

    /// Canvas area to render for a region: the region plus a margin, clamped to the canvas, on whole pixels.
    static func fileRect(for region: CanvasRect, canvasWidth W: Double, canvasHeight H: Double) -> CanvasRect {
        let mx = region.width * marginFraction, my = region.height * marginFraction
        let r = CanvasRect(x0: floor(region.x0 - mx), y0: floor(region.y0 - my),
                           x1: ceil(region.x1 + mx), y1: ceil(region.y1 + my)).clamped(width: W, height: H)
        return r
    }

    /// Output size of a node file: canvas pixels 1:1, scaled down to `maxSide`, even dimensions.
    static func outputSize(for fileRect: CanvasRect, canvasToSource scale: Double = 1) -> (width: Int, height: Int) {
        var w = fileRect.width * scale
        var h = fileRect.height * scale
        let longest = max(w, h)
        if longest > Double(maxSide) {
            let k = Double(maxSide) / longest
            w *= k
            h *= k
        }
        func even(_ v: Double) -> Int { max(16, Int(v.rounded()) & ~1) }
        return (even(w), even(h))
    }

    /// Average bitrate for HEVC: about 0.12 bits per pixel per frame, between 6 and 60 Mbit/s.
    static func bitrate(width: Int, height: Int, fps: Double) -> Int {
        let bps = Double(width * height) * max(fps, 1) * 0.12
        return Int(min(max(bps, 6_000_000), 60_000_000))
    }
}
