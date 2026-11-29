import Foundation

/// Parses a UPnP device description and picks the (possibly embedded) media renderer.
public final class DeviceDescription: NSObject, XMLParserDelegate {
    private struct Node {
        var fields: [String: String] = [:]
        var services: [(type: String, control: String)] = []
    }

    private var stack: [Node] = []
    private var finished: [Node] = []
    private var service: [String: String]?
    private var urlBase: String?
    private var text = ""

    public static func device(from data: Data, location: URL) -> CastDevice? {
        let delegate = DeviceDescription()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { return nil }

        let base = delegate.urlBase.flatMap { URL(string: $0) } ?? location
        func resolve(_ node: Node, _ kind: String) -> URL? {
            guard let path = node.services.first(where: { $0.type.contains(":service:\(kind):") })?.control,
                  let url = URL(string: path, relativeTo: base)?.absoluteURL,
                  let host = url.host, LocalNetwork.isPrivate(host) else { return nil }
            return url
        }

        for node in delegate.finished {
            guard let transport = resolve(node, "AVTransport") else { continue }
            return CastDevice(
                id: node.fields["UDN"] ?? location.absoluteString,
                name: node.fields["friendlyName"] ?? location.host ?? "Media renderer",
                model: node.fields["modelName"],
                connection: .dlna(DLNAServices(avTransport: transport,
                                               renderingControl: resolve(node, "RenderingControl"))))
        }
        return nil
    }

    public static func fetch(_ location: URL) async throws -> CastDevice {
        var request = URLRequest(url: location)
        request.timeoutInterval = 5
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let device = device(from: data, location: location) else {
            throw CastError.rejected("No media renderer found at \(location.absoluteString).")
        }
        return device
    }

    public func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                       qualifiedName: String?, attributes: [String: String]) {
        text = ""
        if name == "device" { stack.append(Node()) }
        if name == "service" { service = [:] }
    }

    public func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    public func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        switch name {
        case "device":
            if let node = stack.popLast() { finished.append(node) }
        case "service":
            if let s = service, let type = s["serviceType"], let control = s["controlURL"], !stack.isEmpty {
                stack[stack.count - 1].services.append((type, control))
            }
            service = nil
        case "URLBase":
            urlBase = value
        default:
            if service != nil {
                service?[name] = value
            } else if ["friendlyName", "modelName", "UDN"].contains(name), !stack.isEmpty {
                stack[stack.count - 1].fields[name] = value
            }
        }
    }
}
