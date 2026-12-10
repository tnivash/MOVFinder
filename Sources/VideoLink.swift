import Foundation

struct VideoLink: Identifiable, Equatable {
    enum Kind: String {
        case mp4 = "MP4", hls = "HLS", mov = "MOV", webm = "WEBM", mkv = "MKV", dash = "DASH", other = "VIDEO"

        /// Formats the built-in iOS player can open.
        var isPlayable: Bool { ![.webm, .mkv, .dash].contains(self) }
    }

    let url: URL
    let kind: Kind
    /// True when a <video> element on the page used this address.
    var fromPlayer: Bool
    /// The page or frame that used this video.
    var referer: URL?

    var id: String { url.absoluteString }

    /// What a TV needs to play this link.
    func mediaItem(title: String?, isLive: Bool = false) -> MediaItem {
        MediaItem(url: url, title: title ?? fileName,
                  mimeType: kind == .hls ? "application/x-mpegURL" : MediaType.info(for: url)?.mimeType,
                  isLive: isLive)
    }

    var fileName: String {
        let name = url.lastPathComponent
        return name.isEmpty || name == "/" ? (url.host ?? "video") : name
    }

    /// Lower sorts first.
    var rank: Int {
        let kindRank: Int
        switch kind {
        case .hls: kindRank = 0
        case .mp4: kindRank = 1
        case .mov: kindRank = 2
        case .other: kindRank = 3
        case .webm, .mkv, .dash: kindRank = 4
        }
        return (fromPlayer ? 0 : 10) + kindRank
    }

    /// Returns nil for anything that is not a usable, ad-free video address.
    /// `hint` is "player" (from a <video> tag), "media" (server said it is video) or "link".
    static func make(from string: String, hint: String) -> VideoLink? {
        guard let url = URL(string: string),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              !AdBlocker.isAd(url), !LinkMatcher.isVideoSharingSite(url),
              !LinkMatcher.isTrailer(url) else { return nil }

        let kind: Kind
        switch url.pathExtension.lowercased() {
        case "mp4", "m4v": kind = .mp4
        case "m3u8": kind = .hls
        case "mov": kind = .mov
        case "webm": kind = .webm
        case "mkv": kind = .mkv
        case "mpd": kind = .dash
        // Stream fragments, not whole videos.
        case "ts", "m4s": return nil
        case "jpg", "jpeg", "png", "gif", "webp", "svg", "js", "css", "html", "vtt", "srt": return nil
        default:
            if hint == "hls" { kind = .hls }
            else if hint == "player" || hint == "media" { kind = .other }
            else { return nil }
        }
        return VideoLink(url: url, kind: kind, fromPlayer: hint == "player")
    }
}
