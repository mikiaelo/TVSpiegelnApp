import Foundation
import Network

/// Findet den Fernseher per Bonjour, hält die TCP-Verbindung und verbindet bei Abbrüchen neu.
/// Ist das WLAN überlastet, werden Bilder verworfen statt Verzögerung aufzubauen.
final class TVConnection {
    /// Wird aufgerufen, wenn ein neues Schlüsselbild nötig ist (neue Verbindung oder verworfene Bilder).
    var onNeedKeyframe: (() -> Void)?

    private let queue = DispatchQueue(label: "tvspiegeln.net", qos: .userInteractive)
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var isReady = false
    private var stopped = false
    private var bytesInFlight = 0
    private var waitingForKeyframe = true

    private let stateLock = NSLock()
    private var _hasConnected = false
    var hasConnected: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return _hasConnected
    }

    func start() {
        queue.async { self.browse() }
    }

    func stop() {
        queue.async {
            self.stopped = true
            self.browser?.cancel()
            self.browser = nil
            self.connection?.cancel()
            self.connection = nil
            self.isReady = false
        }
    }

    // MARK: - Senden (aus beliebigen Threads)

    func sendVideo(_ data: Data, isKeyframe: Bool) {
        queue.async {
            guard self.isReady else { return }
            if !isKeyframe {
                if self.waitingForKeyframe { return }
                if self.bytesInFlight > StreamConfig.maxBytesInFlight {
                    // WLAN kommt nicht hinterher: bis zum nächsten Schlüsselbild nichts senden
                    self.waitingForKeyframe = true
                    self.onNeedKeyframe?()
                    return
                }
            } else if self.bytesInFlight > StreamConfig.maxBytesInFlight * 2 {
                // Auch ein verworfenes Schlüsselbild bedeutet: alle folgenden Bilder
                // wären kaputt -> bis zum nächsten Schlüsselbild nichts senden
                self.waitingForKeyframe = true
                self.onNeedKeyframe?()
                return
            }
            self.waitingForKeyframe = false
            self.write(data)
        }
    }

    func sendAudio(_ data: Data) {
        queue.async {
            guard self.isReady, self.bytesInFlight <= StreamConfig.maxBytesInFlight else { return }
            self.write(data)
        }
    }

    private func write(_ data: Data) {
        guard let connection else { return }
        let size = data.count
        bytesInFlight += size
        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            guard let self else { return }
            self.queue.async { self.bytesInFlight = max(0, self.bytesInFlight - size) }
        })
    }

    // MARK: - Suchen & Verbinden (auf `queue`)

    private func browse() {
        guard !stopped, browser == nil, connection == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: StreamConfig.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, self.connection == nil,
                  let first = results.sorted(by: { "\($0.endpoint)" < "\($1.endpoint)" }).first else { return }
            self.browser?.cancel()
            self.browser = nil
            self.connect(to: first.endpoint)
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.retryLater() }
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func connect(to endpoint: NWEndpoint) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        tcp.connectionTimeout = 5
        let connection = NWConnection(to: endpoint, using: NWParameters(tls: nil, tcp: tcp))

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, connection === self.connection else { return }
            switch state {
            case .ready:
                self.isReady = true
                self.bytesInFlight = 0
                self.waitingForKeyframe = true
                self.stateLock.lock(); self._hasConnected = true; self.stateLock.unlock()
                self.onNeedKeyframe?()
                self.receiveLoop(connection)
            case .waiting, .failed:
                connection.cancel()
            case .cancelled:
                self.isReady = false
                self.connection = nil
                self.retryLater()
            default:
                break
            }
        }
        self.connection = connection
        connection.start(queue: queue)
    }

    /// Erkennt, wenn der Fernseher die Verbindung schließt. Jedes Byte vom Fernseher
    /// bedeutet: „Mir fehlt ein Bild, bitte ein neues Schlüsselbild senden.“
    private func receiveLoop(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] data, _, isComplete, error in
            guard let self, connection === self.connection else { return }
            if let data, !data.isEmpty {
                self.onNeedKeyframe?()
            }
            if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receiveLoop(connection)
            }
        }
    }

    private func retryLater() {
        browser?.cancel()
        browser = nil
        guard !stopped else { return }
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.browse() }
    }
}
