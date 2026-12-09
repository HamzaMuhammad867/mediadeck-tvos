import Foundation

struct JellyfinConfig: Codable, Equatable {
    var serverURL: URL
    var userID: String
    var userName: String
    var serverName: String
    var serverID: String
}

/// Jellyfin REST client (10.8+). Direct-plays MP4/MOV with Apple-friendly codecs; everything else is
/// requested as an HLS transcode (H.264 + AAC/AC-3, max 1080p) that AVPlayer can play.
final class JellyfinClient: MediaServerClient {
    let config: JellyfinConfig
    private let token: String

    var kind: MediaSourceKind { .jellyfin }
    var displayName: String { config.serverName }
    var serverKey: String { config.serverID }

    init(config: JellyfinConfig, token: String) {
        self.config = config
        self.token = token
    }

    // MARK: Authentication

    static func authorizationHeader(token: String?) -> String {
        var value = "MediaBrowser Client=\"MediaDeck\", Device=\"Apple TV\", DeviceId=\"\(DeviceIdentity.id)\", Version=\"\(AppInfo.version)\""
        if let token { value += ", Token=\"\(token)\"" }
        return value
    }

    private struct PublicInfo: Decodable {
        let serverName: String?
        let id: String?
        let version: String?
    }

    private struct AuthResult: Decodable {
        struct User: Decodable { let id: String; let name: String? }
        let accessToken: String
        let user: User
        let serverId: String?
    }

    static func signIn(server: String, username: String, password: String) async throws -> (JellyfinConfig, String) {
        guard let base = URLBuilder.normalizeServer(server),
              let infoURL = URLBuilder.make(base: base, path: "/System/Info/Public"),
              let authURL = URLBuilder.make(base: base, path: "/Users/AuthenticateByName") else {
            throw HTTPError.invalidURL
        }
        let info = try await HTTPClient.shared.json(URLRequest(url: infoURL), as: PublicInfo.self,
                                                   decoder: .pascalCase, retries: 1)
        var request = URLRequest(url: authURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let header = authorizationHeader(token: nil)
        request.setValue(header, forHTTPHeaderField: "Authorization")
        request.setValue(header, forHTTPHeaderField: "X-Emby-Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["Username": username, "Pw": password])
        let result: AuthResult
        do {
            result = try await HTTPClient.shared.json(request, as: AuthResult.self, decoder: .pascalCase, retries: 0)
        } catch HTTPError.status(let code, _) where code == 401 {
            throw HTTPError.message("Wrong username or password.")
        }
        let config = JellyfinConfig(serverURL: base, userID: result.user.id,
                                    userName: result.user.name ?? username,
                                    serverName: info.serverName ?? base.host ?? "Jellyfin",
                                    serverID: result.serverId ?? info.id ?? base.absoluteString)
        Diagnostics.log("Jellyfin sign-in OK: \(config.serverName) \(info.version ?? "")")
        return (config, result.accessToken)
    }

    // MARK: API models

    private struct ItemsResponse: Decodable { let items: [Item] }

    private struct Item: Decodable {
        let id: String
        let name: String?
        let type: String?
        let collectionType: String?
        let productionYear: Int?
        let overview: String?
        let indexNumber: Int?
        let parentIndexNumber: Int?
        let seriesName: String?
        let seriesId: String?
        let runTimeTicks: Int64?
        let userData: UserData?
        let imageTags: [String: String]?
        let mediaSources: [MediaSource]?
        let container: String?
    }

    private struct UserData: Decodable {
        let playbackPositionTicks: Int64?
        let played: Bool?
    }

    private struct MediaSource: Decodable {
        let id: String
        let container: String?
        let mediaStreams: [MediaStream]?
    }

    private struct MediaStream: Decodable {
        let type: String?
        let index: Int?
        let codec: String?
        let language: String?
        let displayTitle: String?
        let isTextSubtitleStream: Bool?
    }

    // MARK: Requests

    private func url(_ path: String, _ query: [String: String] = [:]) throws -> URL {
        guard let url = URLBuilder.make(base: config.serverURL, path: path, query: query) else { throw HTTPError.invalidURL }
        return url
    }

    private func authorizedRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        let header = Self.authorizationHeader(token: token)
        request.setValue(header, forHTTPHeaderField: "Authorization")
        request.setValue(header, forHTTPHeaderField: "X-Emby-Authorization")
        request.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        return request
    }

    private func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try await HTTPClient.shared.json(authorizedRequest(try url(path, query)), as: T.self, decoder: .pascalCase)
    }

