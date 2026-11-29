import Foundation
import Network

/// Finds Cast devices over Bonjour.
public final class ChromecastBrowser {
    public static let serviceType = "_googlecast._tcp"
    private var browser: NWBrowser?

    public init() {}

    /// `onChange` is called on the main queue with the full current list.
    public func start(onChange: @escaping ([CastDevice]) -> Void) {
        stop()
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { results, _ in
            let devices = results.compactMap { result -> CastDevice? in
                guard case let .service(name, type, domain, _) = result.endpoint else { return nil }
                var txt: [String: String] = [:]
                if case let .bonjour(record) = result.metadata { txt = record.dictionary }
                return CastDevice(
                    id: "cast-" + (txt["id"] ?? name), name: txt["fn"] ?? name, model: txt["md"],
                    connection: .chromecast(.bonjour(name: name, type: type, domain: domain)))
            }
            onChange(devices)
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    public func stop() {
        browser?.cancel()
        browser = nil
    }
}
