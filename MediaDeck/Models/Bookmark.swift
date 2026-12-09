import Foundation

/// A saved entry in the library: either a single playable stream or an M3U channel list.
struct Bookmark: Identifiable, Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case video
        case playlist

        var id: String { rawValue }

        var label: String {
            switch self {
            case .video: return "Video / stream"
            case .playlist: return "Channel list (M3U)"
            }
        }

        var symbol: String {
            switch self {
            case .video: return "play.rectangle.fill"
            case .playlist: return "list.bullet.rectangle.fill"
            }
        }
    }

    var id = UUID()
    var title: String
    var url: URL
    var kind: Kind
    var addedAt = Date()
    /// Optional external SRT/VTT subtitle file for single videos.
    var subtitleURL: URL?

    var ref: MediaRef {
        MediaRef.forURL(url, title: title, subtitle: url.host, subtitleURL: subtitleURL)
    }

    /// `.m3u` is a channel list. `.m3u8` is usually HLS, but can also be a channel list;
    /// AddView confirms by inspecting the content.
    static func guessKind(for url: URL) -> Kind {
        url.pathExtension.lowercased() == "m3u" ? .playlist : .video
    }

    /// Accepts only absolute http(s) URLs with a host.
    static func validatedURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else { return nil }
        return url
    }
}

/// One channel parsed from an M3U list.
struct PlaylistEntry: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let url: URL
    let group: String?
    let logoURL: URL?
    let tvgID: String?
}
