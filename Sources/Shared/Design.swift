// Fresco — 3D design: the ceiling, virtual projectors, coverage, brightness and the starting warp.
// Pure maths (no UI), used by the Design tab and checked by the self-tests.
//
// World coordinates, in metres: x along the length of the church (0 … length), y across (0 … width),
// z up from the floor. The canvas maps onto the projection area of the ceiling: canvas x follows the
// length, canvas y follows the curve of the vault across (unrolled), so the content is not stretched.
import Foundation

typealias Vec3 = SIMD3<Double>

@inline(__always) func dot3(_ a: Vec3, _ b: Vec3) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
@inline(__always) func cross3(_ a: Vec3, _ b: Vec3) -> Vec3 {
    Vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
@inline(__always) func length3(_ a: Vec3) -> Double { dot3(a, a).squareRoot() }
@inline(__always) func normalize3(_ a: Vec3) -> Vec3 { let l = length3(a); return l > 0 ? a / l : a }

// MARK: - Model

enum VaultKind: String, Codable, CaseIterable, Identifiable {
    case flat, roundBarrel, pointedBarrel, roundCross, pointedCross
    var id: String { rawValue }

    var title: String {
        switch self {
        case .flat: return "Flat ceiling"
        case .roundBarrel: return "Barrel vault, round"
        case .pointedBarrel: return "Barrel vault, pointed"
        case .roundCross: return "Cross vault, round"
        case .pointedCross: return "Cross vault, pointed (Gothic)"
        }
    }
}

struct CeilingModel: Codable, Equatable {
    var kind = VaultKind.pointedCross
    var length = 29.0            // m, along x
    var width = 17.0             // m, across y
    var wallHeight = 12.0        // m, floor to the springing line (flat: floor to ceiling)
    var rise = 6.0               // m, springing line to the top of the vault
    var bays = 5                 // cross vaults: number of bays along the length

    // Projection area: the part of the ceiling that the canvas covers.
    var areaX0 = 0.0             // m along the length
    var areaX1 = 29.0
    var areaS0 = 0.0             // fraction of the curve across (0 = left wall, 1 = right wall)
    var areaS1 = 1.0

    // Side aisles behind arcades, the same on both sides. aisleDepth 0 = solid side walls, no aisles.
    var aisleDepth = 0.0         // m, from the arcade line outwards
    var archWidth = 4.0          // m, clear width of one arch opening
    var pierWidth = 1.2          // m, between two openings
    var archHeight = 8.0         // m, floor to the top of an arch opening (round top)
    var arcadeStart = 0.0        // m along x where the first opening starts

    // Keep-free zone: audience and orchestra. Projectors must not stand in it, light must not pass through it.
    var zoneOn = true
    var zoneX0 = 0.0, zoneX1 = 29.0, zoneY0 = 0.0, zoneY1 = 17.0
    var zoneHeight = 2.5         // m, people and instruments stay below this height

    // Push/pull changes: a height grid over the floor plan, metres (+ = higher).
    var sculptCols = 0
    var sculptRows = 0
    var sculpt: [Float] = []

    // Imported scan: absolute heights over the floor plan. Empty = use the vault shape.
    var scanCols = 0
    var scanRows = 0
    var scan: [Float] = []

    init() {}

    var isValid: Bool {
        [length, width, wallHeight, rise, areaX0, areaX1, areaS0, areaS1].allSatisfy { $0.isFinite }
            && length >= 1 && width >= 1 && wallHeight >= 0.5 && rise >= 0 && bays >= 1
            && areaX1 > areaX0 && areaS1 > areaS0
            && [aisleDepth, archWidth, pierWidth, archHeight, arcadeStart, zoneX0, zoneX1, zoneY0, zoneY1, zoneHeight].allSatisfy { $0.isFinite }
            && aisleDepth >= 0 && archWidth >= 0.3 && pierWidth >= 0 && archHeight >= archWidth / 2 && zoneHeight >= 0
            && sculpt.count == sculptCols * sculptRows && scan.count == scanCols * scanRows
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CeilingModel.defaults
        kind = (try? c.decode(VaultKind.self, forKey: .kind)) ?? d.kind
        length = (try? c.decode(Double.self, forKey: .length)) ?? d.length
        width = (try? c.decode(Double.self, forKey: .width)) ?? d.width
        wallHeight = (try? c.decode(Double.self, forKey: .wallHeight)) ?? d.wallHeight
        rise = (try? c.decode(Double.self, forKey: .rise)) ?? d.rise
        bays = (try? c.decode(Int.self, forKey: .bays)) ?? d.bays
        areaX0 = (try? c.decode(Double.self, forKey: .areaX0)) ?? 0
        areaX1 = (try? c.decode(Double.self, forKey: .areaX1)) ?? length
        areaS0 = (try? c.decode(Double.self, forKey: .areaS0)) ?? 0
        areaS1 = (try? c.decode(Double.self, forKey: .areaS1)) ?? 1
        aisleDepth = (try? c.decode(Double.self, forKey: .aisleDepth)) ?? 0
        archWidth = (try? c.decode(Double.self, forKey: .archWidth)) ?? d.archWidth
        pierWidth = (try? c.decode(Double.self, forKey: .pierWidth)) ?? d.pierWidth
        archHeight = (try? c.decode(Double.self, forKey: .archHeight)) ?? d.archHeight
        arcadeStart = (try? c.decode(Double.self, forKey: .arcadeStart)) ?? 0
        zoneOn = (try? c.decode(Bool.self, forKey: .zoneOn)) ?? true
        zoneX0 = (try? c.decode(Double.self, forKey: .zoneX0)) ?? 0
        zoneX1 = (try? c.decode(Double.self, forKey: .zoneX1)) ?? length
        zoneY0 = (try? c.decode(Double.self, forKey: .zoneY0)) ?? 0
        zoneY1 = (try? c.decode(Double.self, forKey: .zoneY1)) ?? width
        zoneHeight = (try? c.decode(Double.self, forKey: .zoneHeight)) ?? d.zoneHeight
        sculptCols = (try? c.decode(Int.self, forKey: .sculptCols)) ?? 0
        sculptRows = (try? c.decode(Int.self, forKey: .sculptRows)) ?? 0
        sculpt = (try? c.decode([Float].self, forKey: .sculpt)) ?? []
        scanCols = (try? c.decode(Int.self, forKey: .scanCols)) ?? 0
        scanRows = (try? c.decode(Int.self, forKey: .scanRows)) ?? 0
        scan = (try? c.decode([Float].self, forKey: .scan)) ?? []
        if !(aisleDepth >= 0 && archWidth >= 0.3 && pierWidth >= 0 && archHeight >= archWidth / 2 && zoneHeight >= 0) {
            aisleDepth = 0; archWidth = d.archWidth; pierWidth = d.pierWidth; archHeight = d.archHeight; zoneHeight = d.zoneHeight
        }
        if !isValid {
            sculpt = []; sculptCols = 0; sculptRows = 0
            scan = []; scanCols = 0; scanRows = 0
        }
    }

    private static let defaults = CeilingModel()
}

struct ProjectorModel: Codable, Equatable, Hashable {
    var name: String
    var throwMin: Double         // throw ratio (distance / image width), widest zoom
    var throwMax: Double         // longest zoom
    var pixelsWide: Int
    var pixelsHigh: Int
    var lumens: Double
    var offset: Double           // image centre above the lens axis, in image heights (Epson 10:0 = 0.5)
    var maxDistance: Double      // m, furthest sharp projection in the specification

    static let epsonEBL260F = ProjectorModel(name: "Epson EB-L260F", throwMin: 1.32, throwMax: 2.12,
                                             pixelsWide: 1920, pixelsHigh: 1080, lumens: 4600, offset: 0.5, maxDistance: 14.58)
    static let presets: [ProjectorModel] = [epsonEBL260F]

    var aspect: Double { Double(pixelsHigh) / Double(pixelsWide) }
}

struct VirtualProjector: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name = "Projector"
    var nodeID: String?
    var x = 10.0, y = 8.0, z = 1.0       // lens position, m
    var yaw = 0.0, pitch = 90.0, roll = 90.0   // degrees
    var throwRatio = 1.32
    var model = ProjectorModel.epsonEBL260F
}

