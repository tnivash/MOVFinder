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
        "dailymotion.com", "vimeo.com", "facebook.com", "instagram.com", "tiktok.com",
        "twitter.com", "x.com", "reddit.com", "youtube-nocookie.com", "googlevideo.com",
    ]

    /// Trailers, teasers and promos are never the movie.
    static func isTrailer(_ url: URL) -> Bool {
        let text = url.absoluteString.lowercased()
        return ["trailer", "teaser", "promo"].contains { text.contains($0) }
    }

    /// YouTube and similar sites hold trailers and clips, not the movie, so they are never played.
    static func isVideoSharingSite(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return ["youtube.com", "youtu.be", "youtube-nocookie.com", "googlevideo.com", "ytimg.com"]
            .contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static let filler: Set<String> = [
        "tamil", "hindi", "telugu", "malayalam", "kannada", "english", "dubbed", "movie", "film",
        "full", "hd", "watch", "online", "free", "video",
    ]

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Spelling-insensitive form: Tamil titles are written many ways (Vaazhai, Vazhai; Kuberaa, Kubera).
    static func simplified(_ word: String) -> String {
        var out = word.lowercased()
        for (from, to) in [("zh", "l"), ("th", "t"), ("dh", "d"), ("kh", "k"), ("ph", "p"), ("w", "v"), ("y", "i"), ("ee", "i"), ("oo", "u")] {
            out = out.replacingOccurrences(of: from, with: to)
        }
        var result = ""
        for character in out where character != result.last { result.append(character) }  // aa -> a, ll -> l
        return result
    }

    /// True when two simplified words are equal, or one typo apart in a longer word.
    private static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard min(a.count, b.count) >= 5, abs(a.count - b.count) <= 1 else { return false }
        let x = Array(a), y = Array(b)
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var row = [i]
            for j in 1...y.count {
                row.append(min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)))
            }
            previous = row
        }
        return previous[y.count] <= 1
    }

    /// Share of the wanted words found in `text`, or nil when it is not a match.
    /// `minimum` is how much of the name must be there: 0.6 normally, lower for a second look.
    static func score(_ text: String, wanted: String, minimum: Double = 0.6) -> Double? {
        // Language and "full movie" words help the web search but are not part of the title.
        let query = words(wanted).filter { !filler.contains($0) }
        guard !query.isEmpty else { return nil }
        let found = words(text)
        let foundSimple = found.map(simplified)
        var hits = 0
        for word in query {
            if word.allSatisfy(\.isNumber) {
                // Numbers must be exact: episode 2 is not episode 12.
                guard found.contains(where: { Int($0) == Int(word) }) else { return nil }
                hits += 1
                continue
            }
            let simple = simplified(word)
            let matched = found.contains { $0 == word || (word.count >= 3 && $0.hasPrefix(word)) }
                || foundSimple.contains { similar($0, simple) || (simple.count >= 3 && $0.hasPrefix(simple)) }
            if matched { hits += 1 }
        }
        let score = Double(hits) / Double(query.count)
        return score >= minimum ? score : nil
    }

    static func matches(_ text: String, wanted: String, minimum: Double = 0.6) -> Bool {
        score(text, wanted: wanted, minimum: minimum) != nil
    }

    /// Best first. With a `site`, only its own links count, so adverts are never followed.
    /// Without one, the order of the search results breaks ties.
    static func ranked(_ links: [Link], wanted: String, site: URL?, current: URL?) -> [URL] {
        // A strict look first; if nothing fits, accept a partial name.
        let strict = ranked(links, wanted: wanted, site: site, current: current, minimum: 0.6)
        return strict.isEmpty ? ranked(links, wanted: wanted, site: site, current: current, minimum: 0.34) : strict
    }

    private static func ranked(_ links: [Link], wanted: String, site: URL?, current: URL?, minimum: Double) -> [URL] {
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
            guard let score = score(text, wanted: wanted, minimum: minimum) else { continue }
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
