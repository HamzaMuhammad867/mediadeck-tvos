import Foundation

/// Extended-M3U channel lists (`#EXTINF … tvg-logo="…" group-title="…",Name`) and HLS detection.
enum M3UParser {
    enum ContentKind { case hlsStream, channelList }

    enum ParseError: LocalizedError {
        case unreadable
        case empty

        var errorDescription: String? {
            switch self {
            case .unreadable: return "The playlist is not readable text."
            case .empty: return "No playable http(s) entries were found in this playlist."
            }
        }
    }

    static func fetchText(_ url: URL, maxBytes: Int? = nil) async throws -> String {
        var request = URLRequest(url: url, timeoutInterval: 20)
        if let maxBytes { request.setValue("bytes=0-\(maxBytes - 1)", forHTTPHeaderField: "Range") }
        let (data, _) = try await HTTPClient.shared.data(for: request)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw ParseError.unreadable
        }
        return text
    }

    static func classify(_ text: String) -> ContentKind {
        let hlsMarkers = ["#EXT-X-TARGETDURATION", "#EXT-X-STREAM-INF", "#EXT-X-MEDIA-SEQUENCE",
                          "#EXT-X-INDEPENDENT-SEGMENTS", "#EXT-X-MEDIA:", "#EXT-X-VERSION"]
        return hlsMarkers.contains { text.contains($0) } ? .hlsStream : .channelList
    }

    /// `.m3u8` can be either an HLS stream or an IPTV-style channel list; this looks at the content.
    static func detectKind(for url: URL) async -> Bookmark.Kind? {
        guard let text = try? await fetchText(url, maxBytes: 65_536) else { return nil }
        return classify(text) == .hlsStream ? .video : .playlist
    }

    static func load(from url: URL) async throws -> [PlaylistEntry] {
        let text = try await fetchText(url)
        if classify(text) == .hlsStream {
            return [PlaylistEntry(title: url.deletingPathExtension().lastPathComponent, url: url,
                                  group: nil, logoURL: nil, tvgID: nil)]
        }
        let entries = parse(text, base: url)
        if entries.isEmpty { throw ParseError.empty }
        Diagnostics.log("Loaded playlist \(HTTPClient.redact(url)) with \(entries.count) entries")
        return entries
    }

    static func parse(_ text: String, base: URL) -> [PlaylistEntry] {
        var entries: [PlaylistEntry] = []
        var title: String?
        var group: String?
        var logo: URL?
        var tvgID: String?
        var currentGroupTag: String?

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.replacingOccurrences(of: "\u{FEFF}", with: "").trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTINF") {
                title = titleFromExtinf(line)
                group = attribute("group-title", in: line)
                tvgID = attribute("tvg-id", in: line)
                logo = attribute("tvg-logo", in: line).flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
                continue
            }
            if line.hasPrefix("#EXTGRP:") {
                currentGroupTag = String(line.dropFirst("#EXTGRP:".count)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if line.hasPrefix("#") { continue }

            if let url = URL(string: line, relativeTo: base)?.absoluteURL,
               let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                let name = (title?.isEmpty == false) ? title! : url.deletingPathExtension().lastPathComponent
                entries.append(PlaylistEntry(title: name, url: url, group: group ?? currentGroupTag,
                                             logoURL: logo, tvgID: tvgID))
            }
            title = nil; group = nil; logo = nil; tvgID = nil
        }
        return entries
    }

    private static func titleFromExtinf(_ line: String) -> String? {
        var insideQuotes = false
        for index in line.indices {
            let character = line[index]
            if character == "\"" { insideQuotes.toggle() }
            if character == ",", !insideQuotes {
                let value = line[line.index(after: index)...].trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    private static func attribute(_ name: String, in line: String) -> String? {
        guard let start = line.range(of: "\(name)=\"") else { return nil }
        let rest = line[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let value = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}
