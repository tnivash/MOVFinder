import AVFoundation
import SwiftUI
import WebKit

/// Drives a web page the user never sees, and reports the video found on it.
@MainActor
final class Browser: NSObject, ObservableObject {
    enum Phase {
        case idle     // start screen
        case finding  // searching in the background
        case ready    // a video was found and played
        case failed   // nothing playable was found
    }

    @Published var phase = Phase.idle
    /// The video in the full screen player, if open.
    @Published var playing: VideoLink?
    @Published private(set) var lastPlayed: VideoLink?
    @Published private(set) var videos: [VideoLink] = []
    /// Name of the video to look for. May be empty when a website is given.
    @Published var wanted = ""
    /// Website to look on. May be empty when a name is given.
    @Published var address = ""
    @Published var status = ""
    /// Where the current video came from, ready to be bookmarked.
    @Published private(set) var source: Bookmark?

    let webView: WKWebView
    var pageLoaded = false
    var pageError: String?
    private var rulesTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var probes: [String: Task<Void, Never>] = [:]
    private var candidates: [String: Candidate] = [:]
    private var failed: Set<String> = []
    private var savedName: Bookmark?

    /// Seconds to wait for a video on one page before trying the next.
    private let patience = 15.0

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        // Lets the page start its player without a tap, so the address shows up.
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        // Nothing (cookies, history, cache) is kept after the app closes.
        config.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        let controller = webView.configuration.userContentController
        if let file = Bundle.main.url(forResource: "sniffer", withExtension: "js"),
           let source = try? String(contentsOf: file, encoding: .utf8) {
            controller.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        controller.add(WeakHandler(self), name: "video")
        webView.navigationDelegate = self
        webView.uiDelegate = self

        rulesTask = Task { [weak self] in
            // If the rules cannot be built, the host check on navigation still applies.
            if let list = try? await AdBlocker.compile() {
                self?.webView.configuration.userContentController.add(list)
            }
        }
    }

