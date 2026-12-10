import WebKit
import XCTest
@testable import VideoFinder

@MainActor
final class VideoFinderTests: XCTestCase {
    func testLanguageWordsDoNotCountAgainstTitle() {
        XCTAssertNotNil(LinkMatcher.score("Coolie (2025) HD", wanted: "Coolie tamil"))
        XCTAssertNil(LinkMatcher.score("Jailer", wanted: "Coolie tamil"))
    }

    func testSpellingVariantsAndTyposMatch() {
        XCTAssertNotNil(LinkMatcher.score("Vazhai (2024) Tamil", wanted: "Vaazhai"))
        XCTAssertNotNil(LinkMatcher.score("Kubera full movie", wanted: "Kuberaa"))
        XCTAssertNotNil(LinkMatcher.score("Maharaja 2024", wanted: "Maharaaja"))
        XCTAssertNotNil(LinkMatcher.score("Thug Life", wanted: "thug lyf life", minimum: 0.34))
        XCTAssertNil(LinkMatcher.score("Jailer", wanted: "Coolie"))
    }

    func testYouTubeAndTrailersAreNeverPlayed() {
        XCTAssertNil(VideoLink.make(from: "https://rr1.googlevideo.com/videoplayback.mp4", hint: "player"))
        XCTAssertNil(VideoLink.make(from: "https://www.youtube.com/watch?v=1", hint: "player"))
        XCTAssertNil(VideoLink.make(from: "https://cdn.example/coolie-trailer.mp4", hint: "player"))
        XCTAssertNotNil(VideoLink.make(from: "https://cdn.example/coolie.mp4", hint: "player"))
    }

    func testSuggestionsFilterAsYouType() {
        XCTAssertEqual(TamilSuggestions.matching(""), TamilSuggestions.all)
        XCTAssertEqual(TamilSuggestions.matching("coo"), ["Coolie"])
        XCTAssertTrue(TamilSuggestions.matching("Coolie").isEmpty)
        XCTAssertTrue(TamilSuggestions.matching("zzzz").isEmpty)
    }

    func testDownloadSavesAFileAndRefusesPlaylists() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let movie = folder.appendingPathComponent("a.mp4")
        try Data(repeating: 7, count: 3_000_000).write(to: movie)
        let playlist = folder.appendingPathComponent("b.mp4")
        try Data("#EXTM3U\n#EXTINF:5,\nx.ts\n".utf8).write(to: playlist)
        let tiny = folder.appendingPathComponent("c.mp4")
        try Data(repeating: 1, count: 1000).write(to: tiny)

