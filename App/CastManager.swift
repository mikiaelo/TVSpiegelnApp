import Foundation
import GoogleCast

/// Verbindet sich per Google Cast mit dem Fernseher und lässt ihn den
/// HLS-Stream abspielen, den die Broadcast-Extension auf dem iPhone bereitstellt.
final class CastManager: NSObject, ObservableObject {
    static let port = 8080

    @Published private(set) var deviceName: String?
    @Published private(set) var streamReady = false
    @Published private(set) var isCasting = false
    @Published private(set) var errorText: String?

    var isConnected: Bool { deviceName != nil }

    private var pollTimer: Timer?
    private var lastLoadAttempt = Date.distantPast
    private var sessionManager: GCKSessionManager { GCKCastContext.sharedInstance().sessionManager }

    override init() {
        super.init()
        sessionManager.add(self)
        if let s = sessionManager.currentCastSession { deviceName = s.device.friendlyName }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.pollStream()
        }
    }

    // MARK: - Aktionen

    func chooseTV() {
        GCKCastContext.sharedInstance().presentCastDialog()
    }

    func stopCasting() {
        sessionManager.endSessionAndStopCasting(true)
        isCasting = false
    }

    func startCasting() {
        guard let client = sessionManager.currentCastSession?.remoteMediaClient else { return }
        guard let ip = NetworkInfo.wifiIPv4() else {
            errorText = "Keine WLAN-Adresse gefunden. iPhone und TV müssen im selben WLAN sein."
            return
        }
        lastLoadAttempt = Date()
        errorText = nil

        let metadata = GCKMediaMetadata(metadataType: .generic)
        metadata.setString("iPhone-Bildschirm", forKey: kGCKMetadataKeyTitle)

        let builder = GCKMediaInformationBuilder(contentURL: URL(string: "http://\(ip):\(Self.port)/live.m3u8")!)
        builder.streamType = .live
        builder.contentType = "application/x-mpegurl"
        builder.hlsSegmentFormat = .FMP4
        builder.hlsVideoSegmentFormat = .FMP4
        builder.metadata = metadata

        let options = GCKMediaLoadOptions()
        options.autoplay = true

        let request = client.loadMedia(builder.build(), with: options)
        request.delegate = self
        isCasting = true
    }

    // MARK: - Stream-Status abfragen (läuft die Broadcast-Extension?)

    private func pollStream() {
        let url = URL(string: "http://127.0.0.1:\(Self.port)/live.m3u8")!
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1)
        URLSession.shared.dataTask(with: req) { [weak self] data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
                && (data.map { String(decoding: $0, as: UTF8.self).contains("#EXTINF") } ?? false)
            DispatchQueue.main.async { self?.updateStream(ready: ok) }
        }.resume()
    }

    private func updateStream(ready: Bool) {
        if ready != streamReady {
            streamReady = ready
            if !ready { isCasting = false }
        }
        // Automatisch an den TV senden, sobald beides bereit ist
        if ready, isConnected, !isCasting, Date().timeIntervalSince(lastLoadAttempt) > 8 {
            startCasting()
        }
    }
}

extension CastManager: GCKSessionManagerListener {
    func sessionManager(_ sessionManager: GCKSessionManager, didStart session: GCKSession) {
        deviceName = session.device.friendlyName ?? "Fernseher"
        isCasting = false
        lastLoadAttempt = .distantPast
        if streamReady { startCasting() }
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didResumeSession session: GCKSession) {
        deviceName = session.device.friendlyName ?? "Fernseher"
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKSession, withError error: Error?) {
        deviceName = nil
        isCasting = false
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didFailToStart session: GCKSession, withError error: Error) {
        deviceName = nil
        errorText = "Verbindung zum TV fehlgeschlagen: \(error.localizedDescription)"
    }
}

extension CastManager: GCKRequestDelegate {
    func request(_ request: GCKRequest, didFailWithError error: GCKError) {
        isCasting = false
        errorText = "TV konnte den Stream nicht starten: \(error.localizedDescription) – neuer Versuch folgt."
    }
}