enum PlacementMode: String, Codable, CaseIterable, Identifiable {
    case underTiles, crossed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .underTiles: return "Under the tiles, pointing up"
        case .crossed: return "Crossed, from the sides"
        }
    }
}

struct DesignDocument: Codable, Equatable {
    var ceiling = CeilingModel()
    var projectors: [VirtualProjector] = []
    var floorHeight = 1.0        // m, lens height used by automatic placement
    var placement = PlacementMode.underTiles
    var sideSetback = 1.0        // m, crossed placement: lens behind the arcade line (+ = into the aisle, − = into the nave)

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ceiling = (try? c.decode(CeilingModel.self, forKey: .ceiling)) ?? CeilingModel()
        projectors = (try? c.decode([VirtualProjector].self, forKey: .projectors)) ?? []
        floorHeight = (try? c.decode(Double.self, forKey: .floorHeight)) ?? 1
        placement = (try? c.decode(PlacementMode.self, forKey: .placement)) ?? .underTiles
        sideSetback = (try? c.decode(Double.self, forKey: .sideSetback)) ?? 1
    }
}

// MARK: - Ceiling surface

final class CeilingSurface {
    let model: CeilingModel
    let length: Double
    let width: Double

    // Arc-length tables: for each station along x, cumulative length of the curve across.
    private let stations = 97
    private let samplesAcross = 257
    private var cumulative: [Double] = []   // stations × samplesAcross
    private var totals: [Double] = []

    init(_ model: CeilingModel) {
        self.model = model
        length = model.length
        width = model.width
        buildArcTables()
    }

    // MARK: Height

    /// Height of an arch in metres: `s` in -1…1 across the span, `half` the half span.
    static func arch(_ s: Double, rise: Double, half: Double, pointed: Bool) -> Double {
        let a = min(abs(s), 1)
        guard rise > 0, half > 0 else { return 0 }
        if !pointed { return rise * max(0, 1 - a * a).squareRoot() }
        let H = rise / half
        if H <= 1 {
            // Segmental circle through both springing points and the top.
            let c = (H * H - 1) / (2 * H), r = H - c
            return half * max(0, c + max(0, r * r - a * a).squareRoot())
        }
        // Pointed arch: two arcs meeting at the top.
        let r = (1 + H * H) / 2, xc = -1 + r
        let dx = -a - xc
        return half * max(0, r * r - dx * dx).squareRoot()
    }

    private func baseHeight(_ x: Double, _ y: Double) -> Double {
        let m = model
        if !m.scan.isEmpty { return Double(sampleGrid(m.scan, m.scanCols, m.scanRows, x, y)) }
        let half = width / 2
        let s = y / half - 1
        switch m.kind {
        case .flat:
            return m.wallHeight
        case .roundBarrel, .pointedBarrel:
            return m.wallHeight + CeilingSurface.arch(s, rise: m.rise, half: half, pointed: m.kind == .pointedBarrel)
        case .roundCross, .pointedCross:
            let pointed = m.kind == .pointedCross
            let bay = length / Double(max(m.bays, 1))
            let u = x - floor(x / bay) * bay
            let t = 2 * u / bay - 1
            let main = CeilingSurface.arch(s, rise: m.rise, half: half, pointed: pointed)
            let transverse = CeilingSurface.arch(t, rise: m.rise, half: bay / 2, pointed: pointed)
            return m.wallHeight + max(main, transverse)
        }
    }

    /// Bilinear sample of a grid laid over the floor plan.
    private func sampleGrid(_ g: [Float], _ cols: Int, _ rows: Int, _ x: Double, _ y: Double) -> Float {
        guard cols >= 2, rows >= 2 else { return 0 }
        let gx = min(max(x / length, 0), 1) * Double(cols - 1)
        let gy = min(max(y / width, 0), 1) * Double(rows - 1)
        let cx = min(Int(gx), cols - 2), cy = min(Int(gy), rows - 2)
        let tx = Float(gx - Double(cx)), ty = Float(gy - Double(cy))
        let a = g[cy * cols + cx], b = g[cy * cols + cx + 1]
        let c = g[(cy + 1) * cols + cx], d = g[(cy + 1) * cols + cx + 1]
        return (a + (b - a) * tx) * (1 - ty) + (c + (d - c) * tx) * ty
    }

