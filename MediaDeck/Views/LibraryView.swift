import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var playing: PlayableItem?

    private let columns = [GridItem(.adaptive(minimum: 400, maximum: 520), spacing: 48)]

    var body: some View {
        NavigationStack {
            Group {
                if store.bookmarks.isEmpty {
                    ContentUnavailableView(
                        "No bookmarks yet",
                        systemImage: "tv",
                        description: Text("Add a stream or playlist URL in the Add tab, or load the demo streams from Settings."))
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
                PlaylistView(bookmark: bookmark)
            }
        }
        .fullScreenCover(item: $playing) { item in
            PlayerScreen(item: item, store: store)
        }
    }

    @ViewBuilder
    private func tile(for bookmark: Bookmark) -> some View {
        let card = BookmarkCard(bookmark: bookmark,
                                canResume: store.resumeEnabled && store.position(for: bookmark.url) != nil)
        Group {
            if bookmark.kind == .playlist {
                NavigationLink(value: bookmark) { card }
            } else {
                Button { playing = PlayableItem(title: bookmark.title, url: bookmark.url) } label: { card }
            }
        }
        .buttonStyle(.card)
        .contextMenu {
            Button("Delete", role: .destructive) { store.delete(bookmark) }
        }
    }
}

struct BookmarkCard: View {
    let bookmark: Bookmark
    let canResume: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: bookmark.kind.symbol)
                    .font(.system(size: 72, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if canResume {
                    Text("Resume")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.55), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(16)
                }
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

    private var gradient: [Color] {
        switch bookmark.kind {
        case .video: return [Color(red: 0.16, green: 0.36, blue: 0.95), Color(red: 0.45, green: 0.18, blue: 0.85)]
        case .playlist: return [Color(red: 0.05, green: 0.6, blue: 0.55), Color(red: 0.1, green: 0.3, blue: 0.6)]
        }
    }
}
