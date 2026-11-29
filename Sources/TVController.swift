import UIKit

/// One copy of the video that could be sent to the TV.
struct CastSource {
    let link: VideoLink
    var access = SiteAccess()
    var isLive = false

    /// Best copy for a TV first: the chosen one, unless an MP4 of about the same
    /// quality exists, which more TVs can play.
    static func ordered(_ chosen: VideoLink, among all: [Candidate]) -> [VideoLink] {
        let mine = all.first { $0.link.id == chosen.id }
        let length = mine?.duration ?? 0
        let others = all
            // Copies of the same film only, never an advert or preview.
            .filter { $0.link.id != chosen.id && $0.duration >= length * 0.9 }
            .sorted {
                let a = $0.link.kind == .mp4, b = $1.link.kind == .mp4
                return a != b ? a : $0.height > $1.height
            }
        var links = [chosen] + others.map(\.link)
        if chosen.kind != .mp4, let first = others.first, first.link.kind == .mp4,
           first.height >= (mine?.height ?? 0) * 0.9 {
            links.swapAt(0, 1)
        }
        return Array(links.prefix(3))
    }
}

/// Sends the found video to a Chromecast or DLNA TV and controls it.
@MainActor
final class TVController: ObservableObject {
    @Published private(set) var selected: CastDevice?
    @Published private(set) var status = PlaybackStatus()
    @Published private(set) var error: String?
    /// What is being tried while a video is on its way.
    @Published private(set) var progress: String?
    /// True while the video travels through this phone.
    @Published private(set) var isRelaying = false {
        didSet { UIApplication.shared.isIdleTimerDisabled = isRelaying }
    }
    @Published private(set) var currentID: String?
    @Published private(set) var isScanning = false
    @Published private(set) var sleepMinutes: Int?
    @Published private var chromecasts: [CastDevice] = []
    @Published private var renderers: [CastDevice] = []

    var devices: [CastDevice] { chromecasts + renderers }

    private let browser = ChromecastBrowser()
    private let relay = Relay()
    /// The phone's address as the TV sees it; tests use the loopback address.
    private let relayHost: String?
    private var session: (any CastSession)?
    private var poller: Task<Void, Never>?
    private var sleeper: Task<Void, Never>?
    private var volumeBeforeMute = 0.25
    private var lastRequest: (id: String, title: String, sources: [CastSource], position: Double)?
    /// Raised by every new request, so an older one gives up.
    private var generation = 0

    init(relayHost: String? = nil) { self.relayHost = relayHost }

    func startDiscovery() {
        browser.start { [weak self] devices in
            Task { @MainActor in self?.chromecasts = devices.sorted { $0.name < $1.name } }
        }
        Task { await scan() }
    }

