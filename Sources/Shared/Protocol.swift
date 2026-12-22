// Fresco — protocol and show model shared by the conductor, the nodes and the tests.
import Foundation

enum Fresco {
    static let version = "0.1.0"
    static let bonjourType = "_fresco._tcp"
    static let clockPort: UInt16 = 7700
    /// Seconds between pressing Play and the first frame. Gives every node time to react.
    static let startLead: Double = 3.0
    static let maxNodes = 32
}

// MARK: - Geometry

/// A rectangle in canvas pixels. Canvas y points down.
struct CanvasRect: Codable, Equatable, Hashable {
    var x0: Double
    var y0: Double
    var x1: Double
    var y1: Double

    var width: Double { x1 - x0 }
    var height: Double { y1 - y0 }
    var isValid: Bool { width >= 1 && height >= 1 && [x0, y0, x1, y1].allSatisfy { $0.isFinite } }

    func contains(_ r: CanvasRect) -> Bool {
        r.x0 >= x0 - 0.5 && r.y0 >= y0 - 0.5 && r.x1 <= x1 + 0.5 && r.y1 <= y1 + 0.5
    }

    func clamped(width w: Double, height h: Double) -> CanvasRect {
        CanvasRect(x0: min(max(x0, 0), w), y0: min(max(y0, 0), h), x1: min(max(x1, 0), w), y1: min(max(y1, 0), h))
    }
}

/// Grid warp. Points are in projector output space: 0…1, y pointing down, row-major.
/// Control point (c, r) shows canvas position region.x0 + c/(cols-1)*w, region.y0 + r/(rows-1)*h.
struct Warp: Codable, Equatable {
    static let maxPoints = 33

    var cols: Int
    var rows: Int
    var points: [[Double]]

    static func identity(cols: Int = 2, rows: Int = 2) -> Warp {
        var pts: [[Double]] = []
        pts.reserveCapacity(cols * rows)
        for r in 0..<rows {
            for c in 0..<cols {
                pts.append([Double(c) / Double(cols - 1), Double(r) / Double(rows - 1)])
            }
        }
        return Warp(cols: cols, rows: rows, points: pts)
    }

    var isValid: Bool {
        cols >= 2 && rows >= 2 && cols <= Warp.maxPoints && rows <= Warp.maxPoints
            && points.count == cols * rows
            && points.allSatisfy { $0.count == 2 && $0[0].isFinite && $0[1].isFinite && abs($0[0]) < 10 && abs($0[1]) < 10 }
    }

    func point(_ c: Int, _ r: Int) -> SIMD2<Double> {
        let p = points[r * cols + c]
        return SIMD2(p[0], p[1])
    }

    /// Bilinear sample of the control grid at u, v in 0…1.
    func sample(_ u: Double, _ v: Double) -> SIMD2<Double> {
        let gx = min(max(u, 0), 1) * Double(cols - 1)
        let gy = min(max(v, 0), 1) * Double(rows - 1)
        let cx = min(Int(gx), cols - 2), cy = min(Int(gy), rows - 2)
        let tx = gx - Double(cx), ty = gy - Double(cy)
        let a = point(cx, cy), b = point(cx + 1, cy), c = point(cx, cy + 1), d = point(cx + 1, cy + 1)
        let top = a + (b - a) * tx
        let bottom = c + (d - c) * tx
        return top + (bottom - top) * ty
    }

    /// The same warp with a different number of control points.
    func resampled(cols newCols: Int, rows newRows: Int) -> Warp {
        var pts: [[Double]] = []
        pts.reserveCapacity(newCols * newRows)
        for r in 0..<newRows {
            for c in 0..<newCols {
                let p = sample(Double(c) / Double(newCols - 1), Double(r) / Double(newRows - 1))
                pts.append([p.x, p.y])
            }
        }
        return Warp(cols: newCols, rows: newRows, points: pts)
    }
}

struct ColorAdjust: Codable, Equatable {
    var brightness: Double
    var red: Double
    var green: Double
    var blue: Double
    var gamma: Double

    static let neutral = ColorAdjust(brightness: 1, red: 1, green: 1, blue: 1, gamma: 1)

    var isValid: Bool {
        [brightness, red, green, blue].allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 4 } && gamma.isFinite && gamma >= 0.2 && gamma <= 5
    }
}

/// Settings of one node, kept on the conductor and keyed by the node's ID.
struct NodeConfig: Codable, Equatable {
    var region: CanvasRect
    var warp: Warp
    var color: ColorAdjust
    var outputScreen: Int     // -1 = automatic: first display that is not built in
    var delayMs: Double

