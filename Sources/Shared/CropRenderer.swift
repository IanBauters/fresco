// Fresco — renders one file per node from the master video, in a single pass.
//
// The master is decoded once. Each frame is cropped on the GPU (Core Image) for every node in parallel,
// and each crop goes to its own hardware encoder (HEVC, or H.264 if HEVC is not available).
import Foundation
import AVFoundation
import CoreImage
import Metal
import VideoToolbox

struct MasterInfo: Codable, Equatable {
    var width: Int
    var height: Int
    var fps: Double
    var duration: Double
    var codec: String
}

struct CropJob {
    var key: String              // node ID
    var fileRect: CanvasRect     // canvas area
    var width: Int               // output pixels
    var height: Int
    var output: URL
}

struct CropResult {
    var key: String
    var url: URL
    var hash: String
    var size: Int64
    var codec: String
    var frames: Int
}

struct RenderError: Error, CustomStringConvertible {
    var description: String
    init(_ d: String) { description = d }
}

final class CropRenderer: @unchecked Sendable {
    let master: URL
    let canvasWidth: Double
    let canvasHeight: Double
    let jobs: [CropJob]

    init(master: URL, canvasWidth: Double, canvasHeight: Double, jobs: [CropJob]) {
        self.master = master
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
        self.jobs = jobs
    }