    /// Turns typed text into a web address, or nil when it is not one.
    static func website(from input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return URL(string: text) }
        guard let url = URL(string: "https://" + text),
              let host = url.host, host.contains("."), !host.hasSuffix(".") else { return nil }
        return url
    }

    /// One call does everything: search, find, play.
    func go() {
        var name = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let site = Self.website(from: typed)
        // Words in the website box are part of the name.
        if site == nil && !typed.isEmpty { name = "\(name) \(typed)".trimmingCharacters(in: .whitespaces) }
        guard site != nil || !name.isEmpty else { return }

        reset()
        videos = []
        lastPlayed = nil
        source = nil
        webView.stopLoading()

        if let site, let direct = VideoLink.make(from: site.absoluteString, hint: "link") {
            add(direct)
            source = Bookmark(name: name.isEmpty ? direct.fileName : name, page: site)
            play(direct)
            return
        }

        phase = .finding
        status = "Searching…"
        searchTask = Task {
            await rulesTask?.value  // never load a page before ads are blocked
            await webView.setAllMediaPlaybackSuspended(false)
            guard !Task.isCancelled else { return }

            let pages: [URL]
            if name.isEmpty {
                pages = site.map { [$0] } ?? []
            } else if let site {
                pages = await findPages(for: name, on: site)
            } else {
                pages = await searchWeb(for: name)
            }

            for (index, page) in pages.enumerated() {
                guard !Task.isCancelled else { return }
                status = pages.count > 1 ? "Checking result \(index + 1) of \(pages.count)…" : "Getting the video…"
                forgetVideos()
                startLoading(page)
                if let found = await waitForVideo() {
                    let title = [name, webView.title ?? "", page.host ?? ""].first { !$0.isEmpty }
                    source = savedName?.page == page
                        ? savedName : Bookmark(name: title ?? found.link.fileName, page: page)
                    play(found.link)
                    return
                }
            }
            guard !Task.isCancelled else { return }
            status = pageError ?? (name.isEmpty
                ? "No playable video on that page."
                : "Could not find a playable video for “\(name)”.")
            phase = .failed
            webView.loadHTMLString("", baseURL: nil)
        }
    }

    func home() {
        reset()
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
        videos = []
        lastPlayed = nil
        source = nil
        wanted = ""
        address = ""
        phase = .idle
    }

    func play(_ bookmark: Bookmark) {
        wanted = ""
        address = bookmark.page.absoluteString
        go()
        // Keep the saved name, also if the page is bookmarked again.
        savedName = bookmark
        if source != nil { source = bookmark }  // a direct video file plays at once
    }

    func play(_ link: VideoLink) {
        notePlaying(link)
        Task { await webView.setAllMediaPlaybackSuspended(true) }
    }

    private func notePlaying(_ link: VideoLink) {
        lastPlayed = link
        phase = .ready
        playing = link
    }

    /// The server refused a video: move on to the next best one.
    func playbackFailed(_ link: VideoLink) {
        failed.insert(link.id)
        if let next = Candidate.best(usableCandidates()) { play(next.link) }
    }

    private func reset() {
        searchTask?.cancel()
        forgetVideos()
        failed = []
        pageError = nil
        playing = nil
    }

    private func forgetVideos() {
        probes.values.forEach { $0.cancel() }
        probes = [:]
        candidates = [:]
        videos = []
    }

    private func usableCandidates() -> [Candidate] {
        videos.compactMap { failed.contains($0.id) ? nil : candidates[$0.id] }
    }

    func startLoading(_ url: URL) {
        pageLoaded = false
        pageError = nil
        webView.load(URLRequest(url: url))
    }

    /// Watches the links the page reveals and returns the best playable one.
    private func waitForVideo() async -> Candidate? {
        let start = Date()
        var firstFound: Date?
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { break }
            probeNewVideos()
            if let best = Candidate.best(usableCandidates()) {
                let found = firstFound ?? Date()
                firstFound = found
                // A long video is the real one. A short one may be an ad, so wait for more.
                if Date().timeIntervalSince(found) >= (best.isLong ? 2 : 8) { return best }
            } else if pageError != nil || Date().timeIntervalSince(start) >= patience {
                return nil
            }
        }
        return nil
    }

    private func probeNewVideos() {
        for link in videos where link.kind.isPlayable && probes[link.id] == nil {
            probes[link.id] = Task { [weak self] in
                guard let self else { return }
                let options = await self.assetOptions(for: link)
                let result = await Candidate.probe(link, options: options)
                if !Task.isCancelled { self.candidates[link.id] = result }
            }
        }
    }

    /// Sends the same cookies, browser name and referring page the website would.
    func assetOptions(for link: VideoLink) async -> [String: Any] {
        var options: [String: Any] = [
            AVURLAssetHTTPCookiesKey: await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        ]
        if let agent = try? await webView.evaluateJavaScript("navigator.userAgent") as? String {
            options[AVURLAssetHTTPUserAgentKey] = agent
        }
        if let referer = link.referer {
            // Not a public constant; many video servers refuse requests without it.
            options["AVURLAssetHTTPHeaderFieldsKey"] = ["Referer": referer.absoluteString]
        }
        return options
    }

    func add(_ link: VideoLink) {
        if let index = videos.firstIndex(where: { $0.url == link.url }) {
            guard link.fromPlayer, !videos[index].fromPlayer else { return }
            videos[index].fromPlayer = true
        } else {
            guard videos.count < 100 else { return }
            videos.append(link)
        }
        videos.sort { $0.rank < $1.rank }
    }
}

extension Browser: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: String],
              let url = body["url"], let hint = body["hint"],
              var link = VideoLink.make(from: url, hint: hint) else { return }
        let frame = message.frameInfo.request.url
        link.referer = frame?.scheme?.hasPrefix("http") == true ? frame : webView.url
        add(link)
    }
}

extension Browser: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
        // Blocks jumps to the App Store and other apps.
        guard ["http", "https", "about", "blob", "data"].contains(scheme) else { return .cancel }
        if AdBlocker.isAd(url) { return .cancel }
        // A finished page jumping to another site is an ad redirect.
        if action.targetFrame?.isMainFrame == true && pageLoaded && action.navigationType == .other
            && scheme.hasPrefix("http") && url.host != webView.url?.host {
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        videos = []
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageLoaded = true
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let code = (error as NSError).code
        // -999: superseded load. 102: stopped by our own policy.
        if code != NSURLErrorCancelled && code != 102 {
            pageError = error.localizedDescription
            pageLoaded = true
        }
    }

    /// Popups never open.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil
    }
}

/// WKUserContentController keeps handlers alive forever; this avoids that.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: Browser?
    init(_ target: Browser) { self.target = target }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

struct WebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
