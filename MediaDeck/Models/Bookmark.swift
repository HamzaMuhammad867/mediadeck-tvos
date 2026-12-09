import Foundation

/// A saved entry in the library: either a single playable stream or an M3U playlist.
struct Bookmark: Identifiable, Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case video
        case playlist

        var id: String { rawValue }

        var label: String {
            switch self {
            case .video: return "Video / stream"
            case .playlist: return "M3U playlist"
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

    /// `.m3u` is a plain playlist of links; `.m3u8` is normally an HLS stream AVPlayer plays directly.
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

/// One line item parsed from an M3U playlist.
struct PlaylistEntry: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let url: URL
    let group: String?
}

/// What the full-screen player is asked to show.
struct PlayableItem: Identifiable {
    let id = UUID()
    let title: String
    let url: URL
}
