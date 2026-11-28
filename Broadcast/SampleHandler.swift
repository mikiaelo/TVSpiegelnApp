import ReplayKit
import CoreMedia
import ImageIO

/// Wird von iOS gestartet, wenn die Bildschirmübertragung "TV Spiegeln" beginnt.
/// Nimmt den Bildschirm auf, kodiert ihn als H.264/HLS und stellt ihn per HTTP
/// im WLAN bereit, damit der Fernseher (Chromecast) ihn abspielen kann.
final class SampleHandler: RPBroadcastSampleHandler {
    private let queue = DispatchQueue(label: "tvspiegeln.capture", qos: .userInteractive)
    private var renderer: FrameRenderer?
    private var segmenter: HLSSegmenter?
    private var server: HTTPServer?
    private var timer: DispatchSourceTimer?

    private var pendingSource: CVPixelBuffer?
    private var pendingOrientation: CGImagePropertyOrientation = .up
    private var lastFrame: CVPixelBuffer?

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let segmenter = HLSSegmenter(width: StreamConfig.width, height: StreamConfig.height,
                                     bitrate: StreamConfig.bitrate)
        do {
            let server = try HTTPServer(port: StreamConfig.port, segmenter: segmenter)
            server.start()
            self.server = server
        } catch {
            finishBroadcastWithError(error)
            return
        }
        self.segmenter = segmenter
        self.renderer = FrameRenderer(width: StreamConfig.width, height: StreamConfig.height)

        // Konstante Bildrate: auch bei unverändertem Bildschirm (ReplayKit liefert dann
        // keine Frames) wird das letzte Bild wiederholt, damit der Stream weiterläuft.
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.05, repeating: 1.0 / Double(StreamConfig.fps), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let raw = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString,
                                  attachmentModeOut: nil) as? NSNumber
        let orientation = raw.flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) } ?? .up
        queue.async {
            self.pendingSource = pixelBuffer
            self.pendingOrientation = orientation
        }
    }

    private func tick() {
        guard let renderer, let segmenter else { return }
        if let source = pendingSource {
            pendingSource = nil
            if let frame = renderer.render(source, orientation: pendingOrientation) {
                lastFrame = frame
            }
        }
        guard let frame = lastFrame else { return }
        segmenter.append(frame, at: CMClockGetTime(CMClockGetHostTimeClock()))
    }

    override func broadcastFinished() {
        queue.sync {
            timer?.cancel()
            timer = nil
            segmenter?.finish()
            server?.stop()
            lastFrame = nil
            pendingSource = nil
        }
    }
}
