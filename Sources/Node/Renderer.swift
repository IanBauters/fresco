// Fresco Node — projector output: grid warp, edge blend, colour, patterns and video on the shared clock.
//
// Rendering runs on its own thread, driven by CAMetalDisplayLink. The main thread never blocks it:
// it only swaps a small input snapshot under a lock.
import AppKit
import Metal
import QuartzCore
import CoreVideo
import CoreText

final class MetalView: NSView {
    let metalLayer = CAMetalLayer()
    private let blankCursor = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func makeBackingLayer() -> CALayer { metalLayer }

    override func layout() {
        super.layout()
        updateDrawableSize()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    /// The cursor never shows on the projector.
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: blankCursor)
    }

    func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? 1
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(1, (bounds.width * scale).rounded()),
                                         height: max(1, (bounds.height * scale).rounded()))
    }
}

/// What the main thread hands to the render thread.
struct RenderInputs {
    var setup = NodeSetup.empty
    var program = Program.black
    var overlay = Overlay.none
    var locked = false
    var decoder: VideoDecoder?
}

struct RenderStats {
    var fps: Double = 0
    var outputWidth = 0
    var outputHeight = 0
    var lateFrames = 0
    var phaseMs: Double = 0      // refresh moment on the shared clock, modulo one period
    var refreshHz: Double = 0
}

private final class DisplayLinkTarget: NSObject, CAMetalDisplayLinkDelegate {
    weak var renderer: Renderer?
    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        renderer?.render(update)
    }
}

private struct GPUMesh {
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let indexCount: Int
}

private struct MeshKey: Equatable {
    var warp: Warp
    var region: CanvasRect
}

final class Renderer {
    private let layer: CAMetalLayer
    private let clock: ClockClient
    private let inputs = Locked(RenderInputs())
    let stats = Locked(RenderStats())

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState
    private var textureCache: CVMetalTextureCache?
    private let dummyY: MTLTexture
    private let dummyC: MTLTexture
    private let dummyNumber: MTLTexture
    private let target = DisplayLinkTarget()
    private var thread: Thread?

    // Render-thread state
    private var mesh: GPUMesh?
    private var meshKey: MeshKey?
    private var numberTexture: MTLTexture?
    private var numberAspect: Float = 1
    private var numberShown = -1
    private var uniforms = [Float](repeating: 0, count: 32 + 32 * 4)
    private var frameCount = 0
    private var fpsWindowStart = hostNow()
    private var fpsFrames = 0
    private var lastPresent = 0.0

    init?(clock: ClockClient, layer: CAMetalLayer) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        self.clock = clock

        guard let url = Bundle.main.url(forResource: "Shaders", withExtension: "metal"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            NSLog("Fresco: Shaders.metal missing from the app bundle")
            return nil
        }
        do {
            let library = try device.makeLibrary(source: source, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: "vmain")
            desc.fragmentFunction = library.makeFunction(name: "fmain")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            NSLog("Fresco: shader compile failed: \(error)")
            return nil
        }

        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear
        sd.magFilter = .linear
        sd.sAddressMode = .clampToEdge
        sd.tAddressMode = .clampToEdge
        guard let s = device.makeSamplerState(descriptor: sd) else { return nil }
        sampler = s

