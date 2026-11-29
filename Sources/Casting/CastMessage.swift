import Foundation

/// The `CastMessage` protobuf used by the Cast v2 protocol (string payloads only).
public struct CastMessage: Equatable, Sendable {
    public var source: String
    public var destination: String
    public var namespace: String
    public var payload: String

    public init(source: String, destination: String, namespace: String, payload: String) {
        self.source = source
        self.destination = destination
        self.namespace = namespace
        self.payload = payload
    }

    public func encoded() -> Data {
        var data = Data()
        func varint(_ value: UInt64) {
            var v = value
            while v >= 0x80 { data.append(UInt8(v & 0x7F) | 0x80); v >>= 7 }
            data.append(UInt8(v))
        }
        func string(_ field: UInt64, _ value: String) {
            varint(field << 3 | 2)
            varint(UInt64(value.utf8.count))
            data.append(contentsOf: value.utf8)
        }
        varint(1 << 3); varint(0)          // protocol_version = CASTV2_1_0
        string(2, source)
        string(3, destination)
        string(4, namespace)
        varint(5 << 3); varint(0)          // payload_type = STRING
        string(6, payload)
        return data
    }

    /// Length-prefixed form sent on the wire.
    public func framed() -> Data {
        let body = encoded()
        var length = UInt32(body.count).bigEndian
        return Data(bytes: &length, count: 4) + body
    }

    public init?(decoding data: Data) {
        let bytes = [UInt8](data)
        var index = 0
        func varint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while index < bytes.count, shift < 64 {
                let byte = bytes[index]; index += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return result }
                shift += 7
            }
            return nil
        }
        var strings: [UInt64: String] = [:]
        while index < bytes.count {
            guard let key = varint() else { return nil }
            switch key & 7 {
            case 0:
                guard varint() != nil else { return nil }
            case 2:
                guard let length = varint(), length <= UInt64(bytes.count - index) else { return nil }
                strings[key >> 3] = String(decoding: bytes[index..<index + Int(length)], as: UTF8.self)
                index += Int(length)
            default:
                return nil
            }
        }
        guard let source = strings[2], let destination = strings[3], let namespace = strings[4] else { return nil }
        self.init(source: source, destination: destination, namespace: namespace, payload: strings[6] ?? "")
    }
}

/// Reassembles length-prefixed messages from a TCP stream.
public struct CastFrameBuffer {
    public static let maximumLength = 1 << 20
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) throws -> [CastMessage] {
        buffer.append(data)
        var messages: [CastMessage] = []
        while buffer.count >= 4 {
            let length = buffer.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length <= Self.maximumLength else { throw CastError.rejected("Oversized message.") }
            guard buffer.count >= 4 + length else { break }
            let body = buffer.dropFirst(4).prefix(length)
            if let message = CastMessage(decoding: Data(body)) { messages.append(message) }
            buffer = Data(buffer.dropFirst(4 + length))
        }
        return messages
    }
}
