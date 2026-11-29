import WebKit
import XCTest
@testable import VideoFinder

@MainActor
final class VideoFinderTests: XCTestCase {
    func testClassification() {
        XCTAssertEqual(VideoLink.make(from: "https://a.com/v.mp4?t=1", hint: "link")?.kind, .mp4)
        XCTAssertEqual(VideoLink.make(from: "https://a.com/master.m3u8", hint: "link")?.kind, .hls)
        XCTAssertEqual(VideoLink.make(from: "https://a.com/stream?id=2", hint: "player")?.kind, .other)
        XCTAssertEqual(VideoLink.make(from: "https://a.com/stream?id=2", hint: "hls")?.kind, .hls)
        XCTAssertNil(VideoLink.make(from: "https://a.com/seg1.ts", hint: "media"))
        XCTAssertNil(VideoLink.make(from: "https://a.com/page", hint: "link"))
        XCTAssertNil(VideoLink.make(from: "blob:https://a.com/123", hint: "player"))
        XCTAssertNil(VideoLink.make(from: "https://ads.doubleclick.net/ad.mp4", hint: "player"))
    }

    func testAdHostsMatchOnlyWholeDomains() {
        XCTAssertTrue(AdBlocker.isAd(URL(string: "https://x.popads.net/a")!))
        XCTAssertFalse(AdBlocker.isAd(URL(string: "https://notpopads.net/a")!))
    }

    func testWebsiteBox() {
        XCTAssertEqual(Browser.website(from: "example.com/v")?.absoluteString, "https://example.com/v")
        XCTAssertEqual(Browser.website(from: "http://example.com")?.absoluteString, "http://example.com")
        XCTAssertNil(Browser.website(from: "cat videos"))
        XCTAssertNil(Browser.website(from: "cats"))
        XCTAssertNil(Browser.website(from: "   "))
    }

    func testContentRulesCompile() async throws {
        let list = try await AdBlocker.compile()
        XCTAssertNotNil(list)
    }

