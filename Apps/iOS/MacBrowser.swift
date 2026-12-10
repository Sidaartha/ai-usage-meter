import Foundation
import Network

struct DiscoveredMac: Identifiable, Equatable {
    var name: String
    var baseURL: String
    var id: String { baseURL }
}

final class MacBrowser: ObservableObject {
    @Published var hosts: [DiscoveredMac] = []
    @Published var stateDescription = "Searching for your Mac"

    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: "_aiusage._tcp", domain: nil), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let hosts = results.compactMap { Self.mac(from: $0) }
            DispatchQueue.main.async { self?.hosts = hosts }
        }
        browser.stateUpdateHandler = { [weak self] state in
            let text: String
            switch state {
            case .ready:
                text = "Searching for your Mac"
            case .waiting:
                text = "Allow Local Network for AI Usage"
            case .failed:
                text = "Bonjour failed"
            case .cancelled:
                text = "Stopped"
            case .setup:
                text = "Starting"
            @unknown default:
                text = "Searching for your Mac"
            }
            DispatchQueue.main.async { self?.stateDescription = text }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private static func mac(from result: NWBrowser.Result) -> DiscoveredMac? {
        var host: String?
        var port = 8787
        if case .bonjour(let txt) = result.metadata {
            let record = txt.dictionary
            host = record["host"]
            if let raw = record["port"], let value = Int(raw), (1...65535).contains(value) {
                port = value
            }
        }
        if host == nil, case let .service(name, _, _, _) = result.endpoint {
            host = name.hasSuffix(".local") ? name : name + ".local"
        }
        guard let host, !host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        guard let base = components.string else { return nil }
        return DiscoveredMac(name: host, baseURL: base)
    }
}
