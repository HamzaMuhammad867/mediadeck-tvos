import Foundation

struct PlexConfig: Codable, Equatable {
    var serverURL: URL
    var serverName: String
    var machineID: String
}

/// plex.tv sign-in (PIN / plex.tv/link) and server discovery.
enum PlexAuth {
    struct Pin: Decodable {
        let id: Int
        let code: String
        let authToken: String?
    }

    struct Resource: Decodable, Identifiable {
        let name: String
        let provides: String?
        let clientIdentifier: String
        let accessToken: String?
        let connections: [Connection]?
        var id: String { clientIdentifier }
    }

    struct Connection: Decodable {
        let uri: String
        let local: Bool?
        let relay: Bool?
    }

    static var identityHeaders: [String: String] {
        ["X-Plex-Product": "MediaDeck",
         "X-Plex-Version": AppInfo.version,
         "X-Plex-Client-Identifier": DeviceIdentity.id,
         "X-Plex-Platform": "tvOS",
         "X-Plex-Device": "Apple TV",
         "X-Plex-Device-Name": "MediaDeck (Apple TV)",
         "Accept": "application/json"]
    }

    static func request(_ url: URL, token: String? = nil, method: String = "GET") -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        identityHeaders.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        if let token { request.setValue(token, forHTTPHeaderField: "X-Plex-Token") }
        return request
    }

    /// Short 4-character code for https://plex.tv/link.
    static func createPin() async throws -> Pin {
        guard let url = URL(string: "https://plex.tv/api/v2/pins") else { throw HTTPError.invalidURL }
        return try await HTTPClient.shared.json(request(url, method: "POST"), as: Pin.self, retries: 1)
    }

    static func checkPin(_ id: Int) async throws -> Pin {
        guard let url = URL(string: "https://plex.tv/api/v2/pins/\(id)") else { throw HTTPError.invalidURL }
        return try await HTTPClient.shared.json(request(url), as: Pin.self, retries: 1)
    }

    static func servers(token: String) async throws -> [Resource] {
        guard let url = URL(string: "https://plex.tv/api/v2/resources?includeHttps=1&includeRelay=1") else {
            throw HTTPError.invalidURL
        }
        let resources = try await HTTPClient.shared.json(request(url, token: token), as: [Resource].self)
        return resources.filter { ($0.provides ?? "").contains("server") }
    }

    private struct IdentityEnvelope: Decodable {
        struct Container: Decodable { let machineIdentifier: String? }
        let container: Container
        enum CodingKeys: String, CodingKey { case container = "MediaContainer" }
    }

    /// Returns the machine identifier if the server answers with this token.
    static func identity(server: URL, token: String) async throws -> String {
        guard let url = URLBuilder.make(base: server, path: "/identity") else { throw HTTPError.invalidURL }
        var req = request(url, token: token)
        req.timeoutInterval = 6
        let envelope = try await HTTPClient.shared.json(req, as: IdentityEnvelope.self, retries: 0)
        return envelope.container.machineIdentifier ?? server.absoluteString
    }

    /// Tries local direct, then remote direct, then relay connections; returns the first that answers.
    static func bestConnection(for resource: Resource, token: String) async -> URL? {
        let connections = resource.connections ?? []
        let ordered = connections.filter { $0.local == true && $0.relay != true }
            + connections.filter { $0.local != true && $0.relay != true }
            + connections.filter { $0.relay == true }
        for connection in ordered {
            guard let url = URL(string: connection.uri) else { continue }
            if (try? await identity(server: url, token: token)) != nil { return url }
        }
        return nil
    }
}

/// Plex Media Server client. Direct-plays Apple-compatible files, otherwise asks the server for HLS.
final class PlexClient: MediaServerClient {
    let config: PlexConfig
    private let token: String

    var kind: MediaSourceKind { .plex }
    var displayName: String { config.serverName }
    var serverKey: String { config.machineID }

