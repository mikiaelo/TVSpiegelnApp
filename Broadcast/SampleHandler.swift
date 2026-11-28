import ReplayKit
import CoreMedia
import ImageIO

/// Wird von iOS gestartet, wenn die Bildschirmübertragung „TV Spiegeln“ beginnt.
/// Nimmt Bild und Ton auf und schickt beides direkt an die Fernseher-App.
final class SampleHandler: RPBroadcastSampleHandler {
    private let videoQueue = DispatchQueue(label: "tvspiegeln.video", qos: .userInteractive)
    private var renderer: FrameRenderer?
    private var encoder: VideoEncoder?
    private var tv: TVConnection?
    private var keepAliveTimer: DispatchSourceTimer?

    private let pendingLock = NSLock()
    private var pendingSource: CVPixelBuffer?
    private var pendingOrientation: CGImagePropertyOrientation = .up
    private var renderScheduled = false

    // nur auf videoQueue
    private var lastFrame: CVPixelBuffer?
    private var lastEncode = CFAbsoluteTimeGetCurrent()

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        let renderer = FrameRenderer(width: StreamConfig.width, height: StreamConfig.height)
        let encoder = VideoEncoder(width: StreamConfig.width, height: StreamConfig.height,
                                   bitrate: StreamConfig.bitrate, fps: StreamConfig.fps)
        let tv = TVConnection()

        encoder.onEncoded = { [weak tv] data, isKeyframe in
            tv?.sendVideo(data, isKeyframe: isKeyframe)
        }
        tv.onNeedKeyframe = { [weak self] in
            guard let self else { return }
            self.videoQueue.async {
                self.encoder?.requestKeyframe()
                self.encodeLastFrame()
            }
        }

        self.renderer = renderer
        self.encoder = encoder
        self.tv = tv
        tv.start()

        // Steht das Bild still, liefert ReplayKit keine Bilder. Damit z. B. nach einem
        // Neuverbinden trotzdem ein Bild ankommt, wird das letzte Bild gelegentlich wiederholt.
        let timer = DispatchSource.makeTimerSource(queue: videoQueue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if CFAbsoluteTimeGetCurrent() - self.lastEncode > 0.5 { self.encodeLastFrame() }
        }
        timer.resume()
        keepAliveTimer = timer

        DispatchQueue.main.asyncAfter(deadline: .now() + StreamConfig.connectTimeout) { [weak self] in
            guard let self, let tv = self.tv, !tv.hasConnected else { return }
            let error = NSError(domain: "TVSpiegeln", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Kein Fernseher gefunden. Öffne auf dem Fernseher die App „TV Spiegeln“ und achte darauf, dass iPhone und Fernseher im selben WLAN sind."
            ])
            self.finishBroadcastWithError(error)
        }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        switch sampleBufferType {
        case .video:
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let raw = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString,
                                      attachmentModeOut: nil) as? NSNumber
            let orientation = raw.flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) } ?? .up

            // Immer nur das neueste Bild verarbeiten (kein Rückstau = keine Verzögerung)
            pendingLock.lock()
            pendingSource = pixelBuffer
            pendingOrientation = orientation
            let needsSchedule = !renderScheduled
            renderScheduled = true
            pendingLock.unlock()
            if needsSchedule { videoQueue.async { self.renderPending() } }

        case .audioApp:
            if let packet = AudioPacker.packet(from: sampleBuffer) { tv?.sendAudio(packet) }

        default:
            break
        }
    }

    private func renderPending() {
        pendingLock.lock()
        let source = pendingSource
        let orientation = pendingOrientation
        pendingSource = nil
        renderScheduled = false
        pendingLock.unlock()

        guard let source, let frame = renderer?.render(source, orientation: orientation) else { return }
        lastFrame = frame
        encode(frame)
    }

    private func encodeLastFrame() {
        if let lastFrame { encode(lastFrame) }
    }

    private func encode(_ frame: CVPixelBuffer) {
        lastEncode = CFAbsoluteTimeGetCurrent()
        encoder?.encode(frame, time: CMClockGetTime(CMClockGetHostTimeClock()))
    }

    override func broadcastFinished() {
        tv?.stop()
        videoQueue.sync {
            keepAliveTimer?.cancel()
            keepAliveTimer = nil
            encoder?.invalidate()
            lastFrame = nil
        }
    }
}
