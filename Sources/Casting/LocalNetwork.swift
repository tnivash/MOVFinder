import Foundation

public enum LocalNetwork {
    /// IPv4 address and netmask of the Wi-Fi / Ethernet interface.
    public static func interface() -> (address: String, netmask: String)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }

        var found: [(name: String, address: String, netmask: String)] = []
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = ptr.pointee
            guard let addr = entry.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  let mask = entry.ifa_netmask,
                  entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0
            else { continue }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") else { continue }
            let ip = string(from: addr)
            if isPrivate(ip) { found.append((name, ip, string(from: mask))) }
        }
        let best = found.sorted { $0.name < $1.name }.first
        return best.map { ($0.address, $0.netmask) }
    }

    private static func string(from addr: UnsafeMutablePointer<sockaddr>) -> String {
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST)
        return String(cString: buffer)
    }

    static func octets(_ ip: String) -> [UInt8]? {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        let values = parts.compactMap { UInt8($0) }
        return parts.count == 4 && values.count == 4 ? values : nil
    }

    /// True for loopback, RFC 1918, link-local addresses and `.local` names.
    public static func isPrivate(_ host: String) -> Bool {
        if host == "localhost" || host.lowercased().hasSuffix(".local") { return true }
        guard let o = octets(host) else { return false }
        switch (o[0], o[1]) {
        case (10, _), (127, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
    }

    /// Host addresses to probe. Never wider than a /24 around our own address.
    public static func subnetHosts(address: String, netmask: String) -> [String] {
        guard let a = octets(address), let m = octets(netmask) else { return [] }
        let hostMask = m[0] == 255 && m[1] == 255 && m[2] == 255 ? m[3] : 0
        let network = a[3] & hostMask
        let last = Int(network) + Int(~hostMask)
        guard last - Int(network) > 1 else { return [] }
        return ((Int(network) + 1)..<last).map { "\(a[0]).\(a[1]).\(a[2]).\($0)" }
    }
}
