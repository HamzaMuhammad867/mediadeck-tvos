import Foundation
import CoreGraphics

enum MediaSourceKind: String, Codable {
    case url
    case jellyfin
    case plex

    var label: String {
        switch self {
        case .url: return "Link"
        case .jellyfin: return "Jellyfin"
        case .plex: return "Plex"
        }
    }
}

/// A stable reference to anything playable. Stored in history and favorites.
struct MediaRef: Codable, Hashable, Identifiable {
    var key: String
    var title: String
    var subtitle: String?
    var imageURL: URL?
    var source: MediaSourceKind
    var url: URL?
    var subtitleURL: URL?
    var itemID: String?

    var id: String { key }

    static func forURL(_ url: URL, title: String, subtitle: String? = nil,
                       imageURL: URL? = nil, subtitleURL: URL? = nil) -> MediaRef {
        MediaRef(key: url.absoluteString, title: title, subtitle: subtitle, imageURL: imageURL,
                 source: .url, url: url, subtitleURL: subtitleURL, itemID: nil)
    }
}

struct WatchRecord: Codable, Hashable, Identifiable {
    var ref: MediaRef
    var position: Double
    var duration: Double
    var lastPlayed: Date

    var id: String { ref.key }

    var fraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    /// Partially watched on-demand content. Live streams (no duration) are excluded.
    var isInProgress: Bool { duration > 0 && fraction > 0.02 && fraction < 0.95 }
}

struct SubtitleRef: Hashable, Identifiable {
    let id = UUID()
    let label: String
    let url: URL
}

enum QualityPreset: String, Codable, CaseIterable, Identifiable {
    case auto, p1080, p720, p480

    var id: String { rawValue }

    var label: String {
        switch self {
        case .auto: return "Automatic"
        case .p1080: return "1080p (up to 8 Mbps)"
        case .p720: return "720p (up to 4 Mbps)"
        case .p480: return "480p (up to 1.5 Mbps)"
        }
    }

    var peakBitRate: Double {
        switch self {
        case .auto: return 0
        case .p1080: return 8_000_000
        case .p720: return 4_000_000
        case .p480: return 1_500_000
        }
    }

    var maxResolution: CGSize {
        switch self {
        case .auto: return .zero
        case .p1080: return CGSize(width: 1920, height: 1080)
        case .p720: return CGSize(width: 1280, height: 720)
        case .p480: return CGSize(width: 854, height: 480)
        }
    }
}

enum BufferPreset: String, Codable, CaseIterable, Identifiable {
    case automatic, short, long

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: return "Automatic (recommended)"
        case .short: return "Low latency (15 s)"
        case .long: return "Stable (60 s, uses more memory)"
        }
    }

    var seconds: Double {
        switch self {
        case .automatic: return 0
        case .short: return 15
        case .long: return 60
        }
    }
}

enum SubtitleSize: String, Codable, CaseIterable, Identifiable {
    case small, medium, large

    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    var points: CGFloat {
        switch self {
        case .small: return 38
        case .medium: return 48
        case .large: return 60
        }
    }
}

enum AppTab: String, Codable, CaseIterable, Identifiable {
    case home, library, servers, add, settings

    var id: String { rawValue }

    var label: String {
        switch self {
        case .home: return "Home"
        case .library: return "Library"
        case .servers: return "Servers"
        case .add: return "Add"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house"
        case .library: return "square.grid.2x2"
        case .servers: return "server.rack"
        case .add: return "plus.circle"
        case .settings: return "gearshape"
        }
    }
}

enum StartupScreen: String, Codable, CaseIterable, Identifiable {
    case home, library, servers, lastUsed

    var id: String { rawValue }

    var label: String {
        switch self {
        case .home: return "Home"
        case .library: return "Library"
        case .servers: return "Servers"
        case .lastUsed: return "Last used screen"
        }
    }
}

/// Everything the player needs for one viewing session.
struct PlaybackRequest: Identifiable {
    let id = UUID()
    let ref: MediaRef
    let url: URL
    let startAt: Double?
    let subtitles: [SubtitleRef]
    let autoSelectSubtitle: Bool
    let skipPreflight: Bool
    let reporter: (@MainActor (Double, Double) -> Void)?
}

// MARK: Media servers

enum LibraryKind: String, Hashable {
    case movies, shows, mixed, unsupported

    var symbol: String {
        switch self {
        case .movies: return "film.stack"
        case .shows: return "tv"
        case .mixed, .unsupported: return "folder"
        }
    }
}

struct ServerLibrary: Identifiable, Hashable {
    let id: String
    let title: String
    let kind: LibraryKind
}

enum ServerItemKind: String, Hashable {
    case movie, series, season, episode, folder, video, other

    var isContainer: Bool { self == .series || self == .season || self == .folder }

    var symbol: String {
        switch self {
        case .movie: return "film"
        case .series, .season: return "tv"
        case .episode, .video: return "play.rectangle"
        case .folder: return "folder"
        case .other: return "questionmark.square"
        }
    }
}

struct ServerItem: Identifiable, Hashable {
    let id: String
    let title: String
    let kind: ServerItemKind
    let subtitle: String?
    let overview: String?
    let imageURL: URL?
    let parentID: String?
    let resumeSeconds: Double
    let durationSeconds: Double

    var progress: Double? {
        guard durationSeconds > 0, resumeSeconds > 0 else { return nil }
        return min(resumeSeconds / durationSeconds, 1)
    }
}

struct ServerPlayback {
    let url: URL
    let title: String
    let subtitle: String?
    let imageURL: URL?
    let resumeSeconds: Double
    let durationSeconds: Double
    let subtitles: [SubtitleRef]
    let isTranscoded: Bool
}

protocol MediaServerClient: AnyObject {
    var kind: MediaSourceKind { get }
    var displayName: String { get }
    var serverKey: String { get }
    func libraries() async throws -> [ServerLibrary]
    func items(in library: ServerLibrary) async throws -> [ServerItem]
    func children(of item: ServerItem) async throws -> [ServerItem]
    func playback(itemID: String) async throws -> ServerPlayback
    func reportProgress(itemID: String, seconds: Double, duration: Double) async
}

extension MediaServerClient {
    func mediaRef(for item: ServerItem) -> MediaRef {
        MediaRef(key: "\(kind.rawValue):\(serverKey):\(item.id)", title: item.title, subtitle: item.subtitle,
                 imageURL: item.imageURL, source: kind, url: nil, subtitleURL: nil, itemID: item.id)
    }
}

enum TimeText {
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