    static func inspect(_ url: URL) throws -> MasterInfo {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = asset.tracks(withMediaType: .video).first else { throw RenderError("The file has no video track.") }
        guard track.preferredTransform.isIdentity else { throw RenderError("Rotated videos are not supported. Export the video without rotation.") }
        let size = track.naturalSize
        let fps = Double(track.nominalFrameRate)
        let duration = CMTimeGetSeconds(asset.duration)
        guard size.width >= 16, size.height >= 16, duration.isFinite, duration > 0 else { throw RenderError("The video cannot be read.") }
        var codec = "?"
        if let desc = track.formatDescriptions.first {
            let fd = desc as! CMFormatDescription
            let sub = CMFormatDescriptionGetMediaSubType(fd)
            let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((sub >> UInt32($0)) & 0xFF))) }
            codec = String(chars).trimmingCharacters(in: .whitespaces)
        }
        return MasterInfo(width: Int(size.width), height: Int(size.height), fps: fps > 0 ? fps : 25, duration: duration, codec: codec)
    }

    /// Renders all jobs. Calls `progress` with 0…1 (render) on a background thread.
    func run(progress: @escaping (Double) -> Void, isCancelled: @escaping () -> Bool) throws -> [CropResult] {
        do {
            return try attempt(codec: .hevc, progress: progress, isCancelled: isCancelled)
        } catch let e as CodecUnavailable {
            NSLog("Fresco: HEVC encoding not available (\(e.reason)), using H.264")
            return try attempt(codec: .h264, progress: progress, isCancelled: isCancelled)
        }
    }

    private struct CodecUnavailable: Error { var reason: String }

    private final class Slot {
        let job: CropJob
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        var frames = 0

        init(job: CropJob, writer: AVAssetWriter, input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor) {
            self.job = job
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
        }
    }

    private func makeSlot(_ job: CropJob, codec: AVVideoCodecType, fps: Double) throws -> Slot {
        try? FileManager.default.removeItem(at: job.output)
        let writer = try AVAssetWriter(outputURL: job.output, fileType: .mov)
        let gop = max(1, Int(fps.rounded()))
        var bitrate = CropPlanner.bitrate(width: job.width, height: job.height, fps: fps)
        var compression: [String: Any] = [
            AVVideoMaxKeyFrameIntervalKey: gop,
            AVVideoExpectedSourceFrameRateKey: gop,
            AVVideoAllowFrameReorderingKey: false
        ]
        if codec == .hevc {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main_AutoLevel as String
        } else {
            bitrate = min(bitrate * 3 / 2, 80_000_000)
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        compression[AVVideoAverageBitRateKey] = bitrate
        let settings: [String: Any] = [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: job.width,
            AVVideoHeightKey: job.height,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw CodecUnavailable(reason: "writer refused settings") }
        writer.add(input)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: job.width,
            kCVPixelBufferHeightKey as String: job.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ])
        guard writer.startWriting() else {
            throw CodecUnavailable(reason: writer.error?.localizedDescription ?? "cannot start writer")
        }
        writer.startSession(atSourceTime: .zero)
        return Slot(job: job, writer: writer, input: input, adaptor: adaptor)
    }

    private func attempt(codec: AVVideoCodecType, progress: @escaping (Double) -> Void, isCancelled: @escaping () -> Bool) throws -> [CropResult] {
        guard !jobs.isEmpty else { return [] }
        let info = try CropRenderer.inspect(master)
        let asset = AVURLAsset(url: master, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = asset.tracks(withMediaType: .video).first else { throw RenderError("The file has no video track.") }
        let sx = Double(info.width) / canvasWidth
        let sy = Double(info.height) / canvasHeight
        let masterHeight = Double(info.height)

        var built: [Slot] = []
        do {
            for job in jobs { built.append(try makeSlot(job, codec: codec, fps: info.fps)) }
        } catch {
            for s in built {
                s.writer.cancelWriting()
                try? FileManager.default.removeItem(at: s.job.output)
            }
            throw error
        }
        let slots = built
        var finished = false
        defer {
            if !finished {
                for s in slots {
                    s.writer.cancelWriting()
                    try? FileManager.default.removeItem(at: s.job.output)
                }
            }
        }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw RenderError("The video format cannot be decoded.") }
        reader.add(output)
        guard reader.startReading() else { throw RenderError(reader.error?.localizedDescription ?? "Cannot read the video.") }

        guard let device = MTLCreateSystemDefaultDevice() else { throw RenderError("No GPU available.") }
        let context = CIContext(mtlDevice: device, options: [
            .workingColorSpace: NSNull(),
            .outputColorSpace: NSNull(),
            .cacheIntermediates: false
        ])

        // Crop rectangles in master pixels, Core Image coordinates (origin bottom left).
        let crops: [CGRect] = slots.map { s in
            let r = s.job.fileRect
            return CGRect(x: r.x0 * sx, y: masterHeight - r.y1 * sy, width: r.width * sx, height: r.height * sy)
        }

        var firstPTS: CMTime?
        var frameIndex = 0
        let errors = Locked<String?>(nil)

        while true {
            if isCancelled() {
                reader.cancelReading()
                throw RenderError("Cancelled.")
            }
            let next: CMSampleBuffer? = autoreleasepool { output.copyNextSampleBuffer() }
            guard let sample = next else { break }
            guard let source = CMSampleBufferGetImageBuffer(sample) else { continue }
            let rawPTS = CMSampleBufferGetPresentationTimeStamp(sample)
            if firstPTS == nil { firstPTS = rawPTS }
            let pts = CMTimeSubtract(rawPTS, firstPTS ?? .zero)
            let image = CIImage(cvPixelBuffer: source)

            DispatchQueue.concurrentPerform(iterations: slots.count) { i in
                autoreleasepool {
                    let slot = slots[i]
                    while !slot.input.isReadyForMoreMediaData {
                        if slot.writer.status == .failed || errors.get() != nil { return }
                        usleep(500)
                    }
                    guard let pool = slot.adaptor.pixelBufferPool else {
                        errors.set("encoder has no buffer pool")
                        return
                    }
                    var out: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out else {
                        errors.set("out of video memory")
                        return
                    }
                    let src = crops[i]
                    let kx = Double(slot.job.width) / src.width
                    let ky = Double(slot.job.height) / src.height
                    var img = image.cropped(to: src).transformed(by: CGAffineTransform(translationX: -src.minX, y: -src.minY))
                    if abs(kx - 1) > 1e-6 || abs(ky - 1) > 1e-6 {
                        img = img.transformed(by: CGAffineTransform(scaleX: kx, y: ky))
                    }
                    context.render(img, to: out, bounds: CGRect(x: 0, y: 0, width: slot.job.width, height: slot.job.height), colorSpace: nil)
                    if slot.adaptor.append(out, withPresentationTime: pts) {
                        slot.frames += 1
                    } else {
                        errors.set(slot.writer.error?.localizedDescription ?? "encoder stopped")
                    }
                }
            }

            if let failed = slots.first(where: { $0.writer.status == .failed }) {
                let reason = failed.writer.error?.localizedDescription ?? "encoder failed"
                if frameIndex < 2 && codec == .hevc { throw CodecUnavailable(reason: reason) }
                throw RenderError("Encoding failed: \(reason)")
            }
            if let e = errors.get() { throw RenderError("Encoding failed: \(e)") }

            frameIndex += 1
            if frameIndex % 10 == 0 {
                progress(min(CMTimeGetSeconds(pts) / info.duration, 1) * 0.97)
            }
        }
        if reader.status == .failed {
            throw RenderError(reader.error?.localizedDescription ?? "Decoding failed.")
        }
        guard frameIndex > 0 else { throw RenderError("The video has no frames.") }

        for slot in slots {
            slot.input.markAsFinished()
            let done = DispatchSemaphore(value: 0)
            slot.writer.finishWriting { done.signal() }
            done.wait()
            guard slot.writer.status == .completed else {
                throw RenderError(slot.writer.error?.localizedDescription ?? "Cannot finish \(slot.job.output.lastPathComponent).")
            }
        }
        finished = true

        let codecName = codec == .hevc ? "HEVC" : "H.264"
        let results = Locked<[CropResult?]>(Array(repeating: nil, count: slots.count))
        let hashErrors = Locked<String?>(nil)
        DispatchQueue.concurrentPerform(iterations: slots.count) { i in
            let slot = slots[i]
            do {
                let hash = try Hashing.sha256(of: slot.job.output)
                let size = FileInfo.size(slot.job.output) ?? 0
                results.update { $0[i] = CropResult(key: slot.job.key, url: slot.job.output, hash: hash, size: size, codec: codecName, frames: slot.frames) }
            } catch {
                hashErrors.set("Cannot read \(slot.job.output.lastPathComponent)")
            }
        }
        if let e = hashErrors.get() { throw RenderError(e) }
        progress(1)
        return results.get().compactMap { $0 }
    }
}
