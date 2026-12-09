import Foundation
import Combine

/// Single entry point for starting playback from any screen. Resolves server items into stream URLs,
/// picks the start position, and presents the full-screen player from RootView.
@MainActor
final class PlaybackCoordinator: ObservableObject {
    @Published var current: PlaybackRequest?
    @Published var isResolving = false
    @Published var resolveError: String?

    private let store: LibraryStore
    private let services: ServicesStore

    init(store: LibraryStore, services: ServicesStore) {
        self.store = store
        self.services = services
    }

    func play(bookmark: Bookmark, startOver: Bool = false) {
        play(ref: bookmark.ref, startOver: startOver)
    }

    func play(url: URL, title: String, subtitle: String? = nil, imageURL: URL? = nil,
              subtitleURL: URL? = nil, startOver: Bool = false) {
        play(ref: .forURL(url, title: title, subtitle: subtitle, imageURL: imageURL, subtitleURL: subtitleURL),
             startOver: startOver)
    }

    func play(ref: MediaRef, startOver: Bool = false) {
        guard current == nil, !isResolving else { return }
        switch ref.source {
        case .url:
            guard let url = ref.url else { return }
            let subtitles = ref.subtitleURL.map {
                [SubtitleRef(label: "External (\($0.pathExtension.uppercased()))", url: $0)]
            } ?? []
            present(PlaybackRequest(ref: ref, url: url, startAt: startPosition(for: ref, server: nil, startOver: startOver),
                                    subtitles: subtitles, autoSelectSubtitle: !subtitles.isEmpty,
                                    skipPreflight: false, reporter: nil))

        case .jellyfin, .plex:
            guard let itemID = ref.itemID, let client = services.client(for: ref.source) else {
                resolveError = "Connect to \(ref.source.label) in the Servers tab to play this."
                return
            }
            isResolving = true
            Task {
                do {
                    let playback = try await client.playback(itemID: itemID)
                    isResolving = false
                    var resolved = ref
                    resolved.title = playback.title
                    resolved.subtitle = playback.subtitle ?? ref.subtitle
                    resolved.imageURL = playback.imageURL ?? ref.imageURL
                    let start = startPosition(for: resolved, server: playback.resumeSeconds, startOver: startOver)
                    present(PlaybackRequest(ref: resolved, url: playback.url, startAt: start,
                                            subtitles: playback.subtitles, autoSelectSubtitle: false,
                                            skipPreflight: true,
                                            reporter: { position, duration in
                                                Task { await client.reportProgress(itemID: itemID, seconds: position, duration: duration) }
                                            }))
                } catch {
                    isResolving = false
                    resolveError = error.localizedDescription
                    Diagnostics.log("Resolve \(ref.source.label) item failed: \(error.localizedDescription)", level: .error)
                }
            }
        }
    }

    func dismissPlayer() { current = nil }

    private func startPosition(for ref: MediaRef, server: Double?, startOver: Bool) -> Double? {
        guard !startOver, store.resumeEnabled else { return nil }
        if let local = store.position(for: ref.key), local > 0 { return local }
        if let server, server > 10 { return server }
        return nil
    }

    private func present(_ request: PlaybackRequest) {
        store.playbackStarted(request.ref)
        Diagnostics.log("Play \(request.ref.source.label): \(request.ref.title) – \(HTTPClient.redact(request.url))\(request.startAt.map { " from \(TimeText.clock($0))" } ?? "")")
        current = request
    }
}
