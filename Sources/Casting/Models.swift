import Foundation

public enum MediaKind: String, Codable, Sendable { case video, audio, image }

public struct MediaItem: Identifiable, Hashable, Codable, Sendable {
    public var id = UUID()
    public var url: URL
    public var title: String
    public var kind: MediaKind
    public var mimeType: String
    /// WebVTT subtitle reachable by the receiver. Only Chromecast uses it.
    public var subtitleURL: URL?
    public var isLive: Bool
    /// "fmp4" for HLS streams made of MP4 pieces. Only Chromecast uses it.
    public var segmentFormat: String?

    public init(url: URL, title: String? = nil, mimeType: String? = nil,
                subtitleURL: URL? = nil, isLive: Bool = false) {
        let guess = MediaType.info(for: url)
        let mime = mimeType ?? guess?.mimeType ?? "video/mp4"
        self.url = url
        self.title = title ?? (url.lastPathComponent.isEmpty ? url.absoluteString : url.lastPathComponent)
        self.mimeType = mime
        self.kind = MediaType.kind(forMIME: mime)
        self.subtitleURL = subtitleURL
        self.isLive = isLive
    }
}

public enum MediaType {
    private static let table: [String: String] = [
        "mp4": "video/mp4", "m4v": "video/mp4", "mov": "video/quicktime",
        "mkv": "video/x-matroska", "webm": "video/webm", "avi": "video/x-msvideo",
        "ts": "video/mp2t", "m3u8": "application/x-mpegURL", "mpd": "application/dash+xml",
        "mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac", "flac": "audio/flac",
        "wav": "audio/wav", "ogg": "audio/ogg",
        "jpg": "image/jpeg", "jpeg": "image/jpeg", "png": "image/png", "gif": "image/gif",
        "webp": "image/webp", "vtt": "text/vtt", "srt": "application/x-subrip",
    ]

    public static func mimeType(forExtension ext: String) -> String? { table[ext.lowercased()] }

    public static func info(for url: URL) -> (mimeType: String, kind: MediaKind)? {
        guard let mime = mimeType(forExtension: url.pathExtension), !mime.hasPrefix("text/"),
              mime != "application/x-subrip" else { return nil }
        return (mime, kind(forMIME: mime))
    }

    public static func kind(forMIME mime: String) -> MediaKind {
        if mime.hasPrefix("audio/") { return .audio }
        if mime.hasPrefix("image/") { return .image }
        return .video
    }
}

public struct DLNAServices: Hashable, Sendable {
    public var avTransport: URL
    public var renderingControl: URL?
    public init(avTransport: URL, renderingControl: URL?) {
        self.avTransport = avTransport
        self.renderingControl = renderingControl
    }
}

public enum CastEndpoint: Hashable, Sendable {
    case hostPort(host: String, port: UInt16)
    case bonjour(name: String, type: String, domain: String)
}

public struct CastDevice: Identifiable, Hashable, Sendable {
    public enum Connection: Hashable, Sendable {
        case chromecast(CastEndpoint)
        case dlna(DLNAServices)
    }

    public var id: String
    public var name: String
    public var model: String?
    public var connection: Connection

    public init(id: String, name: String, model: String? = nil, connection: Connection) {
        self.id = id
        self.name = name
        self.model = model
        self.connection = connection
    }

    public var protocolName: String {
        switch connection {
        case .chromecast: return "Chromecast"
        case .dlna: return "DLNA"
        }
    }

    public func makeSession() -> any CastSession {
        switch connection {
        case .chromecast(let endpoint): return ChromecastSession(endpoint: endpoint)
        case .dlna(let services): return DLNASession(services: services)
        }
    }
}

public struct PlaybackStatus: Equatable, Sendable {
    public enum State: String, Sendable { case idle, buffering, playing, paused, finished, failed }
    public var state: State
    public var position: TimeInterval
    public var duration: TimeInterval
    /// 0...1, nil when the receiver does not report it.
    public var volume: Double?
    /// Receiver-specific reason for a `failed` state, when it gives one.
    public var errorCode: Int?

    public init(state: State = .idle, position: TimeInterval = 0, duration: TimeInterval = 0, volume: Double? = nil) {
        self.state = state
        self.position = position
        self.duration = duration
        self.volume = volume
    }
}

public protocol CastSession: Actor {
    func load(_ item: MediaItem) async throws
    func play() async throws
    func pause() async throws
    func stop() async throws
    func seek(to seconds: TimeInterval) async throws
    func setVolume(_ level: Double) async throws
    func status() async throws -> PlaybackStatus
    func disconnect() async
}

public enum CastError: LocalizedError, Equatable {
    case notLocalAddress(String)
    case connectionFailed(String)
    case timedOut
    case rejected(String)
    case noActiveMedia
    case noNetwork
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .notLocalAddress(let h): return "\(h) is not a local network address."
        case .connectionFailed(let why): return "Could not connect to the device. \(why)"
        case .timedOut: return "The device did not respond in time."
        case .rejected(let why): return "The device rejected the request. \(why)"
        case .noActiveMedia: return "Nothing is playing on the device."
        case .noNetwork: return "Connect to a Wi-Fi network first."
        case .unavailable(let why): return why
        }
    }
}
