import SwiftUI

struct PlaylistView: View {
    let bookmark: Bookmark

    @EnvironmentObject private var store: LibraryStore
    @State private var entries: [PlaylistEntry] = []
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var playing: PlayableItem?

    var body: some View {
        Group {
            if isLoading {
                ProgressView("Loading playlist…")
            } else if let errorText {
                VStack(spacing: 32) {
                    ContentUnavailableView("Couldn't load playlist",
                                           systemImage: "exclamationmark.triangle",
                                           description: Text(errorText))
                    Button("Try again") { Task { await load() } }
                }
            } else {
                List(entries) { entry in
                    Button {
                        playing = PlayableItem(title: entry.title, url: entry.url)
                    } label: {
                        HStack(spacing: 24) {
                            Image(systemName: "play.circle")
                                .font(.title2)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title).lineLimit(1)
                                if let group = entry.group {
                                    Text(group)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(bookmark.title)
        .task { await load() }
        .fullScreenCover(item: $playing) { item in
            PlayerScreen(item: item, store: store)
        }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            entries = try await M3UParser.load(from: bookmark.url)
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }
}
