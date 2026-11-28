import AVFoundation
import UniformTypeIdentifiers

/// Kodiert Frames als H.264 und erzeugt fortlaufend fMP4-HLS-Segmente im Speicher.
final class HLSSegmenter: NSObject, AVAssetWriterDelegate {
    private struct Segment {
        let index: Int
        let duration: Double
        let data: Data
    }

    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var started = false
    private var lastTime = CMTime.invalid

    private let lock = NSLock()
    private var initSegment: Data?
    private var segments: [Segment] = []
    private var nextIndex = 0

    init(width: Int, height: Int, bitrate: Int) {
        writer = AVAssetWriter(contentType: UTType(AVFileType.mp4.rawValue)!)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(seconds: StreamConfig.segmentSeconds, preferredTimescale: 600)

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: StreamConfig.fps,
                AVVideoMaxKeyFrameIntervalKey: StreamConfig.fps,
                AVVideoMaxKeyFrameIntervalDurationKey: StreamConfig.segmentSeconds,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        super.init()
        writer.delegate = self
        writer.add(input)
    }

    func append(_ pixelBuffer: CVPixelBuffer, at time: CMTime) {
        if !started {
            writer.initialSegmentStartTime = time
            guard writer.startWriting() else { return }
            writer.startSession(atSourceTime: time)
            started = true
        }
        guard writer.status == .writing, input.isReadyForMoreMediaData else { return }
        if lastTime.isValid && time <= lastTime { return }
        if adaptor.append(pixelBuffer, withPresentationTime: time) { lastTime = time }
    }

    func finish() {
        guard started, writer.status == .writing else { return }
        input.markAsFinished()
        writer.finishWriting {}
    }

    // MARK: - AVAssetWriterDelegate

    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData segmentData: Data,
                     segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
        lock.lock(); defer { lock.unlock() }
        switch segmentType {
        case .initialization:
            initSegment = segmentData
        case .separable:
            let duration = segmentReport?.trackReports.first.map { CMTimeGetSeconds($0.duration) }
                ?? StreamConfig.segmentSeconds
            segments.append(Segment(index: nextIndex, duration: duration, data: segmentData))
            nextIndex += 1
            if segments.count > StreamConfig.playlistLength {
                segments.removeFirst(segments.count - StreamConfig.playlistLength)
            }
        @unknown default:
            break
        }
    }

    // MARK: - Zugriff für den HTTP-Server

    func playlist() -> String? {
        lock.lock(); defer { lock.unlock() }
        guard initSegment != nil, let first = segments.first else { return nil }
        let target = max(1, Int((segments.map(\.duration).max() ?? 1).rounded(.up)))
        var m3u8 = """
        #EXTM3U
        #EXT-X-VERSION:7
        #EXT-X-TARGETDURATION:\(target)
        #EXT-X-MEDIA-SEQUENCE:\(first.index)
        #EXT-X-INDEPENDENT-SEGMENTS
        #EXT-X-MAP:URI="init.mp4"

        """
        for s in segments {
            m3u8 += "#EXTINF:\(String(format: "%.3f", s.duration)),\nseg\(s.index).m4s\n"
        }
        return m3u8
    }

    func initializationData() -> Data? {
        lock.lock(); defer { lock.unlock() }
        return initSegment
    }

    func segmentData(index: Int) -> Data? {
        lock.lock(); defer { lock.unlock() }
        return segments.first { $0.index == index }?.data
    }
}