    init(config: PlexConfig, token: String) {
        self.config = config
        self.token = token
    }

    // MARK: Models

    private struct Envelope: Decodable {
        let container: Container
        enum CodingKeys: String, CodingKey { case container = "MediaContainer" }
    }

    private struct Container: Decodable {
        let directory: [Directory]?
        let metadata: [Metadata]?
        enum CodingKeys: String, CodingKey { case directory = "Directory", metadata = "Metadata" }
    }

    private struct Directory: Decodable {
        let key: String
        let title: String
        let type: String?
    }

    private struct Metadata: Decodable {
        let ratingKey: String
        let title: String?
        let type: String?
        let year: Int?
        let summary: String?
        let thumb: String?
        let parentTitle: String?
        let grandparentTitle: String?
        let index: Int?
        let parentIndex: Int?
        let viewOffset: Int?
        let duration: Int?
        let parentRatingKey: String?
        let media: [Media]?

        enum CodingKeys: String, CodingKey {
            case ratingKey, title, type, year, summary, thumb, parentTitle, grandparentTitle, index,
                 parentIndex, viewOffset, duration, parentRatingKey
            case media = "Media"
        }
    }

    private struct Media: Decodable {
        let container: String?
        let videoCodec: String?
        let audioCodec: String?
        let parts: [Part]?
        enum CodingKeys: String, CodingKey { case container, videoCodec, audioCodec, parts = "Part" }
    }

    private struct Part: Decodable {
        let key: String?
        let container: String?
        let streams: [Stream]?
        enum CodingKeys: String, CodingKey { case key, container, streams = "Stream" }
    }

    private struct Stream: Decodable {
        let streamType: Int?
        let codec: String?
        let language: String?
        let displayTitle: String?
        let key: String?
    }

    // MARK: Requests

    private func url(_ path: String, _ query: [String: String] = [:]) throws -> URL {
        var q = query
        q["X-Plex-Token"] = token
        guard let url = URLBuilder.make(base: config.serverURL, path: path, query: q) else { throw HTTPError.invalidURL }
        return url
    }

    private func get(_ path: String, _ query: [String: String] = [:]) async throws -> Container {
        let request = PlexAuth.request(try url(path, query), token: token)
        return try await HTTPClient.shared.json(request, as: Envelope.self).container
    }

    // MARK: MediaServerClient

    func libraries() async throws -> [ServerLibrary] {
        let container = try await get("/library/sections")
        return (container.directory ?? []).compactMap { directory in
            switch directory.type {
            case "movie": return ServerLibrary(id: directory.key, title: directory.title, kind: .movies)
            case "show": return ServerLibrary(id: directory.key, title: directory.title, kind: .shows)
            default: return nil
            }
        }
    }

    func items(in library: ServerLibrary) async throws -> [ServerItem] {
        try await get("/library/sections/\(library.id)/all").metadata?.map(map) ?? []
    }

    func children(of item: ServerItem) async throws -> [ServerItem] {
        try await get("/library/metadata/\(item.id)/children").metadata?.map(map) ?? []
    }

