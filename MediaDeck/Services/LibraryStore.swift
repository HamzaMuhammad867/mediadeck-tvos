import Foundation
import Combine

/// Persists bookmarks, settings and resume positions in UserDefaults.
/// tvOS can purge app caches, but UserDefaults survives; keep it small (well under ~500 KB).
final class LibraryStore: ObservableObject {
    @Published private(set) var bookmarks: [Bookmark] = []
    @Published var resumeEnabled: Bool {
        didSet { defaults.set(resumeEnabled, forKey: Keys.resume) }
    }
    @Published private(set) var positions: [String: Double] = [:]

    private let defaults: UserDefaults
    private enum Keys {
        static let bookmarks = "mediadeck.bookmarks.v1"
        static let resume = "mediadeck.resumeEnabled"
        static let positions = "mediadeck.positions.v1"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.resumeEnabled = defaults.object(forKey: Keys.resume) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.bookmarks),
           let saved = try? JSONDecoder().decode([Bookmark].self, from: data) {
            bookmarks = saved
        }
        positions = defaults.dictionary(forKey: Keys.positions) as? [String: Double] ?? [:]
    }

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

    func removeAll() {
        bookmarks.removeAll()
        positions.removeAll()
        saveBookmarks()
        savePositions()
    }

    /// Openly licensed test streams, so the player can be checked without any account.
    func addDemoContent() {
        let demos: [(String, String)] = [
            ("Apple HLS sample (adaptive)",
             "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8"),
            ("Big Buck Bunny (Blender, CC BY)",
             "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4"),
            ("Sintel (Blender, CC BY)",
             "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/Sintel.mp4")
        ]
        for (title, link) in demos.reversed() {
            guard let url = URL(string: link),
                  !bookmarks.contains(where: { $0.url == url }) else { continue }
            bookmarks.insert(Bookmark(title: title, url: url, kind: .video), at: 0)
        }
        saveBookmarks()
    }

    // MARK: Resume positions

    func position(for url: URL) -> Double? {
        positions[url.absoluteString]
    }

    /// Stores the position unless the user barely started or nearly finished.
    func savePosition(_ seconds: Double, duration: Double, for url: URL) {
        let key = url.absoluteString
        guard seconds.isFinite, seconds > 10 else { return }
        if duration.isFinite, duration > 0, seconds > duration - 20 {
            positions[key] = nil
        } else {
            positions[key] = seconds
        }
        savePositions()
    }

    func clearPositions() {
        positions.removeAll()
        savePositions()
    }

    // MARK: Persistence

    private func saveBookmarks() {
        if let data = try? JSONEncoder().encode(bookmarks) {
            defaults.set(data, forKey: Keys.bookmarks)
        }
    }

    private func savePositions() {
        defaults.set(positions, forKey: Keys.positions)
    }
}