    var isValid: Bool {
        region.isValid && warp.isValid && color.isValid && delayMs.isFinite && abs(delayMs) <= 500
    }
}

// MARK: - Messages to the node

/// Everything a node needs to draw its part of the canvas.
struct NodeSetup: Codable, Equatable {
    var number: Int              // 1-based display number, 0 = not in the show
    var canvasWidth: Double
    var canvasHeight: Double
    var blendGamma: Double
    var blendCurve: Double
    var config: NodeConfig?
    var regions: [CanvasRect]    // every node in the show, in show order (for the blend)
    var selfIndex: Int           // index of this node in `regions`, -1 if not in the show

    static let empty = NodeSetup(number: 0, canvasWidth: 1920, canvasHeight: 1080, blendGamma: 2.2, blendCurve: 1,
                                 config: nil, regions: [], selfIndex: -1)
}

enum ProgramKind: String, Codable {
    case black, pattern, video
}

/// What the node shows. `start` is on the conductor's clock. A video with `start == nil` is armed: preloaded, waiting.
struct Program: Codable, Equatable {
    var kind: ProgramKind
    var pattern: String
    var start: Double?
    var loop: Bool
    var duration: Double         // video length in seconds; after it, the node shows black
    var file: String             // name of the file in the node's media folder
    var fileHash: String
    var fileRect: CanvasRect?    // canvas area that the file covers

    static let black = Program(kind: .black, pattern: "", start: nil, loop: false, duration: 0, file: "", fileHash: "", fileRect: nil)

    static func pattern(_ name: String) -> Program {
        Program(kind: .pattern, pattern: name, start: nil, loop: false, duration: 0, file: "", fileHash: "", fileRect: nil)
    }
}

struct Overlay: Codable, Equatable {
    var identify: Bool
    var warpGrid: Bool
    var selectedPoint: Int

    static let none = Overlay(identify: false, warpGrid: false, selectedPoint: -1)
}

struct Hello: Codable {
    var token: String
    var conductorName: String
    var clockPort: UInt16
    var takeOver: Bool
}

// MARK: - Messages from the node

struct ScreenInfo: Codable, Equatable {
    var name: String
    var width: Int
    var height: Int
    var builtIn: Bool
    var refresh: Int
}

struct MediaItem: Codable, Equatable, Hashable {
    var name: String
    var hash: String
    var size: Int64
}

struct TransferProgress: Codable, Equatable {
    var name: String
    var received: Int64
    var total: Int64
}

enum Ownership: String, Codable {
    case ours        // this conductor controls the node
    case other       // another conductor owns the node; it ignores us
}

struct NodeStatus: Codable, Equatable {
    var id: String
    var name: String
    var version: String
    var ownership: Ownership
    var synced: Bool
    var rttMs: Double
    var jitterUs: Double
    var fps: Double
    var dropped: Int
    var outputWidth: Int
    var outputHeight: Int
    var outputScreen: Int        // index in `screens` that carries the projection, -1 = windowed
    var screens: [ScreenInfo]
    var programState: String     // idle, loading, armed, playing, ended, error
    var programDetail: String
    var armedHash: String
    var locked: Bool
    var inputLock: String        // full, basic
    var media: [MediaItem]
    var freeDiskGB: Double
    var thermal: Int             // ProcessInfo.ThermalState raw value: 0 nominal … 3 critical
    var incoming: TransferProgress?
    var autoStart: Bool
}

/// One message on the control connection, sent as a JSON frame.
struct Message: Codable {
    var type: String             // hello, setup, program, overlay, lock, status, reject, deleteMedia
    var hello: Hello? = nil
    var setup: NodeSetup? = nil
    var program: Program? = nil
    var overlay: Overlay? = nil
    var lock: Bool? = nil
    var status: NodeStatus? = nil
    var reason: String? = nil
    var files: [String]? = nil
}

// MARK: - File transfer (separate connection)

struct TransferHeader: Codable {
    var token: String
    var name: String
    var size: Int64
    var sha256: String
}

struct TransferReply: Codable {
    var ok: Bool
    var error: String?
}

// MARK: - Helpers

enum JSON {
    static func encode<T: Encodable>(_ value: T) -> Data? {
        try? JSONEncoder().encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}

/// Colour of a node in the UI and in Identify, from its position in the show.
func nodeHue(index: Int) -> Double {
    (Double(index) * 0.618033988749895).truncatingRemainder(dividingBy: 1)
}