    func stopDiscovery() { browser.stop() }

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        renderers = await DLNADiscovery.scan()
        isScanning = false
    }

    func select(_ device: CastDevice) {
        guard device.id != selected?.id else { return }
        stop()
        selected = device
        session = device.makeSession()
    }

    /// Plays the video on the chosen TV, continuing from `position` seconds. Each copy
    /// is offered to the TV directly first, then passed through this phone.
    func send(id: String, title: String, sources: [CastSource], from position: Double = 0) async {
        guard let session, !sources.isEmpty else { return }
        // Opening the player again must not restart the film.
        if id == currentID && (progress != nil || [.playing, .paused, .buffering].contains(status.state)) { return }

        generation += 1
        let mine = generation
        poller?.cancel()
        currentID = id
        progress = "Sending to the TV…"
        lastRequest = (id, title, sources, position)
        error = nil
        isRelaying = false
        status = PlaybackStatus(state: .buffering, volume: status.volume)
        // Its own task, so closing the player does not cut the attempt short.
        await Task { await deliver(session, request: mine, title: title, sources: sources, from: position) }.value
    }

    private func deliver(_ session: any CastSession, request mine: Int, title: String,
                         sources: [CastSource], from position: Double) async {
        let attempts = sources.flatMap { [($0, false), ($0, true)] }
        var reason: String?
        for (index, (source, viaPhone)) in attempts.enumerated() {
            progress = index == 0 ? "Sending to the TV…" : "Trying another way (\(index + 1) of \(attempts.count))…"
            do {
                guard let item = try await item(for: source, title: title, viaPhone: viaPhone) else { continue }
                guard mine == generation else { return }
                isRelaying = viaPhone
                try await session.load(item)
                let works = await started(session, request: mine, isLast: index == attempts.count - 1)
                guard mine == generation else { return }
                if works {
                    progress = nil
                    startPolling(session, resume: position > 5 ? position : nil)
                    return
                }
            } catch let failure as CastError {
                guard mine == generation else { return }
                reason = failure.localizedDescription
                // No point trying other copies when the TV itself cannot be reached.
                if case .connectionFailed = failure { break }
            } catch {
                guard mine == generation else { return }
                reason = error.localizedDescription
            }
        }
        progress = nil
        isRelaying = false
        status = PlaybackStatus(state: .failed, volume: status.volume)
        self.error = "The TV could not play this video, even through your phone."
            + (reason.map { " \($0)" } ?? "")
        startPolling(session, keepingFailure: true)  // volume still works
    }

    func retry() {
        guard let request = lastRequest else { return }
        currentID = nil
        Task { await send(id: request.id, title: request.title, sources: request.sources, from: request.position) }
    }

    /// Builds what the TV is told to load, after looking at what the address really is.
    private func item(for source: CastSource, title: String, viaPhone: Bool) async throws -> MediaItem? {
        var item = source.link.mediaItem(title: title, isLive: source.isLive)
        if source.link.kind == .mov, case .chromecast = selected?.connection { item.mimeType = "video/mp4" }

        if source.link.kind == .hls || source.link.kind == .other {
            if let text = await playlist(at: source.link.url, access: source.access) {
                item.mimeType = "application/x-mpegURL"
                var detail: String? = text
                if let variant = Self.firstVariant(of: text, base: source.link.url) {
                    detail = await playlist(at: variant, access: source.access)
                }
                // Chromecast must be told when the pieces are MP4 rather than TS.
                if detail?.contains("#EXT-X-MAP") == true { item.segmentFormat = "fmp4" }
            }
        }
        if viaPhone {
            guard let host = relayHost ?? LocalNetwork.interface()?.address else { throw CastError.noNetwork }
            try await relay.start(host: host)
            guard let url = relay.publish(source.link.url, access: source.access,
                                          isPlaylist: item.mimeType == "application/x-mpegURL") else { return nil }
            item.url = url
        }
        return item
    }

    /// The start of an HLS playlist, or nil when the address is something else.
    private func playlist(at url: URL, access: SiteAccess) async -> String? {
        var request = access.request(for: url)
        request.timeoutInterval = 8
        guard let (bytes, _) = try? await URLSession.shared.bytes(for: request) else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count == 7 && data != Data("#EXTM3U".utf8) { return nil }
                if data.count >= 100_000 { break }
            }
        } catch { return nil }
        return data.starts(with: Data("#EXTM3U".utf8)) ? String(decoding: data, as: UTF8.self) : nil
    }

    private static func firstVariant(of playlist: String, base: URL) -> URL? {
        let lines = playlist.components(separatedBy: .newlines)
        guard let tag = lines.firstIndex(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }),
              let path = lines[(tag + 1)...].first(where: { !$0.isEmpty && !$0.hasPrefix("#") }) else { return nil }
        return URL(string: path.trimmingCharacters(in: .whitespaces), relativeTo: base)?.absoluteURL
    }

    /// Waits to see whether the TV really starts playing.
    private func started(_ session: any CastSession, request: Int, isLast: Bool) async -> Bool {
        var idle = 0
        for _ in 0..<40 where request == generation {
            guard let latest = try? await session.status() else { return false }
            guard request == generation else { return false }
            switch latest.state {
            case .playing, .paused, .finished:
                status = latest
                return true
            case .failed: return false
            case .idle:
                // DLNA TVs just report "stopped" for a video they cannot open.
                idle += 1
                if idle >= 12 { return false }
            case .buffering:
                idle = 0
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        // Still loading: only worth waiting on when nothing else is left to try.
        return isLast
    }

    private func startPolling(_ session: any CastSession, resume: Double? = nil, keepingFailure: Bool = false) {
        poller?.cancel()
        poller = Task { [weak self] in
            var resume = resume
            var failures = 0
            while !Task.isCancelled {
                do {
                    var latest = try await session.status()
                    guard let self, !Task.isCancelled else { return }
                    failures = 0
                    if keepingFailure { latest.state = .failed }
                    self.status = latest
                    if latest.state == .playing, let position = resume {
                        resume = nil
                        try? await session.seek(to: position)
                    }
                    if latest.state == .failed && !keepingFailure {
                        self.error = "The TV stopped playing this video."
                    }
                } catch {
                    failures += 1
                    if failures >= 3 {
                        guard let self, !Task.isCancelled else { return }
                        self.status.state = .failed
                        self.error = "Lost connection to the TV. \(error.localizedDescription)"
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    var isPlaying: Bool { status.state == .playing || status.state == .buffering }

    func togglePlayPause() {
        let playing = isPlaying
        command { playing ? try await $0.pause() : try await $0.play() }
    }

    func skip(by seconds: Double) {
        let limit = status.duration > 0 ? status.duration : .greatestFiniteMagnitude
        let target = min(max(0, status.position + seconds), limit)
        command { try await $0.seek(to: target) }
    }

    func seek(to seconds: Double) {
        command { try await $0.seek(to: max(0, seconds)) }
    }

    /// 0 is silent, 1 is the TV's loudest.
    func setVolume(_ level: Double) {
        let level = min(max(level, 0), 1)
        status.volume = level  // move the slider at once
        command { try await $0.setVolume(level) }
    }

    func toggleMute() {
        if let level = status.volume, level > 0 {
            volumeBeforeMute = level
            setVolume(0)
        } else {
            setVolume(volumeBeforeMute)
        }
    }

    /// Pauses the TV later. The TV stays connected, so nothing starts on the phone.
    func setSleepTimer(minutes: Int?) {
        sleeper?.cancel()
        sleepMinutes = minutes
        guard let minutes else { return }
        sleeper = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.sleepMinutes = nil
            self.command { try await $0.pause() }
        }
    }

    private func command(_ action: @escaping @Sendable (any CastSession) async throws -> Void) {
        guard let session else { return }
        Task {
            do { try await action(session) } catch { self.error = error.localizedDescription }
        }
    }

    /// Stops the TV and returns to playing on the phone.
    func stop() {
        generation += 1
        poller?.cancel()
        setSleepTimer(minutes: nil)
        if let session {
            Task {
                try? await session.stop()
                await session.disconnect()
            }
        }
        relay.stop()
        session = nil
        selected = nil
        currentID = nil
        progress = nil
        isRelaying = false
        error = nil
    }
}
