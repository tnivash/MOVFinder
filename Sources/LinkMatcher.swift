import Foundation

/// Picks the links that best match the video the user asked for.
enum LinkMatcher {
    struct Link {
        let href: String
        let text: String
    }

    /// Search engines, and services whose videos cannot be played from a direct link.
    private static let skipped = [
        "duckduckgo.com", "bing.com", "google.com", "youtube.com", "youtu.be", "netflix.com",
        "primevideo.com", "disneyplus.com", "hotstar.com", "wikipedia.org", "imdb.com",
    ]

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Share of the wanted words found in `text`, or nil when it is not a match.
    static func score(_ text: String, wanted: String) -> Double? {
        let query = words(wanted)
        guard !query.isEmpty else { return nil }
        let found = words(text)
        var hits = 0
        for word in query {
            if word.allSatisfy(\.isNumber) {
                // Numbers must be exact: episode 2 is not episode 12.
                guard found.contains(where: { Int($0) == Int(word) }) else { return nil }
                hits += 1
            } else if found.contains(where: { $0 == word || (word.count >= 3 && $0.hasPrefix(word)) }) {
                hits += 1
            }
        }
        let score = Double(hits) / Double(query.count)
        return score >= 0.6 ? score : nil
    }

    static func matches(_ text: String, wanted: String) -> Bool { score(text, wanted: wanted) != nil }

    /// Best first. With a `site`, only its own links count, so adverts are never followed.
    /// Without one, the order of the search results breaks ties.
    static func ranked(_ links: [Link], wanted: String, site: URL?, current: URL?) -> [URL] {
        let home = site?.host.map(bare)
        var found: [(url: URL, score: Double, length: Int, order: Int)] = []

        for (order, link) in links.enumerated() {
            guard let raw = URL(string: link.href) else { continue }
            let url = unwrap(raw)
            guard url.scheme?.hasPrefix("http") == true, let host = url.host.map(bare),
                  !AdBlocker.isAd(url), !isSearchPage(url),
                  withoutFragment(url) != current.map(withoutFragment) else { continue }
            if let home {
                guard belongs(host, to: home) else { continue }
            } else {
                guard !skipped.contains(where: { belongs(host, to: $0) }) else { continue }
            }
            let text = link.text + " " + url.path
            guard let score = score(text, wanted: wanted) else { continue }
            // On one site, a shorter title is the closer match.
            found.append((url, score, home == nil ? 0 : Set(words(text)).count, order))
        }

        var seen = Set<String>()
        return found
            .sorted { ($1.score, $0.length, $0.order) < ($0.score, $1.length, $1.order) }
            .compactMap { seen.insert(withoutFragment($0.url)).inserted ? $0.url : nil }
    }

    private static func belongs(_ host: String, to domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }

    private static func bare(_ host: String) -> String {
        let host = host.lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static func withoutFragment(_ url: URL) -> String {
        String(url.absoluteString.prefix { $0 != "#" })
    }

    private static func isSearchPage(_ url: URL) -> Bool {
        if url.path.lowercased().contains("search") { return true }
        let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []
        return names.contains { ["q", "s", "search", "query", "k", "keyword", "search_query"].contains($0) }
    }

    /// DuckDuckGo wraps each result in a redirect address.
    private static func unwrap(_ url: URL) -> URL {
        guard url.host?.hasSuffix("duckduckgo.com") == true, ["/l", "/l/"].contains(url.path),
              let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "uddg" })?.value,
              let real = URL(string: target) else { return url }
        return real
    }
}
