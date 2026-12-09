import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    private let columns = [GridItem(.adaptive(minimum: 400, maximum: 520), spacing: 48)]

    var body: some View {
        NavigationStack {
            Group {
                if store.bookmarks.isEmpty {
                    VStack(spacing: 32) {
                        ContentUnavailableView(
                            "No bookmarks yet",
                            systemImage: "tv",
                            description: Text("Add a stream or channel list in the Add tab, or load the verified demo streams."))
                        Button("Load demo streams") { store.addDemoContent() }
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 56) {
                            ForEach(store.bookmarks) { bookmark in
                                tile(for: bookmark)
                            }
                        }
                        .padding(.horizontal, 80)
                        .padding(.vertical, 40)
                    }
                }
            }
            .navigationTitle("Library")
            .navigationDestination(for: Bookmark.self) { bookmark in
                ChannelGuideView(bookmark: bookmark)
            }
        }
    }

    @ViewBuilder
    private func tile(for bookmark: Bookmark) -> some View {
        let card = BookmarkCard(bookmark: bookmark,
                                canResume: store.resumeEnabled && store.position(for: bookmark.url.absoluteString) != nil,
                                isFavorite: store.isFavorite(bookmark.ref.key))
        Group {
            if bookmark.kind == .playlist {
                NavigationLink(value: bookmark) { card }
            } else {
                Button { coordinator.play(bookmark: bookmark) } label: { card }
            }
        }
        .buttonStyle(.card)
        .contextMenu {
            if bookmark.kind == .video {
                Button("Play from beginning") { coordinator.play(bookmark: bookmark, startOver: true) }
                Button(store.isFavorite(bookmark.ref.key) ? "Remove from Favorites" : "Add to Favorites") {
                    store.toggleFavorite(bookmark.ref)
                }
            }
            Button("Delete", role: .destructive) { store.delete(bookmark) }
        }
    }
}

struct BookmarkCard: View {
    let bookmark: Bookmark
    let canResume: Bool
    var isFavorite = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: bookmark.kind.symbol)
                    .font(.system(size: 72, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack(spacing: 10) {
                    if isFavorite { badge("★") }
                    if bookmark.subtitleURL != nil { badge("CC") }
                    if canResume { badge("Resume") }
                }
                .padding(16)
            }
            .frame(height: 210)

            VStack(alignment: .leading, spacing: 6) {
                Text(bookmark.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(bookmark.url.host ?? bookmark.url.absoluteString)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.black.opacity(0.55), in: Capsule())
            .foregroundStyle(.white)
    }

    private var gradient: [Color] {
        switch bookmark.kind {
        case .video: return [Color(red: 0.16, green: 0.36, blue: 0.95), Color(red: 0.45, green: 0.18, blue: 0.85)]
        case .playlist: return [Color(red: 0.05, green: 0.6, blue: 0.55), Color(red: 0.1, green: 0.3, blue: 0.6)]
        }
    }
}
