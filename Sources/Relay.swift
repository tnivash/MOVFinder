import Foundation
import Network

/// What a website expects to receive before it hands out a video.
struct SiteAccess: Sendable {
    var referer: URL?
    var userAgent: String?
    var cookies: [HTTPCookie] = []

    func request(for url: URL, method: String = "GET", range: String? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.httpShouldHandleCookies = false
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let userAgent { request.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
        if let referer {
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
            if let scheme = referer.scheme, let host = referer.host, host != url.host {
                let port = referer.port.map { ":\($0)" } ?? ""
                request.setValue("\(scheme)://\(host)\(port)", forHTTPHeaderField: "Origin")
            }
        }
        // Only the cookies that belong to this address.
        let host = url.host?.lowercased() ?? ""
        let mine = cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            let bare = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
            let hostMatches = host == bare || (domain.hasPrefix(".") && host.hasSuffix("." + bare))
            return hostMatches && url.path.hasPrefix(cookie.path == "/" ? "" : cookie.path)
                && (!cookie.isSecure || url.scheme == "https")
        }
        if !mine.isEmpty {
            request.setValue(mine.map { "\($0.name)=\($0.value)" }.joined(separator: "; "),
                             forHTTPHeaderField: "Cookie")
        }
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        return request
    }
}

/// Passes a video from its website to the TV through this phone. The website sees the
/// same headers the browser sent, and the TV gets the permissions it needs.
/// All state is touched on `queue` only.
final class Relay: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Entry { let url: URL; let access: SiteAccess }

    private final class Transfer {
        let connection: NWConnection
        let access: SiteAccess
        var response: HTTPURLResponse?
        var headSent = false
        /// Filled instead of streaming when the answer is a playlist to rewrite.
        var playlist: Data?
        init(_ connection: NWConnection, _ access: SiteAccess) {
            self.connection = connection
            self.access = access
        }
    }

    private let queue = DispatchQueue(label: "relay", qos: .userInitiated)
    /// Addresses are unguessable, so nothing else on the network can use the phone.
    private let token = UUID().uuidString.lowercased()
    private var listener: NWListener?
    private var entries: [String: Entry] = [:]
    private var names: [String: String] = [:]
    private var transfers: [Int: Transfer] = [:]
    private var host = ""
    private lazy var session: URLSession = {
        let operations = OperationQueue()
        operations.underlyingQueue = queue
        operations.maxConcurrentOperationCount = 1
        return URLSession(configuration: .ephemeral, delegate: self, delegateQueue: operations)
    }()

    /// `host` is the address the TV uses to reach this phone.
    func start(host: String) async throws {
        if queue.sync(execute: { listener != nil }) { return }
        let listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            connection.start(queue: self.queue)
            self.read(connection, buffer: Data())
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                switch state {
                case .ready where !resumed:
                    resumed = true
                    self?.listener = listener
                    self?.host = host
                    continuation.resume()
                case .failed(let error):
                    listener?.cancel()
                    // iOS can close the socket while the app is suspended.
                    if self?.listener === listener { self?.listener = nil }
                    if !resumed {
                        resumed = true
                        continuation.resume(throwing: error)
                    }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            self.transfers.values.forEach { $0.connection.cancel() }
            self.transfers = [:]
            self.entries = [:]
            self.names = [:]
        }
    }

    /// The address under which the TV can fetch `url`.
    func publish(_ url: URL, access: SiteAccess, isPlaylist: Bool = false) -> URL? {
        queue.sync { address(for: url, access: access, isPlaylist: isPlaylist) }
    }

    private func address(for url: URL, access: SiteAccess, isPlaylist: Bool = false) -> URL? {
        guard let port = listener?.port?.rawValue else { return nil }
        // A live playlist lists the same addresses again and again.
        let id = names[url.absoluteString] ?? String(entries.count + 1)
        names[url.absoluteString] = id
        entries[id] = Entry(url: url, access: access)
        let ext = isPlaylist ? "m3u8" : url.pathExtension.filter { $0.isLetter || $0.isNumber }
        return URL(string: "http://\(host):\(port)/r/\(token)/\(id)/media\(ext.isEmpty ? "" : "." + ext)")
    }

    /// Points every address inside an HLS playlist somewhere else.
    static func rewrite(_ playlist: String, base: URL, to map: (URL) -> URL?) -> String {
        func moved(_ text: String) -> String {
            guard let url = URL(string: text, relativeTo: base)?.absoluteURL,
                  url.scheme?.hasPrefix("http") == true, let new = map(url) else { return text }
            return new.absoluteString
        }
        return playlist.components(separatedBy: "\n").map { raw in
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { return line }
            if !line.hasPrefix("#") { return moved(line) }
            // Tags such as keys and audio tracks carry URI="...".
            guard let start = line.range(of: "URI=\""),
                  let end = line.range(of: "\"", range: start.upperBound..<line.endIndex) else { return line }
            return line.replacingCharacters(in: start.upperBound..<end.lowerBound,
                                            with: moved(String(line[start.upperBound..<end.lowerBound])))
        }.joined(separator: "\n")
    }

    // MARK: The TV's side

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.respond(connection, head: String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if complete || error != nil || buffer.count > 32_768 {
                connection.cancel()
            } else {
                self.read(connection, buffer: buffer)
            }
        }
    }

    private func respond(_ connection: NWConnection, head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        guard request.count == 3 else { return finish(connection, "400 Bad Request") }
        let method = String(request[0])
        if method == "OPTIONS" { return finish(connection, "204 No Content") }
        guard method == "GET" || method == "HEAD" else { return finish(connection, "405 Method Not Allowed") }

        let path = request[1].split(separator: "/")
        guard path.count == 4, path[0] == "r", path[1] == token, let entry = entries[String(path[2])] else {
            return finish(connection, "404 Not Found")
        }
        let isPlaylist = path[3].hasSuffix(".m3u8")
        let range = isPlaylist ? nil : lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }
            .map { $0.dropFirst(6).trimmingCharacters(in: .whitespaces) }

        let task = session.dataTask(with: entry.access.request(for: entry.url, method: method, range: range))
        transfers[task.taskIdentifier] = Transfer(connection, entry.access)
        connection.stateUpdateHandler = { state in
            if case .failed = state { task.cancel() }
        }
        task.resume()
    }

    private static let permissions = [
        "Connection: close", "Access-Control-Allow-Origin: *", "Access-Control-Allow-Headers: *",
        "Access-Control-Expose-Headers: Content-Range, Content-Length",
    ]

    private func head(_ status: String, _ headers: [String]) -> Data {
        Data((["HTTP/1.1 \(status)"] + headers + Self.permissions)
            .joined(separator: "\r\n").appending("\r\n\r\n").utf8)
    }

    private func finish(_ connection: NWConnection, _ status: String, body: Data = Data(), type: String? = nil) {
        var headers = ["Content-Length: \(body.count)"]
        if let type { headers.append("Content-Type: \(type)") }
        connection.send(content: head(status, headers) + body, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: The website's side

    /// Video servers often mislabel files, and the TV is strict about types.
    private static func contentType(_ response: HTTPURLResponse) -> String {
        switch response.url?.pathExtension.lowercased() {
        case "ts": return "video/mp2t"
        case "mp4", "m4s", "m4v", "mov": return "video/mp4"
        case "aac": return "audio/aac"
        case "vtt": return "text/vtt"
        default: return response.mimeType ?? "application/octet-stream"
        }
    }

    private func sendHead(_ transfer: Transfer) {
        guard !transfer.headSent, let response = transfer.response else { return }
        transfer.headSent = true
        var headers = ["Content-Type: \(Self.contentType(response))", "Accept-Ranges: bytes"]
        if response.expectedContentLength >= 0 { headers.append("Content-Length: \(response.expectedContentLength)") }
        if let range = response.value(forHTTPHeaderField: "Content-Range") { headers.append("Content-Range: \(range)") }
        let reason = response.statusCode == 206 ? "Partial Content" : response.statusCode == 200 ? "OK" : "Error"
        transfer.connection.send(content: head("\(response.statusCode) \(reason)", headers),
                                 completion: .contentProcessed { _ in })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let transfer = transfers[task.taskIdentifier], let url = newRequest.url else {
            return completionHandler(newRequest)
        }
        // Rebuilt so cookies never follow to another website.
        completionHandler(transfer.access.request(
            for: url, method: task.originalRequest?.httpMethod ?? "GET",
            range: task.originalRequest?.value(forHTTPHeaderField: "Range")))
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        transfers[dataTask.taskIdentifier]?.response = response as? HTTPURLResponse
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let transfer = transfers[dataTask.taskIdentifier], let response = transfer.response else { return }
        if transfer.playlist != nil {
            transfer.playlist?.append(data)
            if (transfer.playlist?.count ?? 0) > 5_000_000 { dataTask.cancel() }
            return
        }
        let looksLikeList = response.mimeType?.lowercased().contains("mpegurl") == true
            || data.starts(with: Data("#EXTM3U".utf8))
        if !transfer.headSent && response.statusCode == 200 && looksLikeList {
            transfer.playlist = data
            return
        }
        sendHead(transfer)
        // Wait until the TV has taken this piece before fetching more.
        dataTask.suspend()
        transfer.connection.send(content: data, completion: .contentProcessed { error in
            if error == nil { dataTask.resume() } else { dataTask.cancel() }
        })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let transfer = transfers.removeValue(forKey: task.taskIdentifier) else { return }
        if let data = transfer.playlist, error == nil, let base = transfer.response?.url {
            let text = Self.rewrite(String(decoding: data, as: UTF8.self), base: base) {
                address(for: $0, access: transfer.access)
            }
            finish(transfer.connection, "200 OK", body: Data(text.utf8), type: "application/x-mpegURL")
        } else if transfer.response == nil {
            finish(transfer.connection, "502 Bad Gateway")
        } else if error != nil {
            transfer.connection.cancel()
        } else {
            sendHead(transfer)
            transfer.connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                                     completion: .contentProcessed { _ in transfer.connection.cancel() })
        }
    }
}
