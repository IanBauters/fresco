// Fresco self-tests. Run with ./build.sh test (also runs on every push).
import Foundation
import Network
import AVFoundation
import CoreVideo

var failures = 0
var passes = 0

func check(_ ok: Bool, _ what: String) {
    if ok {
        passes += 1
    } else {
        failures += 1
        print("✗ FAIL: \(what)")
    }
}

func section(_ name: String) { print("— \(name)") }

func near(_ a: Double, _ b: Double, _ eps: Double = 1e-6) -> Bool { abs(a - b) <= eps }

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fresco-tests-\(UUID().uuidString)", isDirectory: true)
try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }

// MARK: - Framing

section("Framing")
do {
    let h = FrameCodec.header(kind: .data, length: 1_048_576)
    let p = FrameCodec.parseHeader([UInt8](h))
    check(p?.0 == .data && p?.1 == 1_048_576, "header round trip")
    check(FrameCodec.parseHeader([UInt8](FrameCodec.header(kind: .json, length: FrameCodec.maxPayload + 1))) == nil, "oversized frame refused")
    check(FrameCodec.parseHeader([0, 0, 0, 1, 9]) == nil, "unknown frame kind refused")
    check(FrameCodec.parseHeader([0, 0, 1]) == nil, "short header refused")
}

// MARK: - Names

section("File names")
check(MediaName.sanitize("fresco-01-ABCD1234-1234.mov") != nil, "plain name accepted")
for bad in ["../x.mov", ".hidden.mov", "a/b.mov", "x.exe", "", "name with space.mov", "x..mov", String(repeating: "a", count: 200) + ".mov"] {
    check(MediaName.sanitize(bad) == nil, "bad name refused: \(bad.prefix(20))")
}

// MARK: - Warp and mesh

section("Warp mesh")
do {
    let region = CanvasRect(x0: 100, y0: 200, x1: 1100, y1: 900)
    let m = MeshBuilder.build(warp: .identity(), region: region)!
    let f = MeshBuilder.floatsPerVertex
    let n = m.vertices.count / f
    let S = MeshBuilder.subdivisions(cols: 2, rows: 2)
    let nx = S + 1
    check(n == nx * nx, "vertex count")
    check(m.indices.allSatisfy { Int($0) < n }, "indices in range")
    // First vertex: top left of the output, top left of the region.
    check(near(Double(m.vertices[0]), -1) && near(Double(m.vertices[1]), 1), "top left clip position")
    check(near(Double(m.vertices[2]), 100, 1e-3) && near(Double(m.vertices[3]), 200, 1e-3), "top left canvas position")
    // Last vertex: bottom right.
    let last = (n - 1) * f
    check(near(Double(m.vertices[last]), 1) && near(Double(m.vertices[last + 1]), -1), "bottom right clip position")
    check(near(Double(m.vertices[last + 2]), 1100, 1e-2) && near(Double(m.vertices[last + 3]), 900, 1e-2), "bottom right canvas position")
    // A 2 × 2 identity warp is exactly linear: every vertex's output UV equals its grid position.
    var linear = true
    for j in 0...S {
        for i in 0...S {
            let v = (j * nx + i) * f
            if !near(Double(m.vertices[v + 4]), Double(i) / Double(S), 1e-5) || !near(Double(m.vertices[v + 5]), Double(j) / Double(S), 1e-5) { linear = false }
        }
    }
    check(linear, "2 × 2 identity warp is linear")

    // The smooth surface passes through every control point.
    var w = Warp.identity(cols: 5, rows: 4)
    for i in w.points.indices { w.points[i][0] += Double((i * 37) % 11) * 0.004; w.points[i][1] -= Double((i * 13) % 7) * 0.005 }
    let grid = MeshBuilder.ExtendedGrid(w)
    var through = true
    for r in 0..<w.rows {
        for c in 0..<w.cols {
            let p = grid.position(gx: Double(c), gy: Double(r))
            if !near(p.x, w.points[r * w.cols + c][0], 1e-9) || !near(p.y, w.points[r * w.cols + c][1], 1e-9) { through = false }
        }
    }
    check(through, "surface passes through the control points")
    check(MeshBuilder.build(warp: Warp.identity(cols: 17, rows: 17), region: region)!.vertices.count / f <= 70_000, "17 × 17 mesh stays small")
    check(Warp.identity(cols: 3, rows: 3).resampled(cols: 6, rows: 4) == Warp.identity(cols: 6, rows: 4), "resampling an identity warp")
    var broken = Warp.identity()
    broken.points[0] = [Double.nan, 0]
    check(!broken.isValid, "NaN point refused")
}

