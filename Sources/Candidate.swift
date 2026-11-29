import AVFoundation

/// A video link that was checked and can really be played.
struct Candidate {
    let link: VideoLink
    /// Seconds. Infinite for live streams.
    let duration: Double
    /// Picture height in pixels, 0 when unknown.
    let height: Double

    var isLong: Bool { duration >= 60 }

    static func probe(_ link: VideoLink, options: [String: Any]) async -> Candidate? {
        let asset = AVURLAsset(url: link.url, options: options)
        guard let (playable, time) = try? await asset.load(.isPlayable, .duration), playable else { return nil }
        var height = 0.0
        if link.kind == .hls, let variants = try? await asset.load(.variants) {
            height = variants.compactMap { $0.videoAttributes?.presentationSize.height }.max().map(Double.init) ?? 0
        } else if let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let size = try? await track.load(.naturalSize) {
            height = Double(abs(size.height))
        }
        return Candidate(link: link, duration: time.isIndefinite ? .infinity : time.seconds, height: height)
    }

    /// Ads and previews are short, so take the longest. Among copies of the same
    /// length, take the sharpest, preferring adaptive streams.
    static func best(_ all: [Candidate]) -> Candidate? {
        guard let longest = all.map(\.duration).max() else { return nil }
        return all
            .filter { $0.duration >= longest * 0.95 }
            .min { a, b in
                if a.height != b.height { return a.height > b.height }
                return a.link.rank < b.link.rank
            }
    }
}