    func testPageScanFindsVideosAndSkipsAds() async throws {
        let browser = Browser()
        let html = """
        <html><head><meta property="og:video" content="https://cdn.example.com/meta.mp4"></head><body>
        <video><source src="/clip.mp4" type="video/mp4"></video>
        <a href="https://cdn.example.com/file.webm">file</a>
        <a href="https://ads.doubleclick.net/ad.mp4">ad</a>
        <script>var cfg = {"file":"https:\\/\\/cdn.example.com\\/live\\/master.m3u8?a=1"};</script>
        </body></html>
        """
        browser.webView.loadHTMLString(html, baseURL: URL(string: "https://site.example.com/watch"))

        for _ in 0..<100 where browser.videos.count < 4 {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertEqual(Set(browser.videos.map(\.url.absoluteString)), [
            "https://site.example.com/clip.mp4",
            "https://cdn.example.com/meta.mp4",
            "https://cdn.example.com/file.webm",
            "https://cdn.example.com/live/master.m3u8?a=1",
        ])
        XCTAssertEqual(browser.videos.first?.url.lastPathComponent, "clip.mp4")
    }

    func testBestSkipsShortAdsAndPrefersSharpest() {
        func candidate(_ name: String, _ duration: Double, _ height: Double) -> Candidate {
            Candidate(link: VideoLink.make(from: "https://a.com/\(name)", hint: "link")!,
                      duration: duration, height: height)
        }
        let best = Candidate.best([
            candidate("ad.mp4", 15, 2160),
            candidate("low.mp4", 600, 360),
            candidate("high.mp4", 600, 1080),
        ])
        XCTAssertEqual(best?.link.fileName, "high.mp4")
        XCTAssertNil(Candidate.best([]))
    }

    /// Needs the sample site from Scripts/e2e.sh; skipped when it is not running.
    func testWebsiteAloneEndsInPlayingTheMainVideo() async throws {
        let site = URL(string: "http://127.0.0.1:8765/page.html")!
        guard (try? await URLSession.shared.data(from: site)) != nil else {
            throw XCTSkip("Sample site is not running")
        }
        let browser = Browser()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.addSubview(browser.webView)
        browser.webView.frame = window.bounds
        window.isHidden = false

        browser.address = site.absoluteString
        browser.go()
        for _ in 0..<250 where browser.playing == nil {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(browser.playing?.url.path, "/main/index.m3u8")
        XCTAssertEqual(browser.phase, .ready)
    }

    func testMatcherPicksTheRequestedVideoOnTheSameSite() {
        let site = URL(string: "https://www.example.com")!
        func pick(_ wanted: String, _ links: [(String, String)]) -> String? {
            LinkMatcher.ranked(links.map { LinkMatcher.Link(href: $0.0, text: $0.1) },
                               wanted: wanted, site: site, current: site).first?.absoluteString
        }
        let links = [
            ("https://ads.other.com/x", "Big Race Episode 2"),
            ("https://example.com/search?q=big+race+2", "big race episode 2"),
            ("https://example.com/e12", "Big Race Episode 12"),
            ("https://example.com/e2", "Big Race - Episode 02"),
            ("https://example.com/pasta", "Cooking pasta"),
        ]
        XCTAssertEqual(pick("big race episode 2", links), "https://example.com/e2")
        XCTAssertEqual(pick("pasta", links), "https://example.com/pasta")
        XCTAssertNil(pick("football", links))
        XCTAssertEqual(
            pick("pasta", [("https://duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fpasta", "Pasta")]),
            "https://example.com/pasta")
    }

    private func playedPath(site: String, wanted: String) async throws -> String? {
        let url = URL(string: "http://127.0.0.1:8765/\(site)")!
        guard (try? await URLSession.shared.data(from: url)) != nil else {
            throw XCTSkip("Sample site is not running")
        }
        let browser = Browser()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.addSubview(browser.webView)
        browser.webView.frame = window.bounds
        window.isHidden = false

        browser.address = url.absoluteString
        browser.wanted = wanted
        browser.go()
        for _ in 0..<450 where browser.playing == nil {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        return browser.playing?.url.path
    }

    func testNamedVideoIsFoundOnTheFrontPage() async throws {
        let path = try await playedPath(site: "index.html", wanted: "big race episode 2")
        XCTAssertEqual(path, "/main/index.m3u8")
    }

    func testNamedVideoIsFoundWithTheSiteSearch() async throws {
        let path = try await playedPath(site: "searchonly.html", wanted: "big race episode 2")
        XCTAssertEqual(path, "/main/index.m3u8")
    }

    func testWebResultsKeepSearchOrderAndSkipUnplayableServices() {
        let results = [
            ("https://www.youtube.com/watch?v=1", "Big Buck Bunny"),
            ("https://duckduckgo.com/y.js?ad=1", "Big Buck Bunny"),
            ("https://one.example/film/big-buck-bunny-full-movie", "Big Buck Bunny full movie"),
            ("https://two.example/bbb", "Big Buck Bunny"),
            ("https://two.example/bbb#top", "Big Buck Bunny"),
        ].map { LinkMatcher.Link(href: $0.0, text: $0.1) }
        let found = LinkMatcher.ranked(results, wanted: "big buck bunny", site: nil, current: nil)
        XCTAssertEqual(found.map(\.host), ["one.example", "two.example"])
    }

    func testSecondResultIsTriedWhenTheFirstHasNoVideo() async throws {
        let path = try await playedPath(site: "two.html", wanted: "cooking pasta")
        XCTAssertEqual(path, "/main/index.m3u8")
    }

    /// Uses the real internet, so it only runs when asked for.
    func testLiveSearchByNameOnly() async throws {
        guard ProcessInfo.processInfo.environment["LIVE"] == "1" else { throw XCTSkip("Set TEST_RUNNER_LIVE=1") }
        let browser = Browser()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.addSubview(browser.webView)
        browser.webView.frame = window.bounds
        window.isHidden = false

        let pages = await browser.searchWeb(for: "big buck bunny")
        print("LIVE results:", pages)
        XCTAssertFalse(pages.isEmpty)

        browser.wanted = "big buck bunny"
        browser.go()
        for _ in 0..<1200 where browser.phase == .finding {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        print("LIVE outcome:", browser.phase, browser.playing?.url.absoluteString ?? browser.status)
        XCTAssertNotNil(browser.playing)
    }

    func testBookmarksAreSavedAndRemoved() {
        let suite = "bookmark-tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = Bookmark(name: "One", page: URL(string: "https://a.com/1")!)
        let second = Bookmark(name: "Two", page: URL(string: "https://a.com/2")!)

        let store = BookmarkStore(defaults: defaults)
        store.toggle(first)
        store.toggle(second)
        XCTAssertEqual(BookmarkStore(defaults: defaults).items, [second, first])

        store.toggle(Bookmark(name: "Renamed", page: first.page))
        XCTAssertEqual(BookmarkStore(defaults: defaults).items, [second])
        store.remove(at: [0])
        XCTAssertTrue(BookmarkStore(defaults: defaults).items.isEmpty)
    }

    func testBookmarkPlaysItsVideoAgain() async throws {
        let page = URL(string: "http://127.0.0.1:8765/page.html")!
        guard (try? await URLSession.shared.data(from: page)) != nil else {
            throw XCTSkip("Sample site is not running")
        }
        let browser = Browser()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.addSubview(browser.webView)
        browser.webView.frame = window.bounds
        window.isHidden = false

        let saved = Bookmark(name: "My race", page: page)
        browser.play(saved)
        for _ in 0..<450 where browser.playing == nil {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(browser.playing?.url.path, "/main/index.m3u8")
        XCTAssertEqual(browser.source, saved)
    }
}