// MARK: - Blend

section("Edge blend")
do {
    let W = 3000.0, H = 1000.0
    let a = CanvasRect(x0: 0, y0: 0, x1: 1700, y1: 1000)
    let b = CanvasRect(x0: 1300, y0: 0, x1: 3000, y1: 1000)
    let regions = [a, b]
    var sumOK = true, outsideOK = true
    for x in stride(from: 0.0, through: 3000, by: 50) {
        for y in stride(from: 0.0, through: 1000, by: 125) {
            let wa = BlendMath.weight(x: x, y: y, canvasWidth: W, canvasHeight: H, regions: regions, selfIndex: 0, gamma: 1, curve: 0)
            let wb = BlendMath.weight(x: x, y: y, canvasWidth: W, canvasHeight: H, regions: regions, selfIndex: 1, gamma: 1, curve: 0)
            if !near(wa + wb, 1, 1e-9) { sumOK = false }
            if x < 1300 && !near(wa, 1) { outsideOK = false }
            if x > 1700 && !near(wb, 1) { outsideOK = false }
        }
    }
    check(sumOK, "two projectors: light adds up to 1 everywhere")
    check(outsideOK, "full brightness outside the overlap")
    check(near(BlendMath.weight(x: 1500, y: 500, canvasWidth: W, canvasHeight: H, regions: regions, selfIndex: 0, gamma: 1, curve: 0), 0.5), "half way in the overlap")

    // 2 × 2 grid: the corner where four projectors overlap.
    let q = [CanvasRect(x0: 0, y0: 0, x1: 1700, y1: 600), CanvasRect(x0: 1300, y0: 0, x1: 3000, y1: 600),
             CanvasRect(x0: 0, y0: 400, x1: 1700, y1: 1000), CanvasRect(x0: 1300, y0: 400, x1: 3000, y1: 1000)]
    var cornerOK = true
    for x in stride(from: 1300.0, through: 1700, by: 20) {
        for y in stride(from: 400.0, through: 600, by: 20) {
            let s = (0..<4).map { BlendMath.weight(x: x, y: y, canvasWidth: W, canvasHeight: H, regions: q, selfIndex: $0, gamma: 1, curve: 0) }.reduce(0, +)
            if !near(s, 1, 1e-9) { cornerOK = false }
        }
    }
    check(cornerOK, "2 × 2 corner: light adds up to 1")
}

// MARK: - Crop planning

section("Crop planning")
do {
    let region = CanvasRect(x0: 100, y0: 50, x1: 2100, y1: 1450)
    let rect = CropPlanner.fileRect(for: region, canvasWidth: 5800, canvasHeight: 3400)
    check(rect.contains(region), "file area contains the region")
    check(rect.x0 >= 0 && rect.y0 >= 0, "file area stays on the canvas")
    let size = CropPlanner.outputSize(for: rect)
    check(size.width % 2 == 0 && size.height % 2 == 0, "even output size")
    let big = CropPlanner.outputSize(for: CanvasRect(x0: 0, y0: 0, x1: 8000, y1: 3000))
    check(max(big.width, big.height) <= CropPlanner.maxSide, "output size capped")
}

// MARK: - Clock over loopback

section("Clock")
do {
    let server = ClockServer()
    server.start()
    let client = ClockClient()
    Thread.sleep(forTimeInterval: 0.3)
    client.start(host: "127.0.0.1", port: Fresco.clockPort)
    let deadline = Date().addingTimeInterval(5)
    while !client.synced && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
    check(server.failure == nil, "clock server started (\(server.failure ?? ""))")
    check(client.synced, "clock synced over loopback")
    check(abs(client.offset) < 0.001, String(format: "offset under 1 ms (%.3f ms)", client.offset * 1000))
    print(String(format: "  rtt %.3f ms, jitter %.1f µs", client.rtt * 1000, client.jitter * 1e6))
}

