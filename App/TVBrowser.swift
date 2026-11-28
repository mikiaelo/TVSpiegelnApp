import Foundation
import Network

/// Sucht im WLAN nach Fernsehern, auf denen die Empfänger-App „TV Spiegeln“ geöffnet ist.
/// (Die eigentliche Verbindung baut später die Broadcast-Extension selbst auf.)
final class TVBrowser: ObservableObject {
    static let serviceType = "_tvspiegeln._tcp"

    @Published private(set) var tvNames: [String] = []
    @Published private(set) var permissionProblem = false

    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let names = results.compactMap { result -> String? in
                if case let .service(name, _, _, _) = result.endpoint { return name }
                return nil
            }
            self?.tvNames = Array(Set(names)).sorted()
        }
        browser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.permissionProblem = false
            case .waiting, .failed: self?.permissionProblem = true
            default: break
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func restart() {
        browser?.cancel()
        browser = nil
        start()
    }
}