    func height(_ x: Double, _ y: Double) -> Double {
        let xc = min(max(x, 0), length), yc = min(max(y, 0), width)
        var h = baseHeight(xc, yc)
        if !model.sculpt.isEmpty { h += Double(sampleGrid(model.sculpt, model.sculptCols, model.sculptRows, xc, yc)) }
        return h
    }

    func point(_ x: Double, _ y: Double) -> Vec3 { Vec3(x, y, height(x, y)) }

    /// Surface normal pointing down, into the room.
    func normal(_ x: Double, _ y: Double) -> Vec3 {
        let e = 0.02
        let dx = (height(x + e, y) - height(x - e, y)) / (2 * e)
        let dy = (height(x, y + e) - height(x, y - e)) / (2 * e)
        return normalize3(Vec3(dx, dy, -1))
    }

    // MARK: Unrolling (canvas ↔ ceiling)

    private func buildArcTables() {
        cumulative = [Double](repeating: 0, count: stations * samplesAcross)
        totals = [Double](repeating: 0, count: stations)
        for i in 0..<stations {
            let x = length * Double(i) / Double(stations - 1)
            var acc = 0.0
            var prev = Vec3(x, 0, height(x, 0))
            cumulative[i * samplesAcross] = 0
            for j in 1..<samplesAcross {
                let y = width * Double(j) / Double(samplesAcross - 1)
                let p = Vec3(x, y, height(x, y))
                acc += length3(p - prev)
                cumulative[i * samplesAcross + j] = acc
                prev = p
            }
            totals[i] = acc
        }
    }

    /// Station index and weight for x.
    private func station(_ x: Double) -> (Int, Double) {
        let f = min(max(x / length, 0), 1) * Double(stations - 1)
        let i = min(Int(f), stations - 2)
        return (i, f - Double(i))
    }

    /// Fraction (0…1) of the curve across, from the left wall to y.
    func arcFraction(_ x: Double, _ y: Double) -> Double {
        let (i, w) = station(x)
        func at(_ k: Int) -> Double {
            let fy = min(max(y / width, 0), 1) * Double(samplesAcross - 1)
            let j = min(Int(fy), samplesAcross - 2)
            let t = fy - Double(j)
            let a = cumulative[k * samplesAcross + j], b = cumulative[k * samplesAcross + j + 1]
            return (a + (b - a) * t) / max(totals[k], 1e-9)
        }
        return at(i) * (1 - w) + at(i + 1) * w
    }