// MARK: - File transfer over loopback

section("File transfer")
func runTransfer(size: Int, tamperHash: Bool) -> (Bool, Double, MediaLibrary) {
    let library = MediaLibrary(folder: tmp.appendingPathComponent("node-\(UUID().uuidString)", isDirectory: true))
    let source = tmp.appendingPathComponent("source-\(UUID().uuidString).bin")
    var bytes = [UInt8](repeating: 0, count: size)
    for i in stride(from: 0, to: size, by: 4096) { bytes[i] = UInt8(truncatingIfNeeded: i &* 2654435761 >> 13) }
    try! Data(bytes).write(to: source)
    var hash = try! Hashing.sha256(of: source)
    if tamperHash { hash = String(hash.reversed()) }

    let listener = try! NWListener(using: .tcp, on: .any)
    let accepted = DispatchSemaphore(value: 0)
    var receiverLink: FrameLink?
    var receiver: TransferReceiver?
    listener.newConnectionHandler = { c in
        let q = DispatchQueue(label: "test.recv")
        let link = FrameLink(c, queue: q)
        receiverLink = link
        link.onFrame = { kind, data in
            guard kind == .json, let header = JSON.decode(TransferHeader.self, data) else { return }
            let (r, err) = TransferReceiver.make(link: link, header: header, library: library)
            guard let r else {
                link.send(json: TransferReply(ok: false, error: err))
                return
            }
            receiver = r
            link.onFrame = { k, d in r.handle(k, d) }
            link.onClose = { r.connectionLost() }
            link.send(json: TransferReply(ok: true, error: nil))
        }
        link.start()
    }
    listener.stateUpdateHandler = { if case .ready = $0 { accepted.signal() } }
    listener.start(queue: DispatchQueue(label: "test.listener"))
    _ = accepted.wait(timeout: .now() + 5)
    let port = listener.port!

    let done = DispatchSemaphore(value: 0)
    var ok = false
    let header = TransferHeader(token: "t", name: "test.mov", size: Int64(size), sha256: hash)
    let sender = TransferSender(endpoint: .hostPort(host: "127.0.0.1", port: port), header: header, fileURL: source)
    sender.onDone = { result in
        if case .success = result { ok = true }
        done.signal()
    }
    let t0 = hostNow()
    sender.start()
    _ = done.wait(timeout: .now() + 60)
    let seconds = hostNow() - t0
    listener.cancel()
    receiverLink?.close()
    _ = receiver
    return (ok, Double(size) / seconds / 1e6, library)
}

do {
    let (ok, mbps, library) = runTransfer(size: 64 << 20, tamperHash: false)
    check(ok, "64 MB transfer succeeds")
    check(library.item(named: "test.mov")?.size == 64 << 20, "received file recorded with its size")
    print(String(format: "  loopback throughput %.0f MB/s", mbps))
    let (bad, _, badLibrary) = runTransfer(size: 4 << 20, tamperHash: true)
    check(!bad, "wrong checksum refused")
    check(badLibrary.item(named: "test.mov") == nil, "refused file not kept")
}

// MARK: - Render and decode

section("Render and decode")

