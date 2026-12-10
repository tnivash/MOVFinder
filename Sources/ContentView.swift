import SwiftUI

struct ContentView: View {
    @StateObject private var browser = Browser()
    @StateObject private var bookmarks = BookmarkStore()
    @StateObject private var tv = TVController()
    @StateObject private var settings = SearchSettings()
    @StateObject private var posters = PosterStore()
    @StateObject private var downloader = Downloader()
    @State private var showSettings = false
    @State private var showVideos = false
    @State private var showBookmarks = false
    @State private var showTVs = false
    @State private var copiedLink: String?
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            // The web page works behind this screen and is never shown.
            WebView(webView: browser.webView)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            ZStack {
                CinemaBackground()
                switch browser.phase {
                case .idle: start
                case .finding: finding
                case .ready: ready
                case .failed: failed
                }
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: Binding(
            get: { browser.playing != nil },
            set: { if !$0 { browser.playing = nil } })
        ) {
            if let video = browser.playing {
                PlayerView(video: video, browser: browser, bookmarks: bookmarks, tv: tv) {
                    browser.playbackFailed(video)
                }
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
            }
        }
        .sheet(isPresented: $showVideos) {
            VideoListView(browser: browser, bookmarks: bookmarks, tv: tv)
        }
        .sheet(isPresented: $showSettings) {
            SearchSettingsView(settings: settings)
        }
        .sheet(isPresented: $showBookmarks) {
            BookmarkListView(bookmarks: bookmarks) { browser.play($0) }
        }
        .sheet(isPresented: $showTVs) {
            TVListView(tv: tv)
        }
        // A TV picked outside the player starts the movie that was just found.
        .onChange(of: tv.selected?.id) { _, device in
            guard device != nil, browser.playing == nil, !showVideos, browser.phase == .ready,
                  let video = browser.lastPlayed else { return }
            Task {
                await tv.send(id: video.id, title: browser.source?.name ?? video.fileName,
                              sources: await browser.castSources(for: video))
            }
        }
        // videofinder://open?video=name&url=https://... for Shortcuts.
        .onOpenURL { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
            showVideos = false
            showBookmarks = false
            showSettings = false
            showTVs = false
            open(value("url"), video: value("video"))
        }
        #if DEBUG
        .task {
            let defaults = UserDefaults.standard
            if defaults.bool(forKey: "showSettings") { showSettings = true }
            // The simulated Chromecast from Scripts/e2e.sh.
            if defaults.bool(forKey: "demoTV") {
                tv.select(CastDevice(id: "demo", name: "Living Room TV",
                                     connection: .chromecast(.hostPort(host: "127.0.0.1", port: 18009))))
            }
            open(defaults.string(forKey: "startURL") ?? "", video: defaults.string(forKey: "startVideo") ?? "")
        }
        #endif
    }

    private func open(_ address: String, video: String) {
        guard !address.isEmpty || !video.isEmpty else { return }
        browser.address = address
        browser.wanted = video
        find()
    }

    private func find() {
        typing = false
        browser.searchSites = settings.activeSites
        browser.searchesWholeWeb = settings.searchesWholeWeb
        downloader.reset()
        browser.go()
    }

    /// A search typed on the start screen.
    private func search() {
        browser.address = ""
        find()
    }

    private var nothingTyped: Bool {
        browser.wanted.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: Start

    private var start: some View {
        ScrollView {
            VStack(spacing: 24) {
                HStack {
                    Label("MOVFinder", systemImage: "film.stack.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.accent)
                    Spacer()
                    Button("Search settings", systemImage: "gearshape.fill") { showSettings = true }
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.7))
                }

                Text("What movie do you want to watch?")
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 36)

                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Movie name", text: $browser.wanted)
                        .font(.title3)
                        .autocorrectionDisabled()
                        .focused($typing)
                        .submitLabel(.search)
                        .onSubmit { search() }
                    if !browser.wanted.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { browser.wanted = "" }
                            .labelStyle(.iconOnly)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 20)
                .frame(minHeight: 60)
                .background(.white.opacity(0.1), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(typing ? 0.35 : 0.12)))

                Button { search() } label: { Label("Watch now", systemImage: "play.fill") }
                    .buttonStyle(BigButtonStyle())
                    .disabled(nothingTyped)

                HStack(spacing: 12) {
                    TileButton(title: "Saved", icon: "bookmark.fill") { showBookmarks = true }
                    TileButton(title: "Websites", icon: "globe") { showSettings = true }
                    TileButton(title: tv.selected?.name ?? "Cast to TV",
                               icon: tv.selected == nil ? "tv" : "tv.fill") { showTVs = true }
                }

                Text(settings.summary).font(.footnote).foregroundStyle(.secondary)

                suggestions

                TVRemoteView(tv: tv)
                saved
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// New Tamil movies with posters; one tap searches for it.
    @ViewBuilder private var suggestions: some View {
        let names = TamilSuggestions.matching(browser.wanted)
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("New Tamil movies").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(names, id: \.self) { name in
                            Button {
                                browser.wanted = name + " tamil"
                                search()
                            } label: { PosterCard(name: name, store: posters) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// One tap replays a saved movie.
    @ViewBuilder private var saved: some View {
        if !bookmarks.items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Saved movies").font(.headline)
                ForEach(bookmarks.items.prefix(4)) { bookmark in
                    Button { browser.play(bookmark) } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "play.circle.fill").font(.title).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bookmark.name).font(.body.weight(.semibold)).lineLimit(1)
                                Text(bookmark.page.host ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(14)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Searching and results

    private var finding: some View {
        VStack(spacing: 24) {
            ProgressView().controlSize(.extraLarge).tint(Theme.accent)
            if !nothingTyped {
                Text(browser.wanted)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            }
            Text(browser.status).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Cancel") { browser.home() }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
        }
        .padding(32)
    }

    private var failed: some View {
        VStack(spacing: 20) {
            Image(systemName: "popcorn").font(.system(size: 64)).foregroundStyle(Theme.accent)
            Text(browser.status).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Button { find() } label: { Label("Try again", systemImage: "arrow.clockwise") }
                .buttonStyle(BigButtonStyle())
            // Keeps what was typed, so it can be changed.
            Button("Change search") { browser.phase = .idle }
            Button("Search settings") { showSettings = true }
        }
        .padding(32)
        .frame(maxWidth: 500)
    }

    private var ready: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let video = browser.lastPlayed {
                    Image(systemName: "film.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(Theme.gradient)
                        .padding(.top, 48)
                    Text(browser.source?.name ?? video.fileName)
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                    Button { browser.play(video) } label: { Label("Play again", systemImage: "play.fill") }
                        .buttonStyle(BigButtonStyle())
                    HStack(spacing: 12) {
                        if let source = browser.source {
                            let isSaved = bookmarks.contains(source.page)
                            TileButton(title: isSaved ? "Saved" : "Save",
                                       icon: isSaved ? "bookmark.fill" : "bookmark") { bookmarks.toggle(source) }
                        }
                        TileButton(title: "Cast", icon: tv.selected == nil ? "tv" : "tv.fill") { showTVs = true }
                        TileButton(title: "Videos (\(browser.playableVideos.count))",
                                   icon: "square.stack.fill") { showVideos = true }
                        TileButton(title: copiedLink == video.id ? "Copied" : "Copy link",
                                   icon: copiedLink == video.id ? "checkmark" : "link") {
                            UIPasteboard.general.string = video.url.absoluteString
                            copiedLink = video.id
                        }
                    }
                    DownloadButton(downloader: downloader) { downloader.start(video, from: browser) }
                    TVRemoteView(tv: tv)
                }
                Button("Search another movie", systemImage: "magnifyingglass") { browser.home() }
                    .padding(.top, 12)
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }
}