    /// y for a fraction of the curve across, at x.
    func yForArcFraction(_ x: Double, _ f: Double) -> Double {
        let (i, w) = station(x)
        func at(_ k: Int) -> Double {
            let target = min(max(f, 0), 1) * totals[k]
            var lo = 0, hi = samplesAcross - 1
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if cumulative[k * samplesAcross + mid] < target { lo = mid } else { hi = mid }
            }
            let a = cumulative[k * samplesAcross + lo], b = cumulative[k * samplesAcross + hi]
            let t = b > a ? (target - a) / (b - a) : 0
            return width * (Double(lo) + t) / Double(samplesAcross - 1)
        }
        return at(i) * (1 - w) + at(i + 1) * w
    }

    /// Length of the curve across at x, in metres.
    func arcLength(at x: Double) -> Double {
        let (i, w) = station(x)
        return totals[i] * (1 - w) + totals[i + 1] * w
    }

    /// Size of the projection area in metres: along the length, and along the curve (average).
    var areaSize: (along: Double, across: Double) {
        let m = model
        var sum = 0.0
        for k in 0...8 { sum += arcLength(at: m.areaX0 + (m.areaX1 - m.areaX0) * Double(k) / 8) }
        return (m.areaX1 - m.areaX0, sum / 9 * (m.areaS1 - m.areaS0))
    }

    /// Canvas position (0…1, 0…1) → point on the ceiling.
    func canvasToWorld(_ u: Double, _ v: Double) -> Vec3 {
        let m = model
        let x = m.areaX0 + u * (m.areaX1 - m.areaX0)
        let y = yForArcFraction(x, m.areaS0 + v * (m.areaS1 - m.areaS0))
        return point(x, y)
    }

    /// Point on the floor plan → canvas position (0…1 inside the projection area).
    func worldToCanvas(_ x: Double, _ y: Double) -> (Double, Double) {
        let m = model
        let u = (x - m.areaX0) / (m.areaX1 - m.areaX0)
        let v = (arcFraction(x, y) - m.areaS0) / (m.areaS1 - m.areaS0)
        return (u, v)
    }

    // MARK: Rays

    /// First point where a ray from below meets the ceiling. Nil if it leaves the room or starts above the ceiling.
    func hit(origin o: Vec3, direction dir: Vec3, maxDistance: Double = 80) -> Vec3? {
        let d = normalize3(dir)
        func gap(_ p: Vec3) -> Double { height(p.x, p.y) - p.z }
        var prevT = 0.0
        var prevGap = gap(o)
        guard prevGap > 0 else { return nil }
        var t = 0.0
        while t < maxDistance {
            t += min(max(prevGap * 0.25, 0.01), 0.5)
            let p = o + d * t
            let aisle = model.aisleDepth
            if p.x < 0 || p.x > length || p.y < -aisle - 0.01 || p.y > width + aisle + 0.01 { return nil }
            if p.y < 0 || p.y > width {
                // In a side aisle: the vault is not above this point. The arcade check is separate (blocked).
                prevT = t
                continue
            }
            let g = gap(p)
            if g <= 0 {
                var lo = prevT, hi = t
                for _ in 0..<30 {
                    let mid = (lo + hi) / 2
                    if gap(o + d * mid) > 0 { lo = mid } else { hi = mid }
                }
                return o + d * ((lo + hi) / 2)
            }
            prevT = t
            prevGap = g
        }
        return nil
    }

    // MARK: Room: arcades and the keep-free zone

    var hasAisles: Bool { model.aisleDepth > 0.05 }

    /// True if world point (x along, z up) on an arcade line is inside an arch opening.
    func inOpening(_ x: Double, _ z: Double) -> Bool {
        let m = model
        guard hasAisles, x >= 0, x <= length, z >= 0 else { return false }
        let pitch = m.archWidth + m.pierWidth
        var local = (x - m.arcadeStart).truncatingRemainder(dividingBy: pitch)
        if local < 0 { local += pitch }
        guard local <= m.archWidth else { return false }
        let r = m.archWidth / 2
        let spring = m.archHeight - r
        if z <= spring { return true }
        let dx = local - r, dz = z - spring
        return dx * dx + dz * dz <= r * r
    }

    /// Centres (x) of all arch openings that lie completely in the room.
    var openingCentres: [Double] {
        let m = model
        guard hasAisles else { return [] }
        let pitch = m.archWidth + m.pierWidth
        var k = Int(floor(-m.arcadeStart / pitch)) - 1
        var out: [Double] = []
        while true {
            let x0 = m.arcadeStart + Double(k) * pitch
            if x0 > length { break }
            if x0 >= -1e-6 && x0 + m.archWidth <= length + 1e-6 { out.append(x0 + m.archWidth / 2) }
            k += 1
        }
        return out
    }

    /// True if the light from the lens at L to the ceiling point P hits a pier, the wall above the arches,
    /// or a solid side wall.
    func blocked(from L: Vec3, to P: Vec3) -> Bool {
        for plane in [0.0, width] {
            let outside = plane == 0 ? L.y < 0 : L.y > width
            guard outside else { continue }
            let dy = P.y - L.y
            guard abs(dy) > 1e-9 else { return true }
            let t = (plane - L.y) / dy
            guard t > 0, t < 1 else { continue }
            let X = L + (P - L) * t
            if !inOpening(X.x, X.z) { return true }
        }
        return false
    }

    /// True if the point stands on the floor plan of the keep-free zone.
    func inZone(_ x: Double, _ y: Double) -> Bool {
        let m = model
        return m.zoneOn && x >= m.zoneX0 && x <= m.zoneX1 && y >= m.zoneY0 && y <= m.zoneY1
    }

    /// True if the segment from A to B passes through the keep-free zone below its height.
    func crossesZone(_ A: Vec3, _ B: Vec3) -> Bool {
        let m = model
        guard m.zoneOn, m.zoneHeight > 0 else { return false }
        let lo = Vec3(m.zoneX0, m.zoneY0, 0), hi = Vec3(m.zoneX1, m.zoneY1, m.zoneHeight)
        let d = B - A
        var t0 = 0.0, t1 = 1.0
        for k in 0..<3 {
            if abs(d[k]) < 1e-12 {
                if A[k] < lo[k] || A[k] > hi[k] { return false }
            } else {
                var ta = (lo[k] - A[k]) / d[k], tb = (hi[k] - A[k]) / d[k]
                if ta > tb { swap(&ta, &tb) }
                t0 = max(t0, ta); t1 = min(t1, tb)
                if t0 > t1 { return false }
            }
        }
        return t1 - t0 > 1e-6
    }

    /// True if the lens position is inside the room: the nave, or a side aisle below the arches.
    func lensInRoom(_ L: Vec3) -> Bool {
        guard L.x >= 0, L.x <= length, L.z >= 0 else { return false }
        if L.y >= 0 && L.y <= width { return L.z < height(L.x, L.y) }
        guard hasAisles, L.y >= -model.aisleDepth, L.y <= width + model.aisleDepth else { return false }
        return L.z < model.archHeight
    }
}

// MARK: - Projector optics

struct ProjectorFrame {
    let position: Vec3
    let forward: Vec3
    let up: Vec3                 // direction of the top of the image
    let right: Vec3
    let w1: Double               // image width at 1 m
    let h1: Double               // image height at 1 m
    let yc: Double               // image centre above the lens axis, at 1 m
    let lumens: Double

    init(_ p: VirtualProjector) {
        let deg = Double.pi / 180
        let cy = cos(p.yaw * deg), sy = sin(p.yaw * deg)
        let cp = cos(p.pitch * deg), sp = sin(p.pitch * deg)
        let f = normalize3(Vec3(cp * cy, cp * sy, sp))
        let u0 = normalize3(Vec3(-sp * cy, -sp * sy, cp))
        let r0 = cross3(f, u0)
        let cr = cos(p.roll * deg), sr = sin(p.roll * deg)
        let u = normalize3(u0 * cr + r0 * sr)
        position = Vec3(p.x, p.y, p.z)
        forward = f
        up = u
        right = cross3(f, u)
        w1 = 1 / max(p.throwRatio, 0.1)
        h1 = w1 * p.model.aspect
        yc = p.model.offset * h1
        lumens = p.model.lumens
    }

    /// Output position (0…1, y down) where the projector draws world point P. Nil if P is behind the lens.
    func project(_ P: Vec3) -> SIMD2<Double>? {
        let v = P - position
        let z = dot3(v, forward)
        guard z > 0.01 else { return nil }
        let xi = dot3(v, right) / z
        let yi = dot3(v, up) / z
        return SIMD2(xi / w1 + 0.5, 0.5 - (yi - yc) / h1)
    }

    /// Direction of the light for output position (0…1, y down).
    func ray(_ ox: Double, _ oy: Double) -> Vec3 {
        let xi = (ox - 0.5) * w1
        let yi = yc + (0.5 - oy) * h1
        return normalize3(forward + right * xi + up * yi)
    }

