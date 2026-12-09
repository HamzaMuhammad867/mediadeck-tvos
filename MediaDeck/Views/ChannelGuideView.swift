import SwiftUI

/// TV-style guide for M3U/M3U8 channel lists: groups on the left, channels with logos on the right.
struct ChannelGuideView: View {
    let bookmark: Bookmark

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @State private var entries: [PlaylistEntry] = []
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var selectedGroup: String?

    private var groups: [String] {
        var seen = Set<String>()
        return entries.compactMap { entry in
            guard let group = entry.group, !seen.contains(group) else { return nil }
            seen.insert(group)
            return group
        }
    }

    private var visible: [PlaylistEntry] {
        guard let selectedGroup else { return entries }
        return entries.filter { $0.group == selectedGroup }
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("Loading channels…")
            } else if let errorText {
                LoadingErrorView(message: errorText) { Task { await load() } }
            } else {
                HStack(alignment: .top, spacing: 40) {
                    if groups.count > 1 {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 12) {
                                groupButton(nil, title: "All channels (\(entries.count))")
                                ForEach(groups, id: \.self) { group in
                                    groupButton(group, title: group)
                                }
                            }
                            .padding(.vertical, 20)
                        }
                        .frame(width: 480)
                        .focusSection()
                    }

                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(Array(visible.enumerated()), id: \.element.id) { index, entry in
                                Button { play(entry) } label: {
                                    ChannelRow(entry: entry, number: index + 1,
                                               isFavorite: store.isFavorite(entry.url.absoluteString))
                                }
                                .contextMenu {
                                    Button(store.isFavorite(entry.url.absoluteString) ? "Remove from Favorites" : "Add to Favorites") {
                                        store.toggleFavorite(ref(for: entry))
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 20)
                    }
                    .focusSection()
                }
                .padding(.horizontal, 60)
            }
        }
        .navigationTitle(bookmark.title)
        .task { await load() }
    }

    private func groupButton(_ group: String?, title: String) -> some View {
        Button { selectedGroup = group } label: {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                if selectedGroup == group { Image(systemName: "checkmark") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func ref(for entry: PlaylistEntry) -> MediaRef {
        .forURL(entry.url, title: entry.title, subtitle: entry.group ?? bookmark.title, imageURL: entry.logoURL)
    }

    private func play(_ entry: PlaylistEntry) {
        coordinator.play(ref: ref(for: entry))
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            entries = try await M3UParser.load(from: bookmark.url)
        } catch {
            errorText = error.localizedDescription
            Diagnostics.log("Channel list failed: \(error.localizedDescription)", level: .error)
        }
        isLoading = false
    }
}

private struct ChannelRow: View {
    let entry: PlaylistEntry
    let number: Int
    let isFavorite: Bool

    var body: some View {
        HStack(spacing: 28) {
            Text("\(number)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .trailing)
            PosterImage(url: entry.logoURL, maxPixel: 200, symbol: "tv")
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).lineLimit(1)
                if let group = entry.group {
                    Text(group)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if isFavorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
