import AVFoundation

/// A video link that was opened in a player and really can be played.
struct Candidate: Identifiable {
    let link: VideoLink
    /// Seconds. Infinite for live streams.
    let duration: Double
    /// Quality as in "720p", 0 when unknown.
    let height: Double

    var id: String { link.id }
    var isLong: Bool { duration >= 60 }
    var isHD: Bool { height >= 720 }
    var isLowQuality: Bool { height > 0 && !isHD }
    var qualityName: String { height > 0 ? "\(Int(height.rounded()))p" : "Quality unknown" }

    /// Wide films have fewer lines than 16:9 ones, so the width counts too.
    static func quality(of size: CGSize) -> Double {
        let short = min(abs(size.width), abs(size.height)), long = max(abs(size.width), abs(size.height))
        return Double(max(short, long * 9 / 16).rounded())
    }

    /// Loads the video in a silent player. Nil when it does not become ready to play.
    @MainActor
    static func probe(_ link: VideoLink, options: [String: Any]) async -> Candidate? {
        let asset = AVURLAsset(url: link.url, options: options)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        defer { player.replaceCurrentItem(with: nil) }

        for _ in 0..<80 where item.status == .unknown && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard item.status == .readyToPlay else { return nil }

        // The picture size can arrive a moment after the player is ready.
        for _ in 0..<15 where item.presentationSize == .zero && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        var height = quality(of: item.presentationSize)
        if link.kind == .hls, let variants = try? await asset.load(.variants) {
            let sizes = variants.compactMap { $0.videoAttributes?.presentationSize }
            height = max(height, sizes.map(quality(of:)).max() ?? 0)
        }
        let time = item.duration
        return Candidate(link: link, duration: time.isIndefinite ? .infinity : time.seconds, height: height)
    }

    /// Ads and previews are short, so take the longest. Among copies of the same
    /// length, take the sharpest, preferring adaptive streams.
    static func best(_ all: [Candidate]) -> Candidate? {
        guard let longest = all.map(\.duration).max() else { return nil }
        return all
            .filter { $0.duration >= longest * 0.95 }
            .min(by: isBetter)
    }

    /// What the video list shows: no short clips when there is a full video,
    /// and only HD when there is an HD copy.
    static func worthShowing(_ all: [Candidate]) -> [Candidate] {
        let full = all.filter(\.isLong)
        let videos = full.isEmpty ? all : full
        let sharp = videos.filter(\.isHD)
        return (sharp.isEmpty ? videos : sharp).sorted(by: isBetter)
    }

    private static func isBetter(_ a: Candidate, _ b: Candidate) -> Bool {
        if a.height != b.height { return a.height > b.height }
        if a.link.rank != b.link.rank { return a.link.rank < b.link.rank }
        return a.id < b.id
    }
}
