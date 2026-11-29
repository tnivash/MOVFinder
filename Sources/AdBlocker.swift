import Foundation
import WebKit

enum AdBlocker {
    static let domains = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adservice.google.com",
        "google-analytics.com", "googletagmanager.com", "googletagservices.com", "imasdk.googleapis.com",
        "amazon-adsystem.com", "adnxs.com", "adsrvr.org", "adform.net", "rubiconproject.com",
        "pubmatic.com", "openx.net", "criteo.com", "criteo.net", "casalemedia.com", "smartadserver.com",
        "taboola.com", "outbrain.com", "mgid.com", "revcontent.com", "popads.net", "popcash.net",
        "propellerads.com", "propellerclick.com", "onclickads.net", "adsterra.com", "exoclick.com",
        "exosrv.com", "magsrv.com", "juicyads.com", "trafficjunky.net", "trafficstars.com",
        "hilltopads.net", "clickadu.com", "adcash.com", "a-ads.com", "yandexadexchange.net",
        "moatads.com", "scorecardresearch.com", "quantserve.com", "hotjar.com", "teads.tv",
        "spotxchange.com", "springserve.com", "innovid.com", "serving-sys.com", "2mdn.net",
    ]

    static func isAd(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// WebKit content blocker rules: drop ad requests and hide common ad boxes.
    static var rulesJSON: String {
        var rules: [[String: Any]] = domains.map { domain in
            let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
            return [
                "trigger": ["url-filter": "^https?://([^/]*\\.)?\(escaped)[:/]"],
                "action": ["type": "block"],
            ]
        }
        rules.append([
            "trigger": ["url-filter": ".*"],
            "action": [
                "type": "css-display-none",
                "selector": "ins.adsbygoogle, [id^='google_ads'], [id^='div-gpt-ad'], .ad-banner, .ad-container, .adsbox, .advertisement, iframe[src*='doubleclick']",
            ],
        ])
        let data = try! JSONSerialization.data(withJSONObject: rules)
        return String(decoding: data, as: UTF8.self)
    }

    @MainActor
    static func compile() async throws -> WKContentRuleList? {
        try await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "adblock", encodedContentRuleList: rulesJSON)
    }
}