        func run(_ file: URL, title: String) async -> Downloader.State {
            let downloader = Downloader()
            downloader.start(VideoLink(url: file, kind: .mp4, fromPlayer: true), title: title, access: SiteAccess())
            for _ in 0..<100 where downloader.isBusy { try? await Task.sleep(nanoseconds: 100_000_000) }
            return downloader.state
        }
        let title = "Test movie \(UUID().uuidString.prefix(6)) /: bad"
        guard case .done(let name) = await run(movie, title: title) else { return XCTFail("not saved") }
        XCTAssertTrue(name.hasPrefix("Test movie") && name.hasSuffix(".mp4") && !name.contains("/"))
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: false)
        let saved = documents.appendingPathComponent(name)
        XCTAssertEqual(try Data(contentsOf: saved).count, 3_000_000)
        try? FileManager.default.removeItem(at: saved)

        guard case .failed(let message) = await run(playlist, title: "Playlist") else { return XCTFail("saved a playlist") }
        XCTAssertTrue(message.contains("stream"))
        guard case .failed(let small) = await run(tiny, title: "Tiny") else { return XCTFail("tiny not flagged") }
        XCTAssertTrue(small.contains("short clip"))
        try? FileManager.default.removeItem(at: documents.appendingPathComponent("Tiny.mp4"))
        try? FileManager.default.removeItem(at: folder)
    }

    func testDownloadFileEndingIsAVideoType() {
        func ext(_ s: String) -> String { Downloader.fileExtension(for: VideoLink(url: URL(string: s)!, kind: .other, fromPlayer: true)) }
        XCTAssertEqual(ext("https://a.com/x.MKV"), "mkv")
        XCTAssertEqual(ext("https://a.com/get.php"), "mp4")
        XCTAssertEqual(ext("https://a.com/stream"), "mp4")
    }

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

        let pages = await PageFinder(rules: nil).searchWeb(for: "big buck bunny")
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

    func testMediaItemTellsTheTVTheFormat() {
        let hls = VideoLink.make(from: "https://a.com/stream?id=1", hint: "hls")!
        XCTAssertEqual(hls.mediaItem(title: "A").mimeType, "application/x-mpegURL")
        let mp4 = VideoLink.make(from: "https://a.com/v.mp4", hint: "link")!
        XCTAssertEqual(mp4.mediaItem(title: nil).mimeType, "video/mp4")
    }

    /// Casts to a simulated TV started by Scripts/e2e.sh.
    private func cast(to device: CastDevice) async throws {
        let tv = TVController()
        tv.select(device)
        let link = VideoLink.make(from: "http://127.0.0.1:8765/main/index.m3u8", hint: "link")!
        await tv.send(id: link.id, title: "Race", sources: [CastSource(link: link)])
        XCTAssertFalse(tv.isRelaying)
        XCTAssertNil(tv.error)
        for _ in 0..<50 where tv.status.state != .playing {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(tv.status.state, .playing)
        tv.togglePlayPause()
        for _ in 0..<50 where tv.status.state != .paused {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(tv.status.state, .paused)
        for level in [0.4, 0, 0.4] {
            if level == 0 || tv.status.volume == 0 { tv.toggleMute() } else { tv.setVolume(level) }
            // Wait for the TV itself to report it, not just the slider.
            try await Task.sleep(nanoseconds: 2_200_000_000)
            XCTAssertEqual(tv.status.volume ?? -1, level, accuracy: 0.01)
        }
        tv.stop()
        XCTAssertNil(tv.selected)
    }

    func testCastToSimulatedChromecast() async throws {
        guard (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8765/page.html")!)) != nil else {
            throw XCTSkip("Sample site is not running")
        }
        try await cast(to: CastDevice(id: "c", name: "Cast",
                                      connection: .chromecast(.hostPort(host: "127.0.0.1", port: 18009))))
    }

    func testCastToSimulatedDLNATV() async throws {
        guard let device = try? await DeviceDescription.fetch(
            URL(string: "http://127.0.0.1:49152/description.xml")!) else {
            throw XCTSkip("Simulated TV is not running")
        }
        try await cast(to: device)
    }

    func testSearchSettingsAreSavedAndScoped() {
        let suite = "search-settings-tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = SearchSettings(defaults: defaults)
        XCTAssertEqual(settings.summary, "Searching everywhere")
        XCTAssertTrue(settings.add("www.one.example"))
        XCTAssertTrue(settings.add("https://two.example/videos"))
        XCTAssertTrue(settings.add("www.one.example"))
        XCTAssertFalse(settings.add("not a website"))
        XCTAssertEqual(settings.sites.map(\.name), ["one.example", "two.example/videos"])

        settings.setOn(false, for: settings.sites[0])
        settings.scope = .sitesOnly
        let reopened = SearchSettings(defaults: defaults)
        XCTAssertEqual(reopened.activeSites.map(\.host), ["two.example"])
        XCTAssertFalse(reopened.searchesWholeWeb)

        reopened.scope = .everywhere
        XCTAssertTrue(reopened.activeSites.isEmpty)
        XCTAssertTrue(reopened.searchesWholeWeb)
    }

    private func searchMySites(_ pages: [String]) async throws -> Browser {
        guard (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8765/page.html")!)) != nil else {
            throw XCTSkip("Sample site is not running")
        }
        let browser = Browser()
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.addSubview(browser.webView)
        browser.webView.frame = window.bounds
        window.isHidden = false

        browser.searchSites = pages.map { URL(string: "http://127.0.0.1:8765/\($0)")! }
        browser.searchesWholeWeb = false
        browser.wanted = "big race episode 2"
        browser.go()
        for _ in 0..<600 where browser.phase == .finding {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        return browser
    }

    func testNameOnlySearchGoesThroughMyWebsitesInOrder() async throws {
        let browser = try await searchMySites(["wrong.html", "index.html"])
        XCTAssertEqual(browser.playing?.url.path, "/main/index.m3u8")
    }

    func testMyWebsitesOnlyStopsWithoutSearchingTheWeb() async throws {
        let browser = try await searchMySites(["wrong.html"])
        XCTAssertEqual(browser.phase, .failed)
        XCTAssertTrue(browser.status.hasSuffix("Only your websites were searched."))
    }

    func testListShowsOnlyFullHDVideosWhenThereAreAny() {
        func candidate(_ name: String, _ duration: Double, _ height: Double) -> Candidate {
            Candidate(link: VideoLink.make(from: "https://a.com/\(name).mp4", hint: "link")!,
                      duration: duration, height: height)
        }
        let all = [candidate("ad", 15, 1080), candidate("low", 600, 360),
                   candidate("hd", 600, 720), candidate("full", 600, 1080)]
        XCTAssertEqual(Candidate.worthShowing(all).map(\.height), [1080, 720])
        XCTAssertEqual(Candidate.worthShowing([all[0], all[1]]).map(\.height), [360])
        XCTAssertEqual(Candidate.quality(of: CGSize(width: 1920, height: 800)), 1080)
        XCTAssertEqual(Candidate.quality(of: CGSize(width: 720, height: 1280)), 720)
        XCTAssertEqual(Candidate.quality(of: CGSize(width: 640, height: 360)), 360)
    }

    func testOnlyVideosThatReallyPlayPassTheCheck() async throws {
        let base = "http://127.0.0.1:8765/"
        guard (try? await URLSession.shared.data(from: URL(string: base + "page.html")!)) != nil else {
            throw XCTSkip("Sample site is not running")
        }
        func check(_ path: String) async -> Candidate? {
            await Candidate.probe(VideoLink.make(from: base + path, hint: "link")!, options: [:])
        }
        let good = await check("main/index.m3u8")
        XCTAssertEqual(good?.height, 360)
        XCTAssertEqual(good?.duration ?? 0, 90, accuracy: 1)
        let sharp = await check("hd/index.m3u8")
        XCTAssertEqual(sharp?.height, 720)
        let broken = await check("broken/index.m3u8")
        XCTAssertNil(broken)
        let missing = await check("nothing.mp4")
        XCTAssertNil(missing)
    }

    func testHDIsPreferredOverAnEarlierLowQualityResult() async throws {
        let path = try await playedPath(site: "quality.html", wanted: "nature film")
        XCTAssertEqual(path, "/hd/index.m3u8")
    }

    func testALinkTypedAsTheMovieNameIsOpened() async throws {
        let browser = Browser()
        browser.wanted = "https://a.example/film.mp4"
        browser.go()
        XCTAssertEqual(browser.playing?.url.absoluteString, "https://a.example/film.mp4")
        browser.wanted = "Mr.Robot"
        browser.address = ""
        browser.go()
        XCTAssertNil(browser.playing)
        XCTAssertEqual(browser.phase, .finding)
        browser.home()
    }

    func testPlaylistAddressesAreSentThroughTheRelay() {
        let playlist = """
        #EXTM3U
        #EXT-X-KEY:METHOD=AES-128,URI="key.bin",IV=0x1
        #EXTINF:5,
        seg0.ts
        https://other.example/seg1.ts
        """
        var seen: [String] = []
        let result = Relay.rewrite(playlist, base: URL(string: "https://a.example/v/index.m3u8")!) {
            seen.append($0.absoluteString)
            return URL(string: "http://phone/\(seen.count)")
        }
        XCTAssertEqual(seen, ["https://a.example/v/key.bin", "https://a.example/v/seg0.ts",
                              "https://other.example/seg1.ts"])
        XCTAssertTrue(result.contains("URI=\"http://phone/1\",IV=0x1"))
        XCTAssertTrue(result.hasSuffix("http://phone/2\nhttp://phone/3"))
    }

    func testCookiesOnlyGoToTheirOwnWebsite() {
        let cookie = HTTPCookie(properties: [.name: "id", .value: "1", .domain: ".a.example", .path: "/"])!
        let access = SiteAccess(cookies: [cookie])
        func sent(_ url: String) -> String? {
            access.request(for: URL(string: url)!).value(forHTTPHeaderField: "Cookie")
        }
        XCTAssertEqual(sent("https://video.a.example/x"), "id=1")
        XCTAssertNil(sent("https://nota.example/x"))
        XCTAssertNil(sent("https://b.example/x"))
    }

    func testTVGetsTheMP4CopyFirstAndNeverAnAdvert() {
        func candidate(_ name: String, _ duration: Double, _ height: Double) -> Candidate {
            Candidate(link: VideoLink.make(from: "https://a.com/\(name)", hint: "link")!,
                      duration: duration, height: height)
        }
        let all = [candidate("a.m3u8", 600, 1080), candidate("b.mp4", 600, 1080),
                   candidate("ad.mp4", 15, 1080), candidate("small.mp4", 600, 360)]
        XCTAssertEqual(CastSource.ordered(all[0].link, among: all).map(\.fileName),
                       ["b.mp4", "a.m3u8", "small.mp4"])
        XCTAssertEqual(CastSource.ordered(all[1].link, among: all).first?.fileName, "b.mp4")
    }

    private let protected = "http://127.0.0.1:8766/main/index.m3u8"
    private let access = SiteAccess(referer: URL(string: "http://127.0.0.1:8765/page.html"))

    private func requireProtectedSite() async throws {
        guard (try? await URLSession.shared.data(from: URL(string: protected)!)) != nil else {
            throw XCTSkip("Sample site is not running")
        }
    }

    func testRelayFetchesWithTheSitesHeaders() async throws {
        try await requireProtectedSite()
        func get(_ url: URL, range: String? = nil) async throws -> (Data, HTTPURLResponse) {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            if let range { request.setValue(range, forHTTPHeaderField: "Range") }
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, response as! HTTPURLResponse)
        }
        let refused = try await get(URL(string: protected)!)
        XCTAssertEqual(refused.1.statusCode, 403)

        let relay = Relay()
        try await relay.start(host: "127.0.0.1")
        defer { relay.stop() }
        let address = try XCTUnwrap(relay.publish(URL(string: protected)!, access: access, isPlaylist: true))
        let (list, listResponse) = try await get(address)
        XCTAssertEqual(listResponse.statusCode, 200)
        XCTAssertEqual(listResponse.value(forHTTPHeaderField: "Access-Control-Allow-Origin"), "*")

        let segmentLine = String(decoding: list, as: UTF8.self)
            .components(separatedBy: "\n").first { $0.hasPrefix("http") }
        let segment = try XCTUnwrap(segmentLine.flatMap { URL(string: $0) })
        XCTAssertEqual(segment.port, address.port)
        let (whole, wholeResponse) = try await get(segment)
        XCTAssertEqual(wholeResponse.statusCode, 200)
        XCTAssertEqual(wholeResponse.value(forHTTPHeaderField: "Content-Type"), "video/mp2t")
        var direct = access.request(for: URL(string: "http://127.0.0.1:8766/main/index0.ts")!)
        direct.cachePolicy = .reloadIgnoringLocalCacheData
        let original = try await URLSession.shared.data(for: direct).0
        XCTAssertEqual(whole, original)

        let (part, partResponse) = try await get(segment, range: "bytes=10-109")
        XCTAssertEqual(partResponse.statusCode, 206)
        XCTAssertEqual(part, original.subdata(in: 10..<110))

        let guessed = URL(string: "http://127.0.0.1:\(address.port!)/r/wrong/1/media.m3u8")!
        let guess = try await get(guessed)
        XCTAssertEqual(guess.1.statusCode, 404)
    }

    private func fakeChromecast() -> CastDevice {
        CastDevice(id: "c", name: "Cast", connection: .chromecast(.hostPort(host: "127.0.0.1", port: 18009)))
    }

    func testBlockedVideoReachesTheTVThroughThePhone() async throws {
        try await requireProtectedSite()
        let tv = TVController(relayHost: "127.0.0.1")
        tv.select(fakeChromecast())
        let link = VideoLink.make(from: protected, hint: "link")!
        // Closing the player cancels the screen's task; casting must carry on.
        let screen = Task { await tv.send(id: link.id, title: "Race", sources: [CastSource(link: link, access: access)]) }
        try await Task.sleep(nanoseconds: 50_000_000)
        screen.cancel()
        await screen.value
        XCTAssertNil(tv.error)
        XCTAssertTrue(tv.isRelaying)
        XCTAssertEqual(tv.status.state, .playing)

        // Opening the player again must leave the film where it is.
        try await Task.sleep(nanoseconds: 2_500_000_000)
        await tv.send(id: link.id, title: "Race", sources: [CastSource(link: link, access: access)])
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertGreaterThan(tv.status.position, 2)
        tv.stop()
        XCTAssertFalse(tv.isRelaying)
    }

    func testAVideoNothingCanPlayEndsWithAClearMessage() async throws {
        try await requireProtectedSite()
        let tv = TVController(relayHost: "127.0.0.1")
        tv.select(fakeChromecast())
        let link = VideoLink.make(from: "http://127.0.0.1:8765/nothing.mp4", hint: "link")!
        await tv.send(id: link.id, title: "Gone", sources: [CastSource(link: link)])
        XCTAssertEqual(tv.status.state, .failed)
        XCTAssertNotNil(tv.error)
        XCTAssertNil(tv.progress)
        XCTAssertFalse(tv.isRelaying)
        tv.stop()
    }
}