    func playback(itemID: String) async throws -> ServerPlayback {
        guard let metadata = try await get("/library/metadata/\(itemID)").metadata?.first else {
            throw HTTPError.notFound("This item")
        }
        let media = metadata.media?.first
        let part = media?.parts?.first
        let container = (part?.container ?? media?.container ?? "").lowercased()
        let video = media?.videoCodec?.lowercased()
        let audio = media?.audioCodec?.lowercased()
        let direct = ["mp4", "m4v", "mov"].contains(container)
            && (video == nil || ["h264", "hevc", "h265"].contains(video!))
            && (audio == nil || ["aac", "ac3", "eac3", "mp3", "alac", "flac"].contains(audio!))
            && part?.key != nil

        let streamURL: URL
        if direct, let key = part?.key {
            streamURL = try url(key)
        } else {
            let session = UUID().uuidString
            var query = ["path": "/library/metadata/\(itemID)", "mediaIndex": "0", "partIndex": "0",
                         "protocol": "hls", "fastSeek": "1", "directPlay": "0", "directStream": "1",
                         "directStreamAudio": "1", "videoQuality": "100", "videoResolution": "1920x1080",
                         "maxVideoBitrate": "12000", "subtitles": "auto", "session": session,
                         "X-Plex-Session-Identifier": session]
            for (key, value) in PlexAuth.identityHeaders where key.hasPrefix("X-Plex") { query[key] = value }
            streamURL = try url("/video/:/transcode/universal/start.m3u8", query)
        }

        let subtitles: [SubtitleRef] = (part?.streams ?? []).compactMap { stream in
            guard stream.streamType == 3, let key = stream.key,
                  ["srt", "vtt", "webvtt"].contains(stream.codec?.lowercased() ?? ""),
                  let subURL = try? url(key) else { return nil }
            return SubtitleRef(label: stream.displayTitle ?? stream.language ?? "Subtitle", url: subURL)
        }

        let mapped = map(metadata)
        Diagnostics.log("Plex play \(metadata.title ?? itemID): \(direct ? "direct" : "HLS transcode") [\(container) \(video ?? "?")/\(audio ?? "?")]")
        return ServerPlayback(url: streamURL, title: mapped.title, subtitle: mapped.subtitle,
                              imageURL: mapped.imageURL, resumeSeconds: mapped.resumeSeconds,
                              durationSeconds: mapped.durationSeconds, subtitles: subtitles,
                              isTranscoded: !direct)
    }

    func reportProgress(itemID: String, seconds: Double, duration: Double) async {
        let timeMs = String(Int(max(seconds, 0) * 1000))
        let durationMs = String(Int(max(duration, 0) * 1000))
        do {
            let timeline = try url("/:/timeline", ["ratingKey": itemID, "key": "/library/metadata/\(itemID)",
                                                   "state": "stopped", "time": timeMs, "duration": durationMs])
            _ = try await HTTPClient.shared.data(for: PlexAuth.request(timeline, token: token), retries: 1)
            if duration > 0, seconds / duration > 0.95 {
                let scrobble = try url("/:/scrobble", ["key": itemID, "identifier": "com.plexapp.plugins.library"])
                _ = try await HTTPClient.shared.data(for: PlexAuth.request(scrobble, token: token), retries: 1)
            }
        } catch {
            Diagnostics.log("Plex progress report failed: \(error.localizedDescription)", level: .warning)
        }
    }

    // MARK: Mapping

    private func map(_ metadata: Metadata) -> ServerItem {
        let kind: ServerItemKind
        switch metadata.type {
        case "movie": kind = .movie
        case "show": kind = .series
        case "season": kind = .season
        case "episode": kind = .episode
        case "clip": kind = .video
        default: kind = .other
        }
        var subtitle: String?
        switch kind {
        case .episode:
            let code = "S\(metadata.parentIndex ?? 0)E\(metadata.index ?? 0)"
            subtitle = [code, metadata.grandparentTitle].compactMap { $0 }.joined(separator: " · ")
        case .season: subtitle = metadata.parentTitle
        default: subtitle = metadata.year.map(String.init)
        }
        let image = metadata.thumb.flatMap {
            try? url("/photo/:/transcode", ["width": "320", "height": "480", "minSize": "1", "upscale": "1", "url": $0])
        }
        return ServerItem(id: metadata.ratingKey, title: metadata.title ?? "Untitled", kind: kind,
                          subtitle: subtitle, overview: metadata.summary, imageURL: image,
                          parentID: metadata.parentRatingKey,
                          resumeSeconds: Double(metadata.viewOffset ?? 0) / 1000,
                          durationSeconds: Double(metadata.duration ?? 0) / 1000)
    }
}
