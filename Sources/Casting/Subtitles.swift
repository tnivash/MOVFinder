import Foundation

public enum Subtitles {
    /// Decodes subtitle files, which are often not UTF-8.
    public static func text(from data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
    }

    /// Converts SubRip (or passes through WebVTT) to WebVTT, which Cast receivers require.
    public static func webVTT(from source: String) -> String {
        var text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        if text.hasPrefix("WEBVTT") { return text }
        let lines = text.components(separatedBy: "\n").map { line -> String in
            // Only timing lines use a comma as the decimal separator.
            line.contains("-->") ? line.replacingOccurrences(of: ",", with: ".") : line
        }
        return "WEBVTT\n\n" + lines.joined(separator: "\n")
    }
}
