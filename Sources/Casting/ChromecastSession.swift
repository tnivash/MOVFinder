import Foundation
import Network
import Security

private enum Namespace {
    static let connection = "urn:x-cast:com.google.cast.tp.connection"
    static let heartbeat = "urn:x-cast:com.google.cast.tp.heartbeat"
    static let receiver = "urn:x-cast:com.google.cast.receiver"
    static let media = "urn:x-cast:com.google.cast.media"
}

/// A Cast v2 sender that drives Google's Default Media Receiver.
public actor ChromecastSession: CastSession {
    static let appID = "CC1AD845"
    private static let sender = "sender-0"
    private static let platform = "receiver-0"

    private let endpoint: CastEndpoint
    private let queue = DispatchQueue(label: "chromecast")
    private var connection: NWConnection?
    private var frames = CastFrameBuffer()
    private var heartbeat: Task<Void, Never>?

    private var nextRequest = 0
    private var pending: [Int: CheckedContinuation<Data, Error>] = [:]

    private var transportID: String?
    private var mediaSessionID: Int?
    private var current = PlaybackStatus()
    /// True after a successful load, so a dropped connection can be rejoined.
    private var hasMedia = false
    private var volume: Double?

    public init(endpoint: CastEndpoint) { self.endpoint = endpoint }

    // MARK: Controls

    public func load(_ item: MediaItem) async throws {
        try await connectIfNeeded()
        let transport = try await launchReceiver()

        var media: [String: Any] = [
            "contentId": item.url.absoluteString,
            "contentType": item.mimeType,
            "streamType": item.isLive ? "LIVE" : "BUFFERED",
            "metadata": ["metadataType": 0, "title": item.title],
        ]
        var request: [String: Any] = ["type": "LOAD", "autoplay": true, "currentTime": 0]
        if let format = item.segmentFormat {
            media["hlsSegmentFormat"] = format
            media["hlsVideoSegmentFormat"] = format
        }
        if let subtitle = item.subtitleURL {
            media["tracks"] = [[
                "trackId": 1, "type": "TEXT", "subtype": "SUBTITLES", "name": "Subtitles",
                "language": "en", "trackContentId": subtitle.absoluteString, "trackContentType": "text/vtt",
            ] as [String: Any]]
            request["activeTrackIds"] = [1]
        }
        request["media"] = media

        mediaSessionID = nil
        current = PlaybackStatus(state: .buffering)
        let reply = try await send(request, Namespace.media, to: transport)
        let type = reply["type"] as? String ?? ""
        guard type == "MEDIA_STATUS", mediaSessionID != nil else {
            let code = (reply["detailedErrorCode"] as? Int).map { ", code \($0)" } ?? ""
            throw CastError.rejected("The TV could not play this media (\(type)\(code)).")
        }
        hasMedia = true
    }

    public func play() async throws { try await mediaCommand(["type": "PLAY"]) }
    public func pause() async throws { try await mediaCommand(["type": "PAUSE"]) }

    public func stop() async throws {
        try await mediaCommand(["type": "STOP"])
        mediaSessionID = nil
        hasMedia = false
        current = PlaybackStatus()
    }

    public func seek(to seconds: TimeInterval) async throws {
        try await mediaCommand(["type": "SEEK", "currentTime": max(0, seconds)])
    }

    public func setVolume(_ level: Double) async throws {
        try await connectIfNeeded()
        let value = min(max(level, 0), 1)
        _ = try await send(["type": "SET_VOLUME", "volume": ["level": value]], Namespace.receiver, to: Self.platform)
        volume = value
    }

    public func status() async throws -> PlaybackStatus {
        if connection == nil { try await rejoin() }
        if let transport = transportID, let id = mediaSessionID {
            _ = try await send(["type": "GET_STATUS", "mediaSessionId": id], Namespace.media, to: transport)
        }
        var status = current
        status.volume = volume
        return status
    }

    public func disconnect() {
        hasMedia = false
        close(with: CastError.connectionFailed("Disconnected."))
    }

    // MARK: Protocol

    private func mediaCommand(_ command: [String: Any]) async throws {
        if connection == nil, hasMedia { try await rejoin() }
        guard let transport = transportID, let id = mediaSessionID else { throw CastError.noActiveMedia }
        var command = command
        command["mediaSessionId"] = id
        let reply = try await send(command, Namespace.media, to: transport)
        let type = reply["type"] as? String ?? ""
        guard type == "MEDIA_STATUS" else { throw CastError.rejected(type) }
    }

    /// Reconnects to playback that continued on the TV, e.g. after the phone slept.
    private func rejoin() async throws {
        guard hasMedia else { throw CastError.connectionFailed("The connection was closed.") }
        try await connectIfNeeded()
        _ = try await send(["type": "GET_STATUS"], Namespace.receiver, to: Self.platform)
        guard let transport = transportID else { return }   // the TV moved on; report idle
        try post(["type": "CONNECT"], Namespace.connection, to: transport)
        _ = try await send(["type": "GET_STATUS"], Namespace.media, to: transport)
    }

    private func launchReceiver() async throws -> String {
        var reply = try await send(["type": "GET_STATUS"], Namespace.receiver, to: Self.platform)
        if transportID == nil {
            reply = try await send(["type": "LAUNCH", "appId": Self.appID], Namespace.receiver, to: Self.platform)
        }
        var attempts = 0
        while transportID == nil {
            if reply["type"] as? String == "LAUNCH_ERROR" { throw CastError.rejected("The media player did not start.") }
            attempts += 1
            guard attempts <= 20 else { throw CastError.timedOut }
            try await Task.sleep(nanoseconds: 500_000_000)
            reply = try await send(["type": "GET_STATUS"], Namespace.receiver, to: Self.platform)
        }
        guard let transport = transportID else { throw CastError.timedOut }
        try post(["type": "CONNECT"], Namespace.connection, to: transport)
        return transport
    }

    private func connectIfNeeded() async throws {
        guard connection == nil else { return }

        let target: NWEndpoint
        switch endpoint {
        case .hostPort(let host, let port):
            // Certificate checks are skipped below, so only ever dial local hosts.
            guard LocalNetwork.isPrivate(host), let port = NWEndpoint.Port(rawValue: port) else {
                throw CastError.notLocalAddress(host)
            }
            target = .hostPort(host: NWEndpoint.Host(host), port: port)
        case .bonjour(let name, let type, let domain):
            target = .service(name: name, type: type, domain: domain, interface: nil)
        }

        // Cast devices present self-signed certificates that no system root vouches for.
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, done in done(true) }, queue)
        let link = NWConnection(to: target, using: NWParameters(tls: tls))

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false   // only touched on `queue`
            func finish(_ result: Result<Void, Error>) {
                guard !resumed else { return }
                resumed = true
                if case .failure = result { link.cancel() }
                continuation.resume(with: result)
            }
            link.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.success(()))
                case .failed(let error): finish(.failure(CastError.connectionFailed(error.localizedDescription)))
                case .cancelled: finish(.failure(CastError.connectionFailed("Cancelled.")))
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + 8) { finish(.failure(CastError.timedOut)) }
            link.start(queue: queue)
        }

        // Another call may have connected while we were waiting.
        guard connection == nil else { link.cancel(); return }
        connection = link
        frames = CastFrameBuffer()
        link.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                Task { await self?.close(with: CastError.connectionFailed(error.localizedDescription)) }
            }
        }
        receive(on: link)
        try post(["type": "CONNECT"], Namespace.connection, to: Self.platform)
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                try? await self?.post(["type": "PING"], Namespace.heartbeat, to: ChromecastSession.platform)
            }
        }
    }

    private func receive(on link: NWConnection) {
        link.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            Task { await self?.received(data, ended: complete || error != nil, on: link) }
        }
    }

    private func received(_ data: Data?, ended: Bool, on link: NWConnection) {
        guard link === connection else { return }
        do {
            if let data { try frames.append(data).forEach(handle) }
        } catch {
            return close(with: error)
        }
        if ended { return close(with: CastError.connectionFailed("The device closed the connection.")) }
        receive(on: link)
    }

    private func handle(_ message: CastMessage) {
        let data = Data(message.payload.utf8)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = body["type"] as? String else { return }

        switch (message.namespace, type) {
        case (Namespace.heartbeat, "PING"):
            try? post(["type": "PONG"], Namespace.heartbeat, to: message.source)
        case (Namespace.connection, "CLOSE") where message.source == transportID:
            transportID = nil
            mediaSessionID = nil
            current = PlaybackStatus()
        case (Namespace.receiver, "RECEIVER_STATUS"):
            let status = body["status"] as? [String: Any]
            let apps = status?["applications"] as? [[String: Any]] ?? []
            transportID = apps.first { $0["appId"] as? String == Self.appID }?["transportId"] as? String
            volume = (status?["volume"] as? [String: Any])?["level"] as? Double ?? volume
            if transportID == nil {
                mediaSessionID = nil
                current = PlaybackStatus()
            }
        case (Namespace.media, "MEDIA_STATUS"):
            apply(mediaStatus: (body["status"] as? [[String: Any]])?.first)
        case (Namespace.media, "ERROR"), (Namespace.media, "LOAD_FAILED"):
            current.errorCode = body["detailedErrorCode"] as? Int ?? current.errorCode
        default:
            break
        }

        if let id = body["requestId"] as? Int, let waiter = pending.removeValue(forKey: id) {
            waiter.resume(returning: data)
        }
    }

    private func apply(mediaStatus: [String: Any]?) {
        // An empty status list means "nothing new"; keep what we know.
        guard let status = mediaStatus else { return }
        if let id = status["mediaSessionId"] as? Int { mediaSessionID = id }
        current.position = status["currentTime"] as? Double ?? current.position
        if let duration = (status["media"] as? [String: Any])?["duration"] as? Double { current.duration = duration }
        switch status["playerState"] as? String {
        case "PLAYING": current.state = .playing
        case "PAUSED": current.state = .paused
        case "BUFFERING", "LOADING": current.state = .buffering
        case "IDLE":
            switch status["idleReason"] as? String {
            case "FINISHED": current.state = .finished
            case "ERROR": current.state = .failed
            default: current.state = .idle
            }
        default: break
        }
    }

    private func post(_ body: [String: Any], _ namespace: String, to destination: String) throws {
        guard let connection else { throw CastError.connectionFailed("Not connected.") }
        let json = try JSONSerialization.data(withJSONObject: body)
        let message = CastMessage(source: Self.sender, destination: destination,
                                  namespace: namespace, payload: String(decoding: json, as: UTF8.self))
        connection.send(content: message.framed(), completion: .contentProcessed { _ in })
    }

    /// Sends a request and waits for the reply carrying the same `requestId`.
    private func send(_ body: [String: Any], _ namespace: String, to destination: String) async throws -> [String: Any] {
        nextRequest += 1
        let id = nextRequest
        var body = body
        body["requestId"] = id

        let data: Data = try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do {
                try post(body, namespace, to: destination)
            } catch {
                pending.removeValue(forKey: id)?.resume(throwing: error)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                await self?.expire(id)
            }
        }
        return (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func expire(_ id: Int) {
        pending.removeValue(forKey: id)?.resume(throwing: CastError.timedOut)
    }

    private func close(with error: Error) {
        heartbeat?.cancel()
        heartbeat = nil
        connection?.cancel()
        connection = nil
        transportID = nil
        mediaSessionID = nil
        current = PlaybackStatus()
        let waiters = pending.values
        pending = [:]
        waiters.forEach { $0.resume(throwing: error) }
    }
}