    /// Illuminance (lux) that this projector gives at point P with inward normal n, or 0.
    func lux(at P: Vec3, normal n: Vec3) -> Double {
        guard let o = project(P), o.x >= 0, o.x <= 1, o.y >= 0, o.y <= 1 else { return 0 }
        let toLens = position - P
        let d = length3(toLens)
        guard d > 0.01 else { return 0 }
        let l = toLens / d
        let cosI = dot3(n, l)
        let cosA = dot3(forward, -l)
        guard cosI > 0, cosA > 0 else { return 0 }
        return lumens * cosI / (w1 * h1 * cosA * cosA * cosA * d * d)
    }
}

enum Aim {
    /// Turns the projector so the centre of its image (lens offset included) goes to T,
    /// with the width of the image along `widthAxis` as far as possible.
    static func aim(_ p: inout VirtualProjector, at T: Vec3, widthAxis: Vec3) {
        let L = Vec3(p.x, p.y, p.z)
        let c = normalize3(T - L)
        guard length3(T - L) > 0.01 else { return }
        var r = widthAxis - c * dot3(widthAxis, c)
        if length3(r) < 1e-6 {
            let alt = abs(c.x) < 0.9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0)
            r = alt - c * dot3(alt, c)
        }
        r = normalize3(r)
        let uc = cross3(r, c)
        let yc = p.model.offset * p.model.aspect / max(p.throwRatio, 0.1)
        let th = atan(yc)
        let f = normalize3(c * cos(th) - uc * sin(th))
        let u = normalize3(uc * cos(th) + c * sin(th))
        let o = angles(forward: f, up: u)
        p.yaw = o.yaw; p.pitch = o.pitch; p.roll = o.roll
    }

    /// Yaw, pitch and roll (degrees) for a forward and an up direction (see ProjectorFrame).
    static func angles(forward f: Vec3, up u: Vec3) -> (yaw: Double, pitch: Double, roll: Double) {
        let deg = 180 / Double.pi
        let pitch = asin(min(max(f.z, -1), 1))
        let cp = cos(pitch)
        let yaw = cp > 1e-6 ? atan2(f.y, f.x) : 0
        let cy = cos(yaw), sy = sin(yaw), sp = sin(pitch)
        let u0 = normalize3(Vec3(-sp * cy, -sp * sy, cp))
        let f0 = Vec3(cp * cy, cp * sy, sp)
        let r0 = cross3(f0, u0)
        let roll = atan2(dot3(u, r0), dot3(u, u0))
        return (yaw * deg, pitch * deg, roll * deg)
    }

    /// Throw ratio that makes the image just cover the given points, with the projector aimed at T.
    /// Returns the needed throw (not clamped) after aiming p with the clamped value.
    static func fit(_ p: inout VirtualProjector, at T: Vec3, widthAxis: Vec3, points: [Vec3]) -> Double {
        var t = p.model.throwMax
        var needed = t
        for _ in 0..<6 {
            p.throwRatio = min(max(t, p.model.throwMin), p.model.throwMax)
            aim(&p, at: T, widthAxis: widthAxis)
            let f = ProjectorFrame(p)
            var k = 0.0
            for P in points {
                guard let o = f.project(P) else { k = .infinity; break }
                k = max(k, abs(o.x - 0.5) / 0.5, abs(o.y - 0.5) / 0.5)
            }
            guard k.isFinite, k > 1e-6 else { return 0 }
            needed = p.throwRatio / k
            if abs(needed - t) < 1e-4 { break }
            t = needed
        }
        p.throwRatio = min(max(needed, p.model.throwMin), p.model.throwMax)
        aim(&p, at: T, widthAxis: widthAxis)
        return needed
    }
}

// MARK: - Analysis

struct DesignAnalysis {
    let cols: Int
    let rows: Int
    var lux: [Float]             // total illuminance per grid point
    var count: [UInt8]           // number of projectors that light the point
    var brightest: [Int16]       // index of the projector that gives most light, -1 = none
    var inArea: [Bool]           // inside the projection area
    var coveredFraction = 0.0    // share of the projection area that gets light
    var minLux = 0.0             // darkest lit point in the area
    var meanLux = 0.0

    /// Grid over the floor plan: cols along x, rows along y.
    static func compute(surface: CeilingSurface, projectors: [VirtualProjector], cols: Int = 161, rows: Int = 97) -> DesignAnalysis {
        let frames = projectors.map { ProjectorFrame($0) }
        let n = cols * rows
        var a = DesignAnalysis(cols: cols, rows: rows, lux: [Float](repeating: 0, count: n), count: [UInt8](repeating: 0, count: n),
                               brightest: [Int16](repeating: -1, count: n), inArea: [Bool](repeating: false, count: n))
        var areaPoints = 0, lit = 0
        var minLux = Double.infinity, sum = 0.0
        for j in 0..<rows {
            let y = surface.width * Double(j) / Double(rows - 1)
            for i in 0..<cols {
                let x = surface.length * Double(i) / Double(cols - 1)
                let k = j * cols + i
                let P = surface.point(x, y)
                let nrm = surface.normal(x, y)
                var total = 0.0, best = 0.0, bestIndex = -1, c = 0
                for (pi, f) in frames.enumerated() {
                    var e = f.lux(at: P, normal: nrm)
                    if e > 0, surface.blocked(from: f.position, to: P) { e = 0 }
                    if e > 0 {
                        total += e
                        c += 1
                        if e > best { best = e; bestIndex = pi }
                    }
                }
                a.lux[k] = Float(total)
                a.count[k] = UInt8(min(c, 255))
                a.brightest[k] = Int16(bestIndex)
                let (u, v) = surface.worldToCanvas(x, y)
                let inside = u >= 0 && u <= 1 && v >= 0 && v <= 1
                a.inArea[k] = inside
                if inside {
                    areaPoints += 1
                    if c > 0 {
                        lit += 1
                        minLux = min(minLux, total)
                        sum += total
                    }
                }
            }
        }
        a.coveredFraction = areaPoints > 0 ? Double(lit) / Double(areaPoints) : 0
        a.minLux = minLux.isFinite ? minLux : 0
        a.meanLux = lit > 0 ? sum / Double(lit) : 0
        return a
    }
}

// MARK: - From design to nodes

