// Fresco — decodes a local video file ahead of time into a small frame queue.
// The renderer asks for the frame that belongs to the shared-clock time of each refresh,
// so playback can never drift: a late frame is skipped, never shown late.
import Foundation
import AVFoundation
import CoreVideo

final class VideoDecoder {
    enum State: Equatable {
        case loading
        case ready          // first frames decoded, waiting for the start time
        case playing
        case finished       // all frames decoded (not looping)
        case failed(String)
    }

    let url: URL
    let loop: Bool
    let startAt: Double

    private let lock = NSLock()
    private var frames: [(pts: Double, buffer: CVPixelBuffer)] = []
    private var cancelled = false
    private var _state = State.loading
    private var lastShown = -Double.infinity
    private var current: CVPixelBuffer?
    private var _dropped = 0
    private var _duration: Double = 0
    private var _size = CGSize.zero

    /// Frames held in memory. At 1920 × 1200 in 4:2:0 that is about 3.5 MB per frame.
    static let capacity = 6
    /// Number of decoded frames before the decoder counts as ready.
    static let readyFrames = 3

    init(url: URL, loop: Bool, startAt: Double = 0) {
        self.url = url
        self.loop = loop
        self.startAt = max(0, startAt)
        let thread = Thread { [weak self] in self?.run() }
        thread.name = "fresco.decoder"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    var state: State { lock.lock(); defer { lock.unlock() }; return _state }
    var dropped: Int { lock.lock(); defer { lock.unlock() }; return _dropped }
    var duration: Double { lock.lock(); defer { lock.unlock() }; return _duration }
    var size: CGSize { lock.lock(); defer { lock.unlock() }; return _size }
    var bufferedFrames: Int { lock.lock(); defer { lock.unlock() }; return frames.count }

    var isReady: Bool {
        switch state {
        case .ready, .playing, .finished: return true
        default: return false
        }
    }

    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func cancel() {
        lock.lock()
        cancelled = true
        frames.removeAll()
        current = nil
        lock.unlock()
    }

    private func setState(_ s: State) {
        lock.lock()
        if case .failed = _state {} else { _state = s }
        lock.unlock()
    }

    private func run() {
        guard FileManager.default.fileExists(atPath: url.path) else {
            setState(.failed("file missing: \(url.lastPathComponent)"))
            return
        }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = asset.tracks(withMediaType: .video).first else {
            setState(.failed("no video track"))
            return
        }
        let duration = CMTimeGetSeconds(asset.duration)
        guard duration.isFinite, duration > 0 else {
            setState(.failed("unreadable duration"))
            return
        }
        lock.lock()
        _duration = duration
        _size = track.naturalSize
        lock.unlock()

        var loopIndex = 0
        var position = startAt
        if loop {
            loopIndex = Int(floor(startAt / duration))
            position = startAt - Double(loopIndex) * duration
        } else if startAt >= duration {
            setState(.finished)
            return
        }

        let settings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]

        while !isCancelled {
            let reader: AVAssetReader
            do {
                reader = try AVAssetReader(asset: asset)
            } catch {
                setState(.failed(error.localizedDescription))
                return
            }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else {
                setState(.failed("unsupported video format"))
                return
            }
            reader.add(output)
            reader.timeRange = CMTimeRange(start: CMTime(seconds: position, preferredTimescale: 90000), duration: .positiveInfinity)
            guard reader.startReading() else {
                setState(.failed(reader.error?.localizedDescription ?? "cannot read video"))
                return
            }
            let base = Double(loopIndex) * duration
            while !isCancelled {
                let next: CMSampleBuffer? = autoreleasepool { output.copyNextSampleBuffer() }
                guard let sample = next else { break }
                guard let pb = CMSampleBufferGetImageBuffer(sample) else { continue }
                let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)) + base
                push(pts: pts, buffer: pb)
            }
            if reader.status == .failed {
                setState(.failed(reader.error?.localizedDescription ?? "decode failed"))
                return
            }
            reader.cancelReading()
            if !loop {
                lock.lock()
                if case .failed = _state {
                } else if frames.isEmpty && current == nil {
                    _state = .failed("no frames decoded")
                } else if _state == .loading {
                    _state = .ready
                }
                lock.unlock()
                return
            }
            loopIndex += 1
            position = 0
        }
    }

    /// Waits while the queue is full. The renderer frees places as time moves on.
    private func push(pts: Double, buffer: CVPixelBuffer) {
        while true {
            lock.lock()
            if cancelled {
                lock.unlock()
                return
            }
            if frames.count < VideoDecoder.capacity {
                frames.append((pts: pts, buffer: buffer))
                if _state == .loading && frames.count >= VideoDecoder.readyFrames { _state = .ready }
                lock.unlock()
                return
            }
            if _state == .loading { _state = .ready }
            lock.unlock()
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    /// The frame due at `t`, the frame after it (if decoded) and how far `t` is between them (0…1).
    /// Used for frame blending. Returns nil before the first frame is due.
    func framePair(at t: Double) -> (CVPixelBuffer, CVPixelBuffer?, Double)? {
        guard let current = frame(at: t) else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard frames.count >= 2, frames[0].buffer === current else { return (current, nil, 0) }
        let p0 = frames[0].pts, p1 = frames[1].pts
        guard p1 > p0 else { return (current, nil, 0) }
        return (current, frames[1].buffer, min(max((t - p0) / (p1 - p0), 0), 1))
    }

    /// The frame that should be on screen at media time `t` (seconds since the program started).
    /// Returns nil before the first frame is due.
    func frame(at t: Double) -> CVPixelBuffer? {
        lock.lock(); defer { lock.unlock() }
        let eps = 0.0005
        while frames.count >= 2 && frames[1].pts <= t + eps {
            if frames[0].pts > lastShown { _dropped += 1 }
            frames.removeFirst()
        }
        if let f = frames.first, f.pts <= t + eps, f.pts != lastShown {
            lastShown = f.pts
            current = f.buffer
            if _state == .ready { _state = .playing }
        }
        return current
    }
}
