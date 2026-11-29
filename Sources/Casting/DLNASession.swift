import Foundation

public enum DLNAFormat {
    public static func time(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    public static func seconds(_ time: String) -> TimeInterval {
        let parts = time.split(separator: ":").map { Double($0) }
        guard parts.count == 3, !parts.contains(nil) else { return 0 }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    public static func metadata(for item: MediaItem) -> String {
        let upnpClass: String
        switch item.kind {
        case .video: upnpClass = "object.item.videoItem"
        case .audio: upnpClass = "object.item.audioItem.musicTrack"
        case .image: upnpClass = "object.item.imageItem.photo"
        }
        return """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">\
        <item id="0" parentID="-1" restricted="1"><dc:title>\(item.title.xmlEscaped)</dc:title>\
        <upnp:class>\(upnpClass)</upnp:class>\
        <res protocolInfo="http-get:*:\(item.mimeType.xmlEscaped):*">\(item.url.absoluteString.xmlEscaped)</res>\
        </item></DIDL-Lite>
        """
    }

    public static func soapEnvelope(service: String, action: String, arguments: [(String, String)]) -> String {
        let body = arguments.map { "<\($0.0)>\($0.1.xmlEscaped)</\($0.0)>" }.joined()
        return """
        <?xml version="1.0" encoding="utf-8"?>\
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" \
        s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>\
        <u:\(action) xmlns:u="urn:schemas-upnp-org:service:\(service):1">\(body)</u:\(action)>\
        </s:Body></s:Envelope>
        """
    }
}

public actor DLNASession: CastSession {
    private let services: DLNAServices
    private var hasPlayed = false
    private var lastPosition: TimeInterval = 0
    private var lastDuration: TimeInterval = 0

    public init(services: DLNAServices) { self.services = services }

    public func load(_ item: MediaItem) async throws {
        hasPlayed = false
        lastPosition = 0
        lastDuration = 0
        // Some renderers refuse a new URI while playing; an error here is harmless.
        _ = try? await transport("Stop")
        try await transport("SetAVTransportURI", [
            ("CurrentURI", item.url.absoluteString),
            ("CurrentURIMetaData", DLNAFormat.metadata(for: item)),
        ])
        try await play()
    }

    public func play() async throws { try await transport("Play", [("Speed", "1")]) }

    public func pause() async throws { try await transport("Pause") }

    public func stop() async throws {
        hasPlayed = false
        try await transport("Stop")
    }

    public func seek(to seconds: TimeInterval) async throws {
        try await transport("Seek", [("Unit", "REL_TIME"), ("Target", DLNAFormat.time(seconds))])
    }

    public func setVolume(_ level: Double) async throws {
        guard let url = services.renderingControl else { throw CastError.rejected("Volume control is not supported.") }
        let value = Int((min(max(level, 0), 1) * 100).rounded())
        try await call(url, "RenderingControl", "SetVolume",
                       [("InstanceID", "0"), ("Channel", "Master"), ("DesiredVolume", String(value))])
    }

    public func status() async throws -> PlaybackStatus {
        let info = try await transport("GetTransportInfo")
        let position = try await transport("GetPositionInfo")
        var status = PlaybackStatus(
            position: DLNAFormat.seconds(position["RelTime"] ?? ""),
            duration: DLNAFormat.seconds(position["TrackDuration"] ?? ""))

        switch info["CurrentTransportState"] ?? "" {
        case "PLAYING":
            status.state = .playing
            hasPlayed = true
            lastPosition = status.position
            lastDuration = status.duration
        case "PAUSED_PLAYBACK": status.state = .paused
        case "TRANSITIONING": status.state = .buffering
        default:
            // Renderers report STOPPED both at the end and when stopped from the TV remote.
            let reachedEnd = lastDuration <= 0 || lastPosition >= lastDuration - 5
            status.state = hasPlayed && reachedEnd ? .finished : .idle
        }

        if let url = services.renderingControl,
           let reply = try? await call(url, "RenderingControl", "GetVolume", [("InstanceID", "0"), ("Channel", "Master")]),
           let volume = reply["CurrentVolume"].flatMap(Double.init) {
            status.volume = volume / 100
        }
        return status
    }

    public func disconnect() {}

    @discardableResult
    private func transport(_ action: String, _ extra: [(String, String)] = []) async throws -> [String: String] {
        try await call(services.avTransport, "AVTransport", action, [("InstanceID", "0")] + extra)
    }

    @discardableResult
    private func call(_ url: URL, _ service: String, _ action: String,
                      _ arguments: [(String, String)]) async throws -> [String: String] {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"urn:schemas-upnp-org:service:\(service):1#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data(DLNAFormat.soapEnvelope(service: service, action: action, arguments: arguments).utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let values = FlatXML.values(in: data)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw CastError.rejected("\(action): \(values["errorDescription"] ?? "HTTP \(code)")")
        }
        return values
    }
}
