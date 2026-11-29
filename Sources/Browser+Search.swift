import WebKit

/// Finding the pages that probably hold the video the user named.
extension Browser {
    /// On one website: the page itself, then its search box, then a web search limited to it.
    func findPages(for wanted: String, on start: URL) async -> [URL] {
        status = "Opening the website…"
        await load(start)
        // The site may have redirected, for example to another domain name.
        let site = webView.url ?? start
        // The address given may already be the video's own page.
        let own = LinkMatcher.matches(webView.title ?? "", wanted: wanted) ? [site] : []

        status = "Looking for “\(wanted)”…"
        var found = await results(for: wanted, site: site)

        if found.isEmpty && own.isEmpty, await submitSiteSearch(wanted) {
            status = "Searching the website…"
            found = await results(for: wanted, site: site)
        }
        let host = site.host ?? ""
        if found.isEmpty && own.isEmpty && host.contains(where: \.isLetter) {
            status = "Searching the web…"
            await load(searchAddress("site:\(host) \(wanted)"))
            found = await results(for: wanted, site: site)
        }
        return own + found.prefix(3)
    }

    /// Without a website: the best web search results.
    func searchWeb(for wanted: String) async -> [URL] {
        status = "Searching the web…"
        await load(searchAddress("\(wanted) video"))
        return Array(await results(for: wanted, site: nil).prefix(6))
    }

    private func searchAddress(_ query: String) -> URL {
        var search = URLComponents(string: "https://html.duckduckgo.com/html/")!
        search.queryItems = [URLQueryItem(name: "q", value: query)]
        return search.url!
    }

    /// Loads a page and waits (at most 10 seconds) for it to finish.
    private func load(_ url: URL) async {
        guard !Task.isCancelled else { return }
        startLoading(url)
        await waitForPage()
    }

    private func waitForPage() async {
        for _ in 0..<100 where !pageLoaded && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Tries for a few seconds, because many sites fill in their lists late.
    private func results(for wanted: String, site: URL?) async -> [URL] {
        let script = """
        return Array.from(document.querySelectorAll('a[href]'), function (a) {
            var parts = [a.innerText, a.title, a.getAttribute('aria-label')];
            a.querySelectorAll('img[alt]').forEach(function (i) { parts.push(i.alt); });
            return [String(a.href), parts.filter(Boolean).join(' ')];
        });
        """
        for _ in 0..<5 {
            guard !Task.isCancelled else { break }
            let value = try? await webView.callAsyncJavaScript(script, contentWorld: .defaultClient)
            let links = (value as? [[String]] ?? []).map { LinkMatcher.Link(href: $0[0], text: $0[1]) }
            let found = LinkMatcher.ranked(links, wanted: wanted, site: site, current: webView.url)
            if !found.isEmpty { return found }
            try? await Task.sleep(nanoseconds: 800_000_000)
        }
        return []
    }

    private func submitSiteSearch(_ wanted: String) async -> Bool {
        let script = """
        var input = document.querySelector(['search', 'q', 's', 'query', 'keyword', 'k', 'search_query']
            .map(function (n) { return 'form input[name="' + n + '"]'; })
            .concat('form input[type="search"]').join(','));
        if (!input || !input.form) return false;
        input.value = wanted;
        setTimeout(function () {
            if (input.form.requestSubmit) input.form.requestSubmit(); else input.form.submit();
        }, 50);
        return true;
        """
        guard !Task.isCancelled else { return false }
        pageLoaded = false
        let sent = try? await webView.callAsyncJavaScript(
            script, arguments: ["wanted": wanted], contentWorld: .defaultClient)
        guard sent as? Bool == true else { return false }
        await waitForPage()
        return true
    }
}