struct NodePlan {
    var region: CanvasRect
    var warp: Warp
    var hitFraction: Double      // share of the image that lands on the ceiling
    var distance: Double         // m, lens to the centre of the image on the ceiling
    var warnings: [String]
}

enum DesignPlanner {
    /// Canvas region and starting warp for one projector.
    static func plan(_ p: VirtualProjector, surface: CeilingSurface, canvasWidth W: Double, canvasHeight H: Double,
                     warpCols: Int = 9, warpRows: Int = 9) -> NodePlan? {
        let frame = ProjectorFrame(p)
        // Sample the image: where does each part land on the canvas?
        let sx = 41, sy = 25
        var hits = 0, blockedCount = 0, zoneCount = 0
        var canvasPts = [SIMD2<Double>?](repeating: nil, count: sx * sy)
        var footprint: [(d: Double, cosI: Double)] = []
        for j in 0..<sy {
            for i in 0..<sx {
                let ox = Double(i) / Double(sx - 1), oy = Double(j) / Double(sy - 1)
                if let P = surface.hit(origin: frame.position, direction: frame.ray(ox, oy)) {
                    if surface.blocked(from: frame.position, to: P) { blockedCount += 1; continue }
                    if surface.crossesZone(frame.position, P) { zoneCount += 1 }
                    let (u, v) = surface.worldToCanvas(P.x, P.y)
                    canvasPts[j * sx + i] = SIMD2(u * W, v * H)
                    hits += 1
                    let isCorner = (i == 0 || i == sx - 1) && (j == 0 || j == sy - 1)
                    if isCorner {
                        let dir = normalize3(P - frame.position)
                        footprint.append((length3(P - frame.position), max(dot3(surface.normal(P.x, P.y), -dir), 0.05)))
                    }
                }
            }
        }
        guard hits > 4 else { return nil }

        // Largest rectangle on the canvas that the image covers completely.
        let gw = 160, gh = 100
        var occupied = [Bool](repeating: false, count: gw * gh)
        for j in 0..<(sy - 1) {
            for i in 0..<(sx - 1) {
                guard let a = canvasPts[j * sx + i], let b = canvasPts[j * sx + i + 1],
                      let c = canvasPts[(j + 1) * sx + i], let d = canvasPts[(j + 1) * sx + i + 1] else { continue }
                fillQuad([a, b, d, c], into: &occupied, gw: gw, gh: gh, W: W, H: H)
            }
        }
        guard let cells = largestRectangle(occupied, gw, gh) else { return nil }
        // Only the cell centres are known to be lit: trim the rectangle to the centres of its edge cells,
        // so the region never pokes out past the edge of the image.
        let region = CanvasRect(x0: ((Double(cells.x0) + 0.5) / Double(gw) * W).rounded(.up),
                                y0: ((Double(cells.y0) + 0.5) / Double(gh) * H).rounded(.up),
                                x1: ((Double(cells.x1) - 0.5) / Double(gw) * W).rounded(.down),
                                y1: ((Double(cells.y1) - 0.5) / Double(gh) * H).rounded(.down))
        guard region.isValid else { return nil }

        // Warp: where does the projector have to draw each control point of the region?
        var points: [[Double]] = []
        for r in 0..<warpRows {
            for c in 0..<warpCols {
                let u = (region.x0 + region.width * Double(c) / Double(warpCols - 1)) / W
                let v = (region.y0 + region.height * Double(r) / Double(warpRows - 1)) / H
                let P = surface.canvasToWorld(u, v)
                let o = frame.project(P) ?? SIMD2(0.5, 0.5)
                points.append([min(max(o.x, -0.25), 1.25), min(max(o.y, -0.25), 1.25)])
            }
        }
        let warp = Warp(cols: warpCols, rows: warpRows, points: points)

        var warnings: [String] = []
        let total = Double(sx * sy)
        let hitFraction = Double(hits) / total
        let missed = 1 - hitFraction - Double(blockedCount) / total
        if missed > 0.02 { warnings.append(String(format: "%.0f %% of the image misses the ceiling.", missed * 100)) }
        if blockedCount > 0 {
            warnings.append(String(format: "%.0f %% of the image hits a pier, the wall above the arches or a side wall.", Double(blockedCount) / total * 100))
        }
        if zoneCount > 0 {
            warnings.append(String(format: "%.0f %% of its light passes through the keep-free zone below %.1f m: heads or instruments can cast shadows.",
                                   Double(zoneCount) / total * 100, surface.model.zoneHeight))
        }
        if surface.inZone(p.x, p.y) { warnings.append("It stands in the keep-free zone.") }
        if !surface.lensInRoom(frame.position) { warnings.append("Its position is outside the room (or above the arches of the aisle).") }
        let centre = surface.hit(origin: frame.position, direction: frame.ray(0.5, 0.5))
        let distance = centre.map { length3($0 - frame.position) } ?? 0
        if distance > p.model.maxDistance {
            warnings.append(String(format: "%.1f m to the ceiling: beyond the %.1f m focus range of this projector.", distance, p.model.maxDistance))
        }
        if let C = centre {
            let dir = normalize3(C - frame.position)
            let angle = acos(min(max(dot3(surface.normal(C.x, C.y), -dir), -1), 1)) * 180 / .pi
            if angle > 60 { warnings.append(String(format: "The light hits the ceiling at %.0f° from straight on: the image is soft and uneven.", angle)) }
        }
        if footprint.count >= 2 {
            let sizes = footprint.map { $0.d / $0.cosI }
            let ratio = sizes.max()! / max(sizes.min()!, 1e-6)
            if ratio > 1.8 {
                warnings.append(String(format: "Pixels at the far edge are %.1f× larger than at the near edge: the far edge is softer and darker.", ratio))
            }
        }
        return NodePlan(region: region, warp: warp, hitFraction: hitFraction, distance: distance, warnings: warnings)
    }