    /// `/Items?userId=` on current servers, `/Users/{id}/Items` on older ones.
    private func rawItems(_ query: [String: String]) async throws -> [Item] {
        var q = query
        q["userId"] = config.userID
        do {
            let response: ItemsResponse = try await get("/Items", q)
            return response.items
        } catch HTTPError.status(let code, _) where code == 404 || code == 400 {
            q["userId"] = nil
            let response: ItemsResponse = try await get("/Users/\(config.userID)/Items", q)
            return response.items
        }
    }

    // MARK: MediaServerClient

    func libraries() async throws -> [ServerLibrary] {
        let response: ItemsResponse
        do {
            response = try await get("/UserViews", ["userId": config.userID])
        } catch HTTPError.status(let code, _) where code == 404 {
            response = try await get("/Users/\(config.userID)/Views")
        }
        return response.items.compactMap { item in
            let kind: LibraryKind
            switch item.collectionType?.lowercased() {
            case "movies": kind = .movies
            case "tvshows": kind = .shows
            case nil, "homevideos", "boxsets", "folders", "mixed", "musicvideos": kind = .mixed
            default: kind = .unsupported
            }
            guard kind != .unsupported else { return nil }
            return ServerLibrary(id: item.id, title: item.name ?? "Library", kind: kind)
        }
    }

    func items(in library: ServerLibrary) async throws -> [ServerItem] {
        var query = ["ParentId": library.id, "SortBy": "SortName", "SortOrder": "Ascending",
                     "Fields": "Overview,ProductionYear", "EnableImageTypes": "Primary",
                     "ImageTypeLimit": "1", "Limit": "1000"]
        switch library.kind {
        case .movies:
            query["Recursive"] = "true"; query["IncludeItemTypes"] = "Movie"
        case .shows:
            query["Recursive"] = "true"; query["IncludeItemTypes"] = "Series"
        default:
            break
        }
        return try await rawItems(query).map(map)
    }

    func children(of item: ServerItem) async throws -> [ServerItem] {
        switch item.kind {
        case .series:
            let response: ItemsResponse = try await get("/Shows/\(item.id)/Seasons",
                                                        ["userId": config.userID, "Fields": "Overview"])
            return response.items.map(map)
        case .season:
            guard let seriesID = item.parentID else { return [] }
            let response: ItemsResponse = try await get("/Shows/\(seriesID)/Episodes",
                                                        ["userId": config.userID, "SeasonId": item.id,
                                                         "Fields": "Overview"])
            return response.items.map(map)
        default:
            return try await rawItems(["ParentId": item.id, "SortBy": "SortName",
                                       "Fields": "Overview,ProductionYear"]).map(map)
        }
    }

