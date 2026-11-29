import AVKit
import SwiftUI

struct VideoListView: View {
    @ObservedObject var browser: Browser
    let bookmarks: BookmarkStore
    @Environment(\.dismiss) private var dismiss
    @State private var playing: VideoLink?
    @State private var copied: String?

    var body: some View {
        NavigationStack {
            List(browser.videos) { video in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(video.kind.rawValue)
                            .font(.caption.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.tint.opacity(0.15), in: Capsule())
                        Text(video.fileName).font(.headline).lineLimit(1)
                        Spacer()
                        if video.fromPlayer {
                            Text("In player").font(.caption).foregroundStyle(.secondary)
                        }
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
                        if video.kind.isPlayable {
                            Button("Play", systemImage: "play.fill") { playing = video }
                        }
                    }
                    // Without this, tapping a row would fire every button in it.
                    .buttonStyle(.bordered)
                    .font(.subheadline)
                }
                .padding(.vertical, 4)
            }
            .navigationTitle("Direct links")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { dismiss() }
            }
            .fullScreenCover(item: $playing) { video in
                PlayerView(video: video, browser: browser, bookmarks: bookmarks)
            }
        }
    }
}

struct PlayerView: View {
    let video: VideoLink
    let browser: Browser
    @ObservedObject var bookmarks: BookmarkStore
    var onFailure: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var player = AVPlayer()
    @State private var failure: String?
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Close", systemImage: "xmark") { dismiss() }
                Spacer()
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
                Button(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = video.url.absoluteString
                    copied = true
                }
                ShareLink(item: video.url) { Image(systemName: "square.and.arrow.up") }
            }
            .padding()
            if let failure {
                ContentUnavailableView("Cannot play this link", systemImage: "exclamationmark.triangle",
                                       description: Text(failure))
            } else {
                VideoPlayer(player: player)
            }
        }
        .background(.black)
        .environment(\.colorScheme, .dark)
        .task(id: video.id) {
            failure = nil
            copied = false
            await browser.webView.pauseAllMediaPlayback()
            let options = await browser.assetOptions(for: video)
            let item = AVPlayerItem(asset: AVURLAsset(url: video.url, options: options))
            // Send the video itself to the TV, not just a mirror of the screen.
            player.allowsExternalPlayback = true
            player.usesExternalPlaybackWhileExternalScreenIsActive = true
            player.replaceCurrentItem(with: item)
            player.play()
            for await status in item.publisher(for: \.status).values where status == .failed {
                failure = item.error?.localizedDescription ?? "The server refused the request."
                onFailure()
            }
        }
        .onDisappear { player.pause() }
    }
}
