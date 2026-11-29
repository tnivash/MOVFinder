import SwiftUI

struct ContentView: View {
    @StateObject private var browser = Browser()
    @StateObject private var bookmarks = BookmarkStore()
    @State private var showVideos = false
    @State private var showBookmarks = false
    private enum Field { case video, website }
    @FocusState private var typing: Field?

    var body: some View {
        ZStack {
            // The web page works behind this screen and is never shown.
            WebView(webView: browser.webView)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            Group {
                switch browser.phase {
                case .idle: start
                case .finding: finding
                case .ready: ready
                case .failed: failed
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemBackground))
        }
        .fullScreenCover(isPresented: Binding(
            get: { browser.playing != nil },
            set: { if !$0 { browser.playing = nil } })
        ) {
            if let video = browser.playing {
                PlayerView(video: video, browser: browser, bookmarks: bookmarks) {
                    browser.playbackFailed(video)
                }
            }
        }
        .sheet(isPresented: $showVideos) {
            VideoListView(browser: browser, bookmarks: bookmarks)
        }
        .sheet(isPresented: $showBookmarks) {
            BookmarkListView(bookmarks: bookmarks) { browser.play($0) }
        }
        // videofinder://open?video=name&url=https://... for Shortcuts.
        .onOpenURL { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
            showVideos = false
            showBookmarks = false
            open(value("url"), video: value("video"))
        }
        #if DEBUG
        .task {
            let defaults = UserDefaults.standard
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
        typing = nil
        browser.go()
    }

    private var nothingTyped: Bool {
        (browser.wanted + browser.address).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "play.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 8) {
                Text("Video name").font(.headline)
                TextField("What do you want to watch?", text: $browser.wanted)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .focused($typing, equals: .video)
                    .submitLabel(.go)
                    .onSubmit { find() }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Website (optional)").font(.headline)
                HStack {
                    TextField("example.com", text: $browser.address)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($typing, equals: .website)
                        .submitLabel(.go)
                        .onSubmit { find() }
                    PasteButton(payloadType: String.self) { strings in
                        guard let first = strings.first else { return }
                        Task { @MainActor in browser.address = first }
                    }
                    .labelStyle(.iconOnly)
                }
            }

            Button { find() } label: {
                Label("Find and play", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .disabled(nothingTyped)

            Button { showBookmarks = true } label: {
                Label("Bookmarks", systemImage: "bookmark").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
        .padding(32)
        .frame(maxWidth: 500)
    }

    private var finding: some View {
        VStack(spacing: 20) {
            ProgressView().controlSize(.large)
            Text(browser.status).font(.headline).multilineTextAlignment(.center)
            Button("Cancel") { browser.home() }.buttonStyle(.bordered)
        }
        .padding(32)
    }

    private var failed: some View {
        VStack(spacing: 20) {
            Image(systemName: "magnifyingglass").font(.system(size: 56)).foregroundStyle(.secondary)
            Text(browser.status).font(.headline).multilineTextAlignment(.center)
            Button("Try again") { find() }.buttonStyle(.borderedProminent)
            // Keeps what was typed, so it can be changed.
            Button("Change search") { browser.phase = .idle }
        }
        .controlSize(.large)
        .padding(32)
    }

    private var ready: some View {
        VStack(spacing: 16) {
            if let video = browser.lastPlayed {
                Button { browser.play(video) } label: {
                    Label("Play again", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                if let source = browser.source {
                    Button { bookmarks.toggle(source) } label: {
                        Label(bookmarks.contains(source.page) ? "Bookmarked" : "Bookmark",
                              systemImage: bookmarks.contains(source.page) ? "bookmark.fill" : "bookmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                Button { UIPasteboard.general.string = video.url.absoluteString } label: {
                    Label("Copy direct link", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Text(video.url.absoluteString)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .textSelection(.enabled)
                Button("All links (\(browser.videos.count))") { showVideos = true }
                    .font(.footnote)
            }
            Button("New video") { browser.home() }
                .padding(.top, 24)
        }
        .controlSize(.large)
        .padding(32)
    }
}