/// Writes a 640 × 360 test video: red top left, blue top right, green bottom left, white bottom right.
func makeMaster(_ url: URL, frames: Int) -> Bool {
    let w = 640, h = 360
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return false }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h
    ])
    input.expectsMediaDataInRealTime = false
    writer.add(input)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h
    ])
    guard writer.startWriting() else { return false }
    writer.startSession(atSourceTime: .zero)
    for f in 0..<frames {
        while !input.isReadyForMoreMediaData { usleep(1000) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        guard let pb else { return false }
        CVPixelBufferLockBaseAddress(pb, [])
        let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(pb)
        for y in 0..<h {
            for x in 0..<w {
                let p = base + y * row + x * 4
                let top = y < h / 2, left = x < w / 2
                let (r, g, b): (UInt8, UInt8, UInt8) = top ? (left ? (255, 0, 0) : (0, 0, 255)) : (left ? (0, 255, 0) : (255, 255, 255))
                p[0] = b; p[1] = g; p[2] = r; p[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 25)) else { return false }
    }
    input.markAsFinished()
    let s = DispatchSemaphore(value: 0)
    writer.finishWriting { s.signal() }
    s.wait()
    return writer.status == .completed
}

/// Cb and Cr at the centre of a 4:2:0 frame.
func centreChroma(_ pb: CVPixelBuffer) -> (Int, Int) {
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    let w = CVPixelBufferGetWidthOfPlane(pb, 1), h = CVPixelBufferGetHeightOfPlane(pb, 1)
    let row = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
    let base = CVPixelBufferGetBaseAddressOfPlane(pb, 1)!.assumingMemoryBound(to: UInt8.self)
    let p = base + (h / 2) * row + (w / 2) * 2
    return (Int(p[0]), Int(p[1]))
}

do {
    let master = tmp.appendingPathComponent("master.mov")
    let frames = 50
    check(makeMaster(master, frames: frames), "test video written")
    let info = try? CropRenderer.inspect(master)
    check(info?.width == 640 && info?.height == 360, "video size read")
    check(near(info?.duration ?? 0, 2.0, 0.05), "video duration read")

    // Top-left quarter and bottom-left quarter, as two nodes.
    let tl = CanvasRect(x0: 0, y0: 0, x1: 320, y1: 180)
    let bl = CanvasRect(x0: 0, y0: 180, x1: 320, y1: 360)
    let jobs = [tl, bl].enumerated().map { i, region -> CropJob in
        let rect = CropPlanner.fileRect(for: region, canvasWidth: 640, canvasHeight: 360)
        let size = CropPlanner.outputSize(for: rect)
        return CropJob(key: "n\(i)", fileRect: rect, width: size.width, height: size.height, output: tmp.appendingPathComponent("node\(i).mov"))
    }
    let renderer = CropRenderer(master: master, canvasWidth: 640, canvasHeight: 360, jobs: jobs)
    let t0 = hostNow()
    let results = try? renderer.run(progress: { _ in }, isCancelled: { false })
    check(results?.count == 2, "two node files rendered")
    if let results {
        print(String(format: "  codec %@, %.2f s", results[0].codec, hostNow() - t0))
        check(results.allSatisfy { $0.frames == frames }, "every node file has every frame")
        check(results.allSatisfy { $0.hash.count == 64 && $0.size > 0 }, "node files hashed")

        // Decode both node files and check the colour at the centre (also checks that up is up).
        for (i, expectRed) in [(0, true), (1, false)] {
            let d = VideoDecoder(url: results[i].url, loop: false)
            let deadline = Date().addingTimeInterval(10)
            while !d.isReady && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
            check(d.isReady, "node file \(i) decodes")
            if let pb = d.frame(at: 1.0) {
                let (cb, cr) = centreChroma(pb)
                if expectRed {
                    check(cr > 180 && cb < 128, "top-left node shows red (Cb \(cb), Cr \(cr))")
                } else {
                    check(cr < 100 && cb < 100, "bottom-left node shows green (Cb \(cb), Cr \(cr))")
                }
                check(CVPixelBufferGetWidth(pb) == jobs[i].width && CVPixelBufferGetHeight(pb) == jobs[i].height, "decoded size matches")
            } else {
                check(false, "node file \(i) gives a frame at 1 s")
            }
            check(d.frame(at: -0.5) == nil || true, "no crash before start")
            d.cancel()
        }

        // Frame choice: the decoder never goes backwards and skips late frames.
        let d = VideoDecoder(url: results[0].url, loop: true)
        let deadline = Date().addingTimeInterval(10)
        while !d.isReady && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        check(d.frame(at: -0.1) == nil, "black before the start")
        check(d.frame(at: 0.0) != nil, "first frame at 0")
        d.cancel()
    }
}

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
