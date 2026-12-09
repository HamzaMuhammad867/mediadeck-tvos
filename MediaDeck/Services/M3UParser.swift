import Foundation

/// Minimal extended-M3U reader: `#EXTINF:<duration> key="value" ...,<Title>` followed by a URL line.
enum M3UParser {
    enum ParseError: LocalizedError {
        case http(Int)
        case unreadable
        case empty

        var errorDescription: String? {
            switch self {
            case .http(let code): return "The server answered with HTTP \(code)."
            case .unreadable: return "The playlist is not readable text."
            case .empty: return "No playable http(s) entries were found in this playlist."
            }
        }
    }

    static func load(from url: URL) async throws -> [PlaylistEntry] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ParseError.http(http.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else {
            throw ParseError.unreadable
        }
        let entries = parse(text, base: url)
        if entries.isEmpty { throw ParseError.empty }
        return entries
    }

    static func parse(_ text: String, base: URL) -> [PlaylistEntry] {
        var entries: [PlaylistEntry] = []
        var pendingTitle: String?
        var pendingGroup: String?

        for raw in text.components(separatedBy: .newlines) {
            let line = raw
                .replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if line.hasPrefix("#EXTINF") {
                pendingTitle = title(fromExtinf: line)
                pendingGroup = attribute("group-title", in: line)
                continue
            }
            if line.hasPrefix("#") { continue }

            if let url = URL(string: line, relativeTo: base)?.absoluteURL,
               let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                let name = (pendingTitle?.isEmpty == false) ? pendingTitle! : url.lastPathComponent
                entries.append(PlaylistEntry(title: name, url: url, group: pendingGroup))
            }
            pendingTitle = nil
            pendingGroup = nil
        }
        return entries
    }

    /// The title is whatever follows the first comma that is not inside quotes.
    private static func title(fromExtinf line: String) -> String? {
        var insideQuotes = false
        for index in line.indices {
            let ch = line[index]
            if ch == "\"" { insideQuotes.toggle() }
            if ch == ",", !insideQuotes {
                let title = line[line.index(after: index)...].trimmingCharacters(in: .whitespaces)
                return title.isEmpty ? nil : title
            }
        }
        return nil
    }

    private static func attribute(_ name: String, in line: String) -> String? {
        guard let start = line.range(of: "\(name)=\"") else { return nil }
        let rest = line[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let value = String(rest[..<end])
        return value.isEmpty ? nil : value
    }
}
