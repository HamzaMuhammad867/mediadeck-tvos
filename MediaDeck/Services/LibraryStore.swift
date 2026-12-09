import Foundation
import Combine

/// Bookmarks, history, favorites, resume positions and settings, persisted in UserDefaults.
/// History is capped so the store stays small (tvOS limits UserDefaults to roughly 500 KB–1 MB).
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var bookmarks: [Bookmark] = []
    @Published private(set) var positions: [String: Double] = [:]
    @Published private(set) var history: [WatchRecord] = []
    @Published private(set) var favorites: [MediaRef] = []
    @Published private(set) var interruptedRef: MediaRef?

    @Published var resumeEnabled: Bool { didSet { defaults.set(resumeEnabled, forKey: Keys.resume) } }
    @Published var autoResumeOnLaunch: Bool { didSet { defaults.set(autoResumeOnLaunch, forKey: Keys.autoResume) } }
    @Published var startupScreen: StartupScreen { didSet { defaults.set(startupScreen.rawValue, forKey: Keys.startup) } }
    @Published var defaultQuality: QualityPreset { didSet { defaults.set(defaultQuality.rawValue, forKey: Keys.quality) } }
    @Published var bufferPreset: BufferPreset { didSet { defaults.set(bufferPreset.rawValue, forKey: Keys.buffer) } }
    @Published var subtitleSize: SubtitleSize { didSet { defaults.set(subtitleSize.rawValue, forKey: Keys.subtitleSize) } }
    @Published var selectedTab: AppTab { didSet { defaults.set(selectedTab.rawValue, forKey: Keys.lastTab) } }

    private let defaults: UserDefaults
    private let historyLimit = 150

    private enum Keys {
        static let bookmarks = "mediadeck.bookmarks.v1"
        static let positions = "mediadeck.positions.v1"
        static let history = "mediadeck.history.v1"
        static let favorites = "mediadeck.favorites.v1"
        static let active = "mediadeck.activePlayback.v1"
        static let resume = "mediadeck.resumeEnabled"
        static let autoResume = "mediadeck.autoResumeOnLaunch"
        static let startup = "mediadeck.startupScreen"
        static let quality = "mediadeck.defaultQuality"
        static let buffer = "mediadeck.bufferPreset"
        static let subtitleSize = "mediadeck.subtitleSize"
        static let lastTab = "mediadeck.lastTab"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        resumeEnabled = defaults.object(forKey: Keys.resume) as? Bool ?? true
        autoResumeOnLaunch = defaults.bool(forKey: Keys.autoResume)
        let startup = StartupScreen(rawValue: defaults.string(forKey: Keys.startup) ?? "") ?? .home
        startupScreen = startup
        defaultQuality = QualityPreset(rawValue: defaults.string(forKey: Keys.quality) ?? "") ?? .auto
        bufferPreset = BufferPreset(rawValue: defaults.string(forKey: Keys.buffer) ?? "") ?? .automatic
        subtitleSize = SubtitleSize(rawValue: defaults.string(forKey: Keys.subtitleSize) ?? "") ?? .medium

        let lastTab = AppTab(rawValue: defaults.string(forKey: Keys.lastTab) ?? "") ?? .home
        switch startup {
        case .home: selectedTab = .home
        case .library: selectedTab = .library
        case .servers: selectedTab = .servers
        case .lastUsed: selectedTab = (lastTab == .add || lastTab == .settings) ? .home : lastTab
        }

        bookmarks = Self.decode([Bookmark].self, defaults.data(forKey: Keys.bookmarks)) ?? []
        positions = defaults.dictionary(forKey: Keys.positions) as? [String: Double] ?? [:]
        history = Self.decode([WatchRecord].self, defaults.data(forKey: Keys.history)) ?? []
        favorites = Self.decode([MediaRef].self, defaults.data(forKey: Keys.favorites)) ?? []
        interruptedRef = Self.decode(MediaRef.self, defaults.data(forKey: Keys.active))
    }

    // MARK: Derived lists

    var continueWatching: [WatchRecord] { Array(history.filter { $0.isInProgress }.prefix(20)) }
    var recentlyPlayed: [WatchRecord] { Array(history.prefix(20)) }

    func record(for key: String) -> WatchRecord? { history.first { $0.ref.key == key } }

    // MARK: Bookmarks

    func add(_ bookmark: Bookmark) {
        bookmarks.insert(bookmark, at: 0)
        saveBookmarks()
    }

    func delete(_ bookmark: Bookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        positions[bookmark.url.absoluteString] = nil
        saveBookmarks()
        savePositions()
    }

    func removeAllBookmarks() {
        bookmarks.removeAll()
        saveBookmarks()
    }

    /// Replaces older demo entries with the current verified set and adds the demo channel guide.
    func addDemoContent() {
        let demoHosts = ["commondatastorage.googleapis.com", "devstreaming-cdn.apple.com", "test-streams.mux.dev",
                         "demo.unified-streaming.com", "cph-p2p-msl.akamaized.net", "raw.githubusercontent.com",
                         "test-videos.co.uk"]
        bookmarks.removeAll { bookmark in demoHosts.contains(bookmark.url.host ?? "") }

        var fresh: [Bookmark] = []
        if let url = URL(string: DemoContent.channelListURL) {
            fresh.append(Bookmark(title: DemoContent.channelListTitle, url: url, kind: .playlist))
        }
        for stream in DemoContent.streams {
            guard let url = URL(string: stream.url) else { continue }
            fresh.append(Bookmark(title: stream.title, url: url, kind: .video,
                                  subtitleURL: stream.subtitleURL.flatMap(URL.init(string:))))
        }
        bookmarks = fresh + bookmarks
        saveBookmarks()
        Diagnostics.log("Demo content refreshed (\(fresh.count) items)")
    }

    // MARK: Progress, history, session restore

    func position(for key: String) -> Double? { positions[key] }

    func playbackStarted(_ ref: MediaRef) {
        defaults.set(Self.encode(ref), forKey: Keys.active)
        interruptedRef = nil
        upsertHistory(ref: ref, position: positions[ref.key] ?? record(for: ref.key)?.position ?? 0,
                      duration: record(for: ref.key)?.duration ?? 0)
    }

    func playbackEnded() {
        defaults.removeObject(forKey: Keys.active)
    }

    func dismissInterrupted() {
        interruptedRef = nil
        defaults.removeObject(forKey: Keys.active)
    }

    /// Called every ~10 s during playback and when the player closes.
    func recordProgress(_ ref: MediaRef, position: Double, duration: Double) {
        guard position.isFinite else { return }
        let length = duration.isFinite ? duration : 0
        if length > 0 {
            if position > length - 20 || position / length > 0.95 {
                positions[ref.key] = nil
            } else if position > 10 {
                positions[ref.key] = position
            }
        }
        upsertHistory(ref: ref, position: position, duration: length)
        savePositions()
    }

    private func upsertHistory(ref: MediaRef, position: Double, duration: Double) {
        history.removeAll { $0.ref.key == ref.key }
        history.insert(WatchRecord(ref: ref, position: position, duration: duration, lastPlayed: Date()), at: 0)
        if history.count > historyLimit { history.removeLast(history.count - historyLimit) }
        defaults.set(Self.encode(history), forKey: Keys.history)
    }

    func removeFromHistory(_ key: String) {
        history.removeAll { $0.ref.key == key }
        positions[key] = nil
        defaults.set(Self.encode(history), forKey: Keys.history)
        savePositions()
    }

    func clearHistory() {
        history.removeAll()
        defaults.set(Self.encode(history), forKey: Keys.history)
    }

    func clearPositions() {
        positions.removeAll()
        savePositions()
    }

    // MARK: Favorites

    func isFavorite(_ key: String) -> Bool { favorites.contains { $0.key == key } }

    func toggleFavorite(_ ref: MediaRef) {
        if isFavorite(ref.key) {
            favorites.removeAll { $0.key == ref.key }
        } else {
            favorites.insert(ref, at: 0)
        }
        defaults.set(Self.encode(favorites), forKey: Keys.favorites)
    }

    func clearFavorites() {
        favorites.removeAll()
        defaults.set(Self.encode(favorites), forKey: Keys.favorites)
    }

    func resetAll() {
        bookmarks.removeAll(); positions.removeAll(); history.removeAll(); favorites.removeAll()
        interruptedRef = nil
        for key in [Keys.bookmarks, Keys.positions, Keys.history, Keys.favorites, Keys.active] {
            defaults.removeObject(forKey: key)
        }
        Diagnostics.log("All library data reset", level: .warning)
    }

    // MARK: Persistence

    private func saveBookmarks() { defaults.set(Self.encode(bookmarks), forKey: Keys.bookmarks) }
    private func savePositions() { defaults.set(positions, forKey: Keys.positions) }

    private static func encode<T: Encodable>(_ value: T) -> Data? { try? JSONEncoder().encode(value) }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
