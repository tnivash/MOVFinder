import Foundation

/// UPnP discovery.
///
/// iOS blocks multicast unless Apple grants the multicast entitlement, so in
/// addition to the multicast search we send the same M-SEARCH by unicast to each
/// host on the local subnet.
public enum SSDP {
    public static let searchTarget = "urn:schemas-upnp-org:service:AVTransport:1"

    public static func searchMessage(host: String) -> String {
        "M-SEARCH * HTTP/1.1\r\nHOST: \(host):1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: \(searchTarget)\r\n\r\n"
    }

    /// Returns the description URL from a search response, if it points at a local host.
    public static func location(fromResponse text: String) -> URL? {
        let lines = text.components(separatedBy: "\r\n")
        guard let status = lines.first, status.hasPrefix("HTTP/1.1 200") else { return nil }
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"),
                  line[..<colon].lowercased() == "location" else { continue }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard let url = URL(string: value), url.scheme == "http",
                  let host = url.host, LocalNetwork.isPrivate(host) else { return nil }
            return url
        }
        return nil
    }

    public static func search(timeout: TimeInterval = 4) async -> Set<URL> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: blockingSearch(timeout: timeout))
            }
        }
    }

    private static func blockingSearch(timeout: TimeInterval) -> Set<URL> {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        defer { close(fd) }
        var wait = timeval(tv_sec: 0, tv_usec: 20_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))

        var hosts = ["239.255.255.250"]
        if let net = LocalNetwork.interface() {
            hosts += LocalNetwork.subnetHosts(address: net.address, netmask: net.netmask)
        }

        var found = Set<URL>()
        var buffer = [UInt8](repeating: 0, count: 4096)
        func drain() {
            let n = recv(fd, &buffer, buffer.count, 0)
            if n > 0, let url = location(fromResponse: String(decoding: buffer[0..<n], as: UTF8.self)) {
                found.insert(url)
            }
        }
        func send(to host: String) {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(1900).bigEndian
            guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return }
            let data = Array(searchMessage(host: host).utf8)
            // Failures (e.g. multicast without entitlement, unreachable host) are expected.
            _ = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, data, data.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        let deadline = Date().addingTimeInterval(timeout)
        for _ in 0..<2 {
            for (index, host) in hosts.enumerated() {
                send(to: host)
                if index % 8 == 7 { drain() }
            }
        }
        while Date() < deadline { drain() }
        return found
    }
}