    /// Marks grid cells whose centre lies inside a convex quad (canvas pixels).
    private static func fillQuad(_ q: [SIMD2<Double>], into grid: inout [Bool], gw: Int, gh: Int, W: Double, H: Double) {
        let minX = q.map(\.x).min()!, maxX = q.map(\.x).max()!
        let minY = q.map(\.y).min()!, maxY = q.map(\.y).max()!
        let i0 = max(0, Int(floor(minX / W * Double(gw)))), i1 = min(gw - 1, Int(ceil(maxX / W * Double(gw))))
        let j0 = max(0, Int(floor(minY / H * Double(gh)))), j1 = min(gh - 1, Int(ceil(maxY / H * Double(gh))))
        guard i0 <= i1, j0 <= j1 else { return }
        // Orientation-independent point-in-convex-polygon test.
        func inside(_ p: SIMD2<Double>) -> Bool {
            var sign = 0.0
            for k in 0..<4 {
                let a = q[k], b = q[(k + 1) % 4]
                let c = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
                if abs(c) < 1e-12 { continue }
                if sign == 0 { sign = c } else if (c > 0) != (sign > 0) { return false }
            }
            return true
        }
        for j in j0...j1 {
            for i in i0...i1 {
                let p = SIMD2((Double(i) + 0.5) / Double(gw) * W, (Double(j) + 0.5) / Double(gh) * H)
                if inside(p) { grid[j * gw + i] = true }
            }
        }
    }

    /// Largest axis-aligned rectangle of occupied cells (histogram method). Returns cell bounds, end exclusive.
    static func largestRectangle(_ g: [Bool], _ w: Int, _ h: Int) -> (x0: Int, y0: Int, x1: Int, y1: Int)? {
        var heights = [Int](repeating: 0, count: w)
        var best = 0
        var result: (Int, Int, Int, Int)?
        for j in 0..<h {
            for i in 0..<w { heights[i] = g[j * w + i] ? heights[i] + 1 : 0 }
            var stack: [Int] = []
            for i in 0...w {
                let cur = i < w ? heights[i] : 0
                while let top = stack.last, heights[top] > cur {
                    stack.removeLast()
                    let hgt = heights[top]
                    let left = stack.last.map { $0 + 1 } ?? 0
                    let area = hgt * (i - left)
                    if area > best {
                        best = area
                        result = (left, j - hgt + 1, i, j + 1)
                    }
                }
                stack.append(i)
            }
        }
        return result.map { (x0: $0.0, y0: $0.1, x1: $0.2, y1: $0.3) }
    }

    struct Placement {
        var projectors: [VirtualProjector]
        var warnings: [String]
    }

    /// Places one projector under each tile of the canvas, pointing up, zoomed to cover its tile.
    static func autoPlace(surface: CeilingSurface, cols: Int, rows: Int, overlap: Double, lensHeight: Double,
                          model: ProjectorModel, nodeIDs: [String],
                          mode: PlacementMode = .underTiles, setback: Double = 1) -> Placement {
        if mode == .crossed {
            return crossedPlace(surface: surface, cols: cols, rows: rows, overlap: overlap, lensHeight: lensHeight,
                                model: model, nodeIDs: nodeIDs, setback: setback)
        }
        let ov = min(0.5, max(0, overlap))
        let tw = 1 / (Double(cols) - Double(cols - 1) * ov)
        let th = 1 / (Double(rows) - Double(rows - 1) * ov)
        let area = surface.areaSize
        var out: [VirtualProjector] = []
        var warnings: [String] = []
        for r in 0..<rows {
            for c in 0..<cols {
                let index = r * cols + c
                let u = Double(c) * tw * (1 - ov) + tw / 2
                let v = Double(r) * th * (1 - ov) + th / 2
                let C = surface.canvasToWorld(u, v)
                let tileAlong = tw * area.along, tileAcross = th * area.across
                let D = C.z - lensHeight
                // Orientation A: image width along the length. B: width across.
                let throwA = min(D / tileAlong, D * model.aspect / tileAcross)
                let throwB = min(D / tileAcross, D * model.aspect / tileAlong)
                let useA = throwA >= throwB
                let needed = useA ? throwA : throwB
                var p = VirtualProjector()
                p.name = "P\(index + 1)"
                p.nodeID = index < nodeIDs.count ? nodeIDs[index] : nil
                p.model = model
                p.yaw = 0
                p.pitch = 90
                p.roll = useA ? 90 : 0
                p.throwRatio = min(max(needed, model.throwMin), model.throwMax)
                // The lens sits below the image centre minus the lens offset.
                let frame = ProjectorFrame(VirtualProjector(x: C.x, y: C.y, z: lensHeight, yaw: 0, pitch: 90,
                                                            roll: p.roll, throwRatio: p.throwRatio, model: model))
                let shift = frame.up * (frame.yc * D)
                p.x = C.x - shift.x
                p.y = C.y - shift.y
                p.z = lensHeight
                if needed < model.throwMin {
                    warnings.append(String(format: "%@: cannot cover its tile from %.1f m (needs throw %.2f, widest is %.2f). Use more projectors, a smaller area or less overlap.", p.name, D, needed, model.throwMin))
                }
                if D > model.maxDistance {
                    warnings.append(String(format: "%@: %.1f m to the ceiling is beyond the %.1f m focus range.", p.name, D, model.maxDistance))
                }
                if p.x < 0 || p.x > surface.length || p.y < 0 || p.y > surface.width {
                    warnings.append("\(p.name): its position is outside the room.")
                }
                out.append(p)
            }
        }
        return Placement(projectors: out, warnings: warnings)
    }