    func playback(itemID: String) async throws -> ServerPlayback {
        guard let item = try await rawItems(["Ids": itemID, "Fields": "MediaSources,Overview"]).first else {
            throw HTTPError.notFound("This item")
        }
        let source = item.mediaSources?.first
        let mediaSourceID = source?.id ?? item.id
        let containers = (source?.container ?? item.container ?? "").lowercased().split(separator: ",").map(String.init)
        let streams = source?.mediaStreams ?? []
        let videoCodec = streams.first { $0.type == "Video" }?.codec?.lowercased()
        let audioCodec = streams.first { $0.type == "Audio" }?.codec?.lowercased()

        let directContainer = containers.contains { ["mp4", "m4v", "mov"].contains($0) }
        let directVideo = videoCodec == nil || ["h264", "hevc", "h265"].contains(videoCodec!)
        let directAudio = audioCodec == nil || ["aac", "ac3", "eac3", "mp3", "alac", "flac"].contains(audioCodec!)
        let direct = directContainer && directVideo && directAudio

        let streamURL: URL
        if direct {
            streamURL = try url("/Videos/\(item.id)/stream",
                                ["static": "true", "MediaSourceId": mediaSourceID, "api_key": token,
                                 "DeviceId": DeviceIdentity.id])
        } else {
            streamURL = try url("/Videos/\(item.id)/master.m3u8",
                                ["MediaSourceId": mediaSourceID, "api_key": token, "DeviceId": DeviceIdentity.id,
                                 "PlaySessionId": UUID().uuidString, "VideoCodec": "h264",
                                 "AudioCodec": "aac,ac3,eac3", "MaxStreamingBitrate": "12000000",
                                 "MaxWidth": "1920", "MaxHeight": "1080", "TranscodingMaxAudioChannels": "6",
                                 "SegmentContainer": "ts", "BreakOnNonKeyFrames": "true"])
        }

        let subtitles: [SubtitleRef] = streams.compactMap { stream in
            guard stream.type == "Subtitle", stream.isTextSubtitleStream == true, let index = stream.index,
                  let subURL = try? url("/Videos/\(item.id)/\(mediaSourceID)/Subtitles/\(index)/Stream.vtt",
                                        ["api_key": token]) else { return nil }
            return SubtitleRef(label: stream.displayTitle ?? stream.language ?? "Subtitle \(index)", url: subURL)
        }

        let mapped = map(item)
        Diagnostics.log("Jellyfin play \(item.name ?? item.id): \(direct ? "direct" : "HLS transcode") [\(containers.joined(separator: ",")) \(videoCodec ?? "?")/\(audioCodec ?? "?")]")
        return ServerPlayback(url: streamURL, title: mapped.title, subtitle: mapped.subtitle,
                              imageURL: mapped.imageURL, resumeSeconds: mapped.resumeSeconds,
                              durationSeconds: mapped.durationSeconds, subtitles: subtitles,
                              isTranscoded: !direct)
    }

    func reportProgress(itemID: String, seconds: Double, duration: Double) async {
        guard let stoppedURL = try? url("/Sessions/Playing/Stopped") else { return }
        var request = authorizedRequest(stoppedURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "ItemId": itemID,
            "PositionTicks": Int64(max(seconds, 0) * 10_000_000)
        ])
        do {
            _ = try await HTTPClient.shared.data(for: request, retries: 1)
        } catch {
            Diagnostics.log("Jellyfin progress report failed: \(error.localizedDescription)", level: .warning)
        }
    }

    // MARK: Mapping

    private func map(_ item: Item) -> ServerItem {
        let kind: ServerItemKind
        switch item.type {
        case "Movie": kind = .movie
        case "Series": kind = .series
        case "Season": kind = .season
        case "Episode": kind = .episode
        case "Folder", "CollectionFolder", "BoxSet", "UserView", "PhotoAlbum": kind = .folder
        case "Video", "MusicVideo", "Trailer": kind = .video
        default: kind = .other
        }

        var subtitle: String?
        switch kind {
        case .episode:
            let season = item.parentIndexNumber.map { "S\($0)" } ?? ""
            let episode = item.indexNumber.map { "E\($0)" } ?? ""
            subtitle = [season + episode, item.seriesName].compactMap { value in
                guard let value, !value.isEmpty else { return nil }
                return value
            }.joined(separator: " · ")
        case .season: subtitle = item.seriesName
        default: subtitle = item.productionYear.map(String.init)
        }

        let tag = item.imageTags?["Primary"] ?? item.imageTags?["primary"]
        let image = tag.flatMap { try? url("/Items/\(item.id)/Images/Primary",
                                           ["maxHeight": "480", "quality": "85", "tag": $0]) }
        let position = Double(item.userData?.playbackPositionTicks ?? 0) / 10_000_000
        let duration = Double(item.runTimeTicks ?? 0) / 10_000_000

        return ServerItem(id: item.id, title: item.name ?? "Untitled", kind: kind, subtitle: subtitle,
                          overview: item.overview, imageURL: image,
                          parentID: kind == .season ? item.seriesId : item.seriesId,
                          resumeSeconds: position, durationSeconds: duration)
    }
}
