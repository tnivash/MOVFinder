import WebKit

/// A hidden web page of its own that looks for the pages holding a video. Several run at once,
/// one for each website and one for the web search, so the search is as fast as the slowest one.
@MainActor
final class PageFinder: NSObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    private var pageLoaded = false
    /// Shows what is happening; left empty when many finders run together.
    var report: (String) -> Void = { _ in }

    init(rules: WKContentRuleList?) {
        let config = WKWebViewConfiguration()
        // Searching never needs sound or video, only the page's links.
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.websiteDataStore = .nonPersistent()
        if let rules { config.userContentController.add(rules) }
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    // MARK: Finding

    /// On one website: the page itself, then its search box, then a web search limited to it.
    func findPages(for wanted: String, on start: URL) async -> [URL] {
        report("Opening the website…")
        await load(start)
        // The site may have redirected, for example to another domain name.
        let site = webView.url ?? start
        // The address given may already be the video's own page.
        let own = LinkMatcher.matches(webView.title ?? "", wanted: wanted) ? [site] : []

        report("Looking for “\(wanted)”…")
        var found = await results(for: wanted, site: site)

        if found.isEmpty && own.isEmpty, await submitSiteSearch(wanted) {
            report("Searching the website…")
            found = await results(for: wanted, site: site)
        }
        let host = site.host ?? ""
        if found.isEmpty && own.isEmpty && host.contains(where: \.isLetter) {
            report("Searching the web…")
            await load(Self.searchAddress("site:\(host) \(wanted)"))
            found = await results(for: wanted, site: site)
        }
        return own + found.prefix(3)
    }

    /// Without a website: the best web search results.
    func searchWeb(for wanted: String) async -> [URL] {
        report("Searching the web…")
        await load(Self.searchAddress("\(wanted) video -site:youtube.com -site:youtu.be"))
        return Array(await results(for: wanted, site: nil).prefix(6))
    }

    private static func searchAddress(_ query: String) -> URL {
        var search = URLComponents(string: "https://html.duckduckgo.com/html/")!
        search.queryItems = [URLQueryItem(name: "q", value: query)]
        return search.url!
    }

    /// Loads a page and waits (at most 10 seconds) for it to finish.
    private func load(_ url: URL) async {
        guard !Task.isCancelled else { return }
        pageLoaded = false
        webView.load(URLRequest(url: url))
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

    // MARK: Navigation

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased(),
              ["http", "https", "about", "blob", "data"].contains(scheme), !AdBlocker.isAd(url) else { return .cancel }
        // A finished page jumping to another site is an ad redirect.
        if action.targetFrame?.isMainFrame == true && pageLoaded && action.navigationType == .other
            && scheme.hasPrefix("http") && url.host != webView.url?.host {
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { pageLoaded = true }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let code = (error as NSError).code
        if code != NSURLErrorCancelled && code != 102 { pageLoaded = true }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
}