        func texture(_ format: MTLPixelFormat, _ bytes: [UInt8]) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: 1, height: 1, mipmapped: false)
            d.usage = .shaderRead
            guard let t = device.makeTexture(descriptor: d) else { return nil }
            t.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: bytes, bytesPerRow: bytes.count)
            return t
        }
        guard let y = texture(.r8Unorm, [16]), let c = texture(.rg8Unorm, [128, 128]), let n = texture(.r8Unorm, [0]) else { return nil }
        dummyY = y
        dummyC = c
        dummyNumber = n

        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        textureCache = cache

        self.layer = layer
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        target.renderer = self
    }

    func update(_ body: (inout RenderInputs) -> Void) {
        inputs.update { body(&$0) }
    }

    func start() {
        guard thread == nil else { return }
        let layer = self.layer
        let target = self.target
        let t = Thread {
            let link = CAMetalDisplayLink(metalLayer: layer)
            link.delegate = target
            link.preferredFrameLatency = 2
            link.add(to: .current, forMode: .default)
            while !Thread.current.isCancelled {
                autoreleasepool {
                    _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.5))
                }
            }
            link.invalidate()
        }
        t.name = "fresco.render"
        t.qualityOfService = .userInteractive
        t.start()
        thread = t
    }

    // MARK: - Render thread

    fileprivate func render(_ update: CAMetalDisplayLink.Update) {
        let drawable = update.drawable
        let presentAt = update.targetPresentationTimestamp
        let input = inputs.get()
        guard let cb = queue.makeCommandBuffer() else { return }

        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = drawable.texture
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].storeAction = .store
        rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }

        var keepAlive: [CVMetalTexture] = []
        let setup = input.setup
        if let cfg = setup.config, setup.selfIndex >= 0, let m = ensureMesh(MeshKey(warp: cfg.warp, region: cfg.region)) {
            var yTex = dummyY, cTex = dummyC
            var y2Tex = dummyY, c2Tex = dummyC
            for i in uniforms.indices { uniforms[i] = 0 }
            let shared = presentAt + clock.offset + cfg.delayMs / 1000
            let program = input.program
            let overlay = input.locked ? Overlay.none : input.overlay

            uniforms[0] = Float(setup.canvasWidth)
            uniforms[1] = Float(setup.canvasHeight)
            switch program.kind {
            case .pattern where !input.locked:
                uniforms[3] = 1
                uniforms[4] = Float(["sync": 0, "grid": 1, "white": 2, "bars": 3][program.pattern] ?? 0)
                uniforms[2] = Float((shared - (program.start ?? 0)).truncatingRemainder(dividingBy: 3600))
            case .video:
                if let start = program.start, let decoder = input.decoder, let rect = program.fileRect {
                    let t = shared - start
                    let ended = !program.loop && program.duration > 0 && t >= program.duration
                    if t >= 0, !ended, let pair = decoder.framePair(at: t), let tex = makeTextures(pair.0) {
                        uniforms[3] = 2
                        yTex = tex.y
                        cTex = tex.c
                        keepAlive = tex.refs
                        y2Tex = tex.y
                        c2Tex = tex.c
                        if setup.frameBlend, let next = pair.1, pair.2 > 0.001, let tex2 = makeTextures(next) {
                            y2Tex = tex2.y
                            c2Tex = tex2.c
                            keepAlive += tex2.refs
                            uniforms[26] = Float(pair.2)
                        }
                        uniforms[20] = Float(rect.x0)
                        uniforms[21] = Float(rect.y0)
                        uniforms[22] = Float(rect.x1)
                        uniforms[23] = Float(rect.y1)
                    }
                }
            default:
                uniforms[3] = 0
            }
            let count = min(setup.regions.count, Fresco.maxNodes)
            uniforms[5] = Float(count)
            uniforms[6] = setup.selfIndex < count ? Float(setup.selfIndex) : -1
            uniforms[7] = Float(setup.blendGamma)
            uniforms[8] = Float(setup.blendCurve)
            uniforms[9] = Float(cfg.color.brightness)
            uniforms[10] = Float(cfg.color.gamma)
            uniforms[11] = Float(cfg.color.red)
            uniforms[12] = Float(cfg.color.green)
            uniforms[13] = Float(cfg.color.blue)
            uniforms[14] = overlay.identify ? 1 : 0
            uniforms[15] = overlay.warpGrid ? 1 : 0
            uniforms[16] = Float(cfg.warp.cols)
            uniforms[17] = Float(cfg.warp.rows)
            uniforms[18] = Float(overlay.selectedPoint)
            uniforms[19] = Float(nodeHue(index: setup.selfIndex))
            let size = drawable.texture
            uniforms[24] = Float(size.width) / Float(max(size.height, 1))
            for i in 0..<count {
                let r = setup.regions[i]
                uniforms[32 + i * 4] = Float(r.x0)
                uniforms[33 + i * 4] = Float(r.y0)
                uniforms[34 + i * 4] = Float(r.x1)
                uniforms[35 + i * 4] = Float(r.y1)
            }
            var numberTex = dummyNumber
            if overlay.identify, let n = numberTextureFor(setup.number) {
                numberTex = n
                uniforms[25] = numberAspect
            }

            enc.setRenderPipelineState(pipeline)
            enc.setVertexBuffer(m.vertices, offset: 0, index: 0)
            uniforms.withUnsafeBytes { raw in
                enc.setFragmentBytes(raw.baseAddress!, length: raw.count, index: 0)
            }
            enc.setFragmentTexture(yTex, index: 0)
            enc.setFragmentTexture(cTex, index: 1)
            enc.setFragmentTexture(numberTex, index: 2)
            enc.setFragmentTexture(y2Tex, index: 3)
            enc.setFragmentTexture(c2Tex, index: 4)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: m.indexCount, indexType: .uint32,
                                      indexBuffer: m.indices, indexBufferOffset: 0)
        }
        // Not in the show yet: the projector stays black.
        enc.endEncoding()

        if !keepAlive.isEmpty {
            let retained = keepAlive
            cb.addCompletedHandler { _ in _ = retained }
        }
        cb.present(drawable)
        cb.commit()

        updateStats(present: presentAt, width: drawable.texture.width, height: drawable.texture.height)
        updatePhase(present: presentAt)
    }

    private var periodEstimate = 0.0
    private var lastPhasePresent = 0.0

    /// Measures the refresh period and where each refresh falls on the shared clock.
    /// Macs cannot shift their refresh, so this is shown, not corrected.
    private func updatePhase(present: Double) {
        defer { lastPhasePresent = present }
        guard lastPhasePresent > 0 else { return }
        let dt = present - lastPhasePresent
        guard dt > 0.004, dt < 0.05 else { return }
        periodEstimate = periodEstimate == 0 ? dt : periodEstimate * 0.98 + dt * 0.02
        guard frameCount % 15 == 0, periodEstimate > 0 else { return }
        let shared = present + clock.offset
        let phase = shared - floor(shared / periodEstimate) * periodEstimate
        let period = periodEstimate
        stats.update {
            $0.phaseMs = phase * 1000
            $0.refreshHz = 1 / period
        }
    }

    private func updateStats(present: Double, width: Int, height: Int) {
        fpsFrames += 1
        frameCount += 1
        let now = hostNow()
        var late = 0
        if lastPresent > 0, present - lastPresent > 1.6 / max(stats.get().fps, 24) { late = 1 }
        lastPresent = present
        if now - fpsWindowStart >= 1 {
            let fps = Double(fpsFrames) / (now - fpsWindowStart)
            fpsFrames = 0
            fpsWindowStart = now
            stats.update {
                $0.fps = fps
                $0.outputWidth = width
                $0.outputHeight = height
                $0.lateFrames += late
            }
        } else if late > 0 {
            stats.update { $0.lateFrames += late }
        }
        if frameCount % 600 == 0, let cache = textureCache {
            CVMetalTextureCacheFlush(cache, 0)
        }
    }

    private func makeTextures(_ pb: CVPixelBuffer) -> (y: MTLTexture, c: MTLTexture, refs: [CVMetalTexture])? {
        guard let cache = textureCache, CVPixelBufferGetPlaneCount(pb) >= 2 else { return nil }
        var yRef: CVMetalTexture?
        var cRef: CVMetalTexture?
        let r1 = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pb, nil, .r8Unorm,
                                                           CVPixelBufferGetWidthOfPlane(pb, 0),
                                                           CVPixelBufferGetHeightOfPlane(pb, 0), 0, &yRef)
        let r2 = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pb, nil, .rg8Unorm,
                                                           CVPixelBufferGetWidthOfPlane(pb, 1),
                                                           CVPixelBufferGetHeightOfPlane(pb, 1), 1, &cRef)
        guard r1 == kCVReturnSuccess, r2 == kCVReturnSuccess, let yRef, let cRef,
              let y = CVMetalTextureGetTexture(yRef), let c = CVMetalTextureGetTexture(cRef) else { return nil }
        return (y, c, [yRef, cRef])
    }

    private func ensureMesh(_ key: MeshKey) -> GPUMesh? {
        if key == meshKey, let mesh { return mesh }
        guard let m = MeshBuilder.build(warp: key.warp, region: key.region),
              let vb = device.makeBuffer(bytes: m.vertices, length: m.vertices.count * MemoryLayout<Float>.stride, options: .storageModeShared),
              let ib = device.makeBuffer(bytes: m.indices, length: m.indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
        else { return mesh }
        let g = GPUMesh(vertices: vb, indices: ib, indexCount: m.indices.count)
        mesh = g
        meshKey = key
        return g
    }

    /// White node number on black, drawn once with Core Text when the number changes.
    private func numberTextureFor(_ number: Int) -> MTLTexture? {
        if number == numberShown, let numberTexture { return numberTexture }
        let text = number > 0 ? "\(number)" : "?"
        let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 360, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let bounds = CTLineGetImageBounds(line, nil)
        let pad: CGFloat = 40
        let w = Int(bounds.width + pad * 2), h = Int(bounds.height + pad * 2)
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.textPosition = CGPoint(x: pad - bounds.minX, y: pad - bounds.minY)
        CTLineDraw(line, ctx)
        guard let data = ctx.data else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w)
        numberTexture = tex
        numberAspect = Float(w) / Float(h)
        numberShown = number
        return tex
    }
}
