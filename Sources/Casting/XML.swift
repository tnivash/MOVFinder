import Foundation

extension String {
    public var xmlEscaped: String {
        var s = replacingOccurrences(of: "&", with: "&amp;")
        for (raw, escaped) in [("<", "&lt;"), (">", "&gt;"), ("\"", "&quot;"), ("'", "&apos;")] {
            s = s.replacingOccurrences(of: raw, with: escaped)
        }
        return s
    }
}

/// Collects the text of the first element with each local name.
final class FlatXML: NSObject, XMLParserDelegate {
    private var values: [String: String] = [:]
    private var text = ""

    static func values(in data: Data) -> [String: String] {
        let delegate = FlatXML()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        parser.parse()
        return delegate.values
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) { text = "" }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if values[name] == nil { values[name] = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        text = ""
    }
}
