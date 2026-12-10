import AVKit
import SwiftUI

struct VideoListView: View {
    @ObservedObject var browser: Browser
    let bookmarks: BookmarkStore
    let tv: TVController
    @Environment(\.dismiss) private var dismiss
    @State private var playing: VideoLink?
    @State private var copied: String?

    var body: some View {
        NavigationStack {
            List(browser.playableVideos) { candidate in
                let video = candidate.link
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(candidate.qualityName)
                            .font(.caption.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.tint.opacity(0.15), in: Capsule())
                        Text(video.fileName).font(.headline).lineLimit(1)
                        Spacer()
                        Text(length(candidate.duration)).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(video.url.absoluteString)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                    HStack {
                        Button(copied == video.id ? "Copied" : "Copy",
                               systemImage: copied == video.id ? "checkmark" : "doc.on.doc") {
                            UIPasteboard.general.string = video.url.absoluteString
                            copied = video.id
                        }
                        ShareLink(item: video.url) { Label("Share", systemImage: "square.and.arrow.up") }
                        Button("Play", systemImage: "play.fill") { playing = video }
                    }
                    // Without this, tapping a row would fire every button in it.
                    .buttonStyle(.bordered)
                    .font(.subheadline)
                }
                .padding(.vertical, 4)
            }
            .overlay {
                if browser.playableVideos.isEmpty {
                    ContentUnavailableView("Checking videos…", systemImage: "hourglass")
                }
            }
            .navigationTitle("Playable videos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { dismiss() }
            }
            .fullScreenCover(item: $playing) { video in
                PlayerView(video: video, browser: browser, bookmarks: bookmarks, tv: tv)
            }
        }
    }

    private func length(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "Live" }
        return Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
    }
}

struct PlayerView: View {
    let video: VideoLink
    let browser: Browser
    @ObservedObject var bookmarks: BookmarkStore
    @ObservedObject var tv: TVController
    var onFailure: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var player = AVPlayer()
    @State private var failure: String?
    @State private var copied = false
    @State private var showTVs = false
    @StateObject private var downloader = Downloader()
    /// The video the phone's player holds, to hand its position to the TV.
    @State private var loaded: String?

    /// Download in the top bar: an arrow, then a progress ring, then a tick.
    @ViewBuilder private var downloadButton: some View {
        switch downloader.state {
        case .downloading(let fraction):
            Button { downloader.cancel() } label: {
                ZStack {
                    Circle().stroke(.white.opacity(0.25), lineWidth: 3)
                    Circle().trim(from: 0, to: max(fraction, 0.03))
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "stop.fill").font(.system(size: 8))
                }
                .frame(width: 24, height: 24)
            }
            .accessibilityLabel("Cancel download")
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                .accessibilityLabel("Downloaded")
        default:
            Button { downloader.start(video, from: browser) } label: {
                Image(systemName: "arrow.down.circle")
            }
            .accessibilityLabel("Download")
        }
    }

    @ViewBuilder private var downloadStatus: some View {
        switch downloader.state {
        case .downloading(let fraction):
            Text("Downloading \(Int(fraction * 100))%").font(.footnote).foregroundStyle(.secondary)
        case .done(let name):
            Text("Saved “\(name)” in Files › On My iPhone › MOVFinder")
                .font(.footnote).foregroundStyle(.green).multilineTextAlignment(.center).padding(.horizontal)
        case .failed(let message):
            Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center).padding(.horizontal)
        case .idle:
            EmptyView()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Close", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                Spacer()
                Button { showTVs = true } label: {
                    Image(systemName: tv.selected == nil ? "tv" : "tv.fill")
                }
                .accessibilityLabel("Cast to TV")
                .padding(.trailing, 4)
                CastButton()
                    .frame(width: 36, height: 36)
                    .padding(.trailing, 4)
                if let source = browser.source {
                    Button { bookmarks.toggle(source) } label: {
                        Image(systemName: bookmarks.contains(source.page) ? "bookmark.fill" : "bookmark")
                    }
                    .accessibilityLabel(bookmarks.contains(source.page) ? "Remove bookmark" : "Bookmark")
                    .padding(.trailing, 8)
                }
                downloadButton
                    .padding(.trailing, 8)
                Button(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "link") {
                    UIPasteboard.general.string = video.url.absoluteString
                    copied = true
                }
                .labelStyle(.iconOnly)
                .padding(.horizontal, 8)
                ShareLink(item: video.url) { Image(systemName: "square.and.arrow.up") }
            }
            .font(.title3)
            .padding()
            downloadStatus
            if tv.selected != nil {
                ScrollView { TVRemoteView(tv: tv).padding() }
            } else if let failure {
                ContentUnavailableView("Cannot play this link", systemImage: "exclamationmark.triangle",
                                       description: Text(failure))
            } else {
                VideoPlayer(player: player)
            }
        }
        .background(.black)
        .environment(\.colorScheme, .dark)
        .tint(Theme.accent)
        .sheet(isPresented: $showTVs) { TVListView(tv: tv) }
        // Runs again for a new video, and when casting starts or stops.
        .task(id: "\(video.id) \(tv.selected?.id ?? "")") {
            failure = nil
            copied = false
            let same = loaded == video.id
            let position = same ? player.currentTime().seconds : 0

            if tv.selected != nil {
                player.pause()
                await tv.send(id: video.id, title: browser.source?.name ?? video.fileName,
                              sources: await browser.castSources(for: video),
                              from: position.isFinite ? position : 0)
                return
            }
            // Back from the TV: continue where it was, or where the phone had got to.
            let onTV = tv.status.position > 5 ? tv.status.position : 0
            let resume = !same ? 0 : onTV > 0 ? onTV : (position.isFinite ? position : 0)
            await browser.webView.pauseAllMediaPlayback()
            let options = await browser.assetOptions(for: video)
            let item = AVPlayerItem(asset: AVURLAsset(url: video.url, options: options))
            // Send the video itself to the TV, not just a mirror of the screen.
            player.allowsExternalPlayback = true
            player.usesExternalPlaybackWhileExternalScreenIsActive = true
            player.replaceCurrentItem(with: item)
            loaded = video.id
            if resume > 0 { await player.seek(to: CMTime(seconds: resume, preferredTimescale: 600)) }
            player.play()
            for await status in item.publisher(for: \.status).values where status == .failed {
                failure = item.error?.localizedDescription ?? "The server refused the request."
                onFailure()
            }
        }
        .onDisappear { player.pause() }
    }
}