    /// Crossed placement: each tile gets a projector at the opposite side of the room, aimed across.
    /// Tiles near y = 0 get a projector at y = width + setback, and the other way round.
    /// With side aisles, the lens goes to the centre of the nearest free arch opening.
    static func crossedPlace(surface: CeilingSurface, cols: Int, rows: Int, overlap: Double, lensHeight: Double,
                             model: ProjectorModel, nodeIDs: [String], setback: Double) -> Placement {
        let ov = min(0.5, max(0, overlap))
        let tw = 1 / (Double(cols) - Double(cols - 1) * ov)
        let th = 1 / (Double(rows) - Double(rows - 1) * ov)
        let openings = surface.openingCentres
        var used: [Bool: Set<Int>] = [false: [], true: []]   // side (true = far side) → used openings
        var out: [VirtualProjector] = []
        var warnings: [String] = []
        for r in 0..<rows {
            for c in 0..<cols {
                let index = r * cols + c
                let u0 = Double(c) * tw * (1 - ov), v0 = Double(r) * th * (1 - ov)
                let C = surface.canvasToWorld(u0 + tw / 2, v0 + th / 2)
                // Points around the edge of the tile, to fit the zoom.
                var edge: [Vec3] = []
                for k in 0...4 {
                    let f = Double(k) / 4
                    edge += [surface.canvasToWorld(u0 + tw * f, v0), surface.canvasToWorld(u0 + tw * f, v0 + th),
                             surface.canvasToWorld(u0, v0 + th * f), surface.canvasToWorld(u0 + tw, v0 + th * f)]
                }
                let farSide = C.y < surface.width / 2
                var x = C.x
                if !openings.isEmpty {
                    let order = openings.indices.sorted { abs(openings[$0] - C.x) < abs(openings[$1] - C.x) }
                    if let k = order.first(where: { !used[farSide]!.contains($0) }) ?? order.first {
                        used[farSide]!.insert(k)
                        x = openings[k]
                    }
                }
                let y = farSide ? surface.width + setback : -setback
                var p = VirtualProjector()
                p.name = "P\(index + 1)"
                p.nodeID = index < nodeIDs.count ? nodeIDs[index] : nil
                p.model = model
                p.x = x; p.y = y; p.z = lensHeight
                // Try the width of the image along the room and across; keep the one with the smaller image.
                var a = p, b = p
                let needA = Aim.fit(&a, at: C, widthAxis: Vec3(1, 0, 0), points: edge)
                let needB = Aim.fit(&b, at: C, widthAxis: Vec3(0, farSide ? 1 : -1, 0), points: edge)
                let useA = needA >= needB
                p = useA ? a : b
                let needed = useA ? needA : needB
                let D = length3(C - Vec3(p.x, p.y, p.z))
                if needed < model.throwMin {
                    warnings.append(String(format: "%@: cannot cover its tile from %.1f m (needs throw %.2f, widest is %.2f). Use more projectors, a smaller area or less overlap.", p.name, D, needed, model.throwMin))
                }
                if D > model.maxDistance {
                    warnings.append(String(format: "%@: %.1f m to its tile is beyond the %.1f m focus range. Put it higher or project a smaller area.", p.name, D, model.maxDistance))
                }
                if !surface.lensInRoom(Vec3(p.x, p.y, p.z)) {
                    warnings.append("\(p.name): its position is outside the room (or above the arches of the aisle).")
                }
                out.append(p)
            }
        }
        return Placement(projectors: out, warnings: warnings)
    }
}

// MARK: - Scan import

enum ScanImport {
    /// Turns downward-facing triangles (z up, metres) into a height grid over their floor plan.
    /// Returns the plan size and the grid. The highest downward-facing surface wins, so lamps hanging
    /// below the vault are ignored.
    static func heightGrid(triangles: [(Vec3, Vec3, Vec3)], cols: Int = 161, rows: Int = 97)
        -> (length: Double, width: Double, minZ: Double, heights: [Float])? {
        guard !triangles.isEmpty else { return nil }
        var lo = Vec3(repeating: .infinity), hi = Vec3(repeating: -.infinity)
        for t in triangles {
            for p in [t.0, t.1, t.2] {
                lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            }
        }
        let L = hi.x - lo.x, Wd = hi.y - lo.y
        guard L > 1, Wd > 1 else { return nil }
        var grid = [Float](repeating: -.infinity, count: cols * rows)
        for t in triangles {
            let a = t.0 - lo, b = t.1 - lo, c = t.2 - lo
            let n = cross3(b - a, c - a)
            guard length3(n) > 1e-12, n.z / length3(n) < -0.15 else { continue }
            let minX = min(a.x, b.x, c.x), maxX = max(a.x, b.x, c.x)
            let minY = min(a.y, b.y, c.y), maxY = max(a.y, b.y, c.y)
            let i0 = max(0, Int(ceil(minX / L * Double(cols - 1)))), i1 = min(cols - 1, Int(floor(maxX / L * Double(cols - 1))))
            let j0 = max(0, Int(ceil(minY / Wd * Double(rows - 1)))), j1 = min(rows - 1, Int(floor(maxY / Wd * Double(rows - 1))))
            guard i0 <= i1, j0 <= j1 else { continue }
            let det = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
            guard abs(det) > 1e-12 else { continue }
            for j in j0...j1 {
                let y = Wd * Double(j) / Double(rows - 1)
                for i in i0...i1 {
                    let x = L * Double(i) / Double(cols - 1)
                    let w0 = ((b.y - c.y) * (x - c.x) + (c.x - b.x) * (y - c.y)) / det
                    let w1 = ((c.y - a.y) * (x - c.x) + (a.x - c.x) * (y - c.y)) / det
                    let w2 = 1 - w0 - w1
                    guard w0 >= -1e-9, w1 >= -1e-9, w2 >= -1e-9 else { continue }
                    let z = Float(w0 * a.z + w1 * b.z + w2 * c.z + lo.z)
                    if z > grid[j * cols + i] { grid[j * cols + i] = z }
                }
            }
        }
        // Fill holes from their neighbours.
        guard grid.contains(where: { $0.isFinite }) else { return nil }
        for _ in 0..<200 {
            var changed = false
            var next = grid
            for j in 0..<rows {
                for i in 0..<cols where !grid[j * cols + i].isFinite {
                    var s: Float = 0, k: Float = 0
                    for (di, dj) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                        let ii = i + di, jj = j + dj
                        guard ii >= 0, ii < cols, jj >= 0, jj < rows else { continue }
                        let v = grid[jj * cols + ii]
                        if v.isFinite { s += v; k += 1 }
                    }
                    if k > 0 { next[j * cols + i] = s / k; changed = true }
                }
            }
            grid = next
            if !changed { break }
        }
        return (L, Wd, lo.z, grid.map { $0.isFinite ? $0 : Float(hi.z) })
    }
}
