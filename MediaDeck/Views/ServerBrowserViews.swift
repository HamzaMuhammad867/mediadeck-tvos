import SwiftUI

struct ServerLibrariesView: View {
    let client: any MediaServerClient

    @State private var libraries: [ServerLibrary] = []
    @State private var isLoading = true
    @State private var errorText: String?

    private let columns = [GridItem(.adaptive(minimum: 380, maximum: 480), spacing: 48)]

    var body: some View {
        Group {
            if isLoading {
                ProgressView("Loading libraries…")
            } else if let errorText {
                LoadingErrorView(message: errorText) { Task { await load() } }
            } else if libraries.isEmpty {
                ContentUnavailableView("No video libraries", systemImage: "film.stack",
                                       description: Text("This server has no movie or TV libraries that this account can see."))
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 48) {
                        ForEach(libraries) { library in
                            NavigationLink {
                                ServerItemsView(client: client, title: library.title,
                                                loader: { try await client.items(in: library) })
                            } label: {
                                VStack(spacing: 20) {
                                    Image(systemName: library.kind.symbol)
                                        .font(.system(size: 64))
                                    Text(library.title)
                                        .font(.headline)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, minHeight: 220)
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 40)
                }
            }
        }
        .navigationTitle(client.displayName)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            libraries = try await client.libraries()
        } catch {
            errorText = error.localizedDescription
            Diagnostics.log("\(client.kind.label) libraries failed: \(error.localizedDescription)", level: .error)
        }
        isLoading = false
    }
}

/// Poster grid for movies, shows, seasons and folders.
struct ServerItemsView: View {
    let client: any MediaServerClient
    let title: String
    let loader: () async throws -> [ServerItem]

    @State private var items: [ServerItem] = []
    @State private var isLoading = true
    @State private var errorText: String?

    private let columns = [GridItem(.adaptive(minimum: 250, maximum: 270), spacing: 40)]

    var body: some View {
        Group {
            if isLoading {
                ProgressView("Loading…")
            } else if let errorText {
                LoadingErrorView(message: errorText) { Task { await load() } }
            } else if items.isEmpty {
                ContentUnavailableView("Nothing here", systemImage: "tray")
            } else if items.allSatisfy({ $0.kind == .episode }) {
                EpisodeList(client: client, episodes: items)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 50) {
                        ForEach(items) { item in
                            NavigationLink {
                                destination(for: item)
                            } label: {
                                PosterCard(item: item)
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.horizontal, 80)
                    .padding(.vertical, 40)
                }
            }
        }
        .navigationTitle(title)
        .task { if items.isEmpty { await load() } }
    }

    @ViewBuilder
    private func destination(for item: ServerItem) -> some View {
        if item.kind.isContainer {
            ServerItemsView(client: client, title: item.title, loader: { try await client.children(of: item) })
        } else {
            ServerItemDetailView(client: client, item: item)
        }
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            items = try await loader()
        } catch {
            errorText = error.localizedDescription
            Diagnostics.log("\(client.kind.label) items failed: \(error.localizedDescription)", level: .error)
        }
        isLoading = false
    }
}

private struct EpisodeList: View {
    let client: any MediaServerClient
    let episodes: [ServerItem]

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 20) {
                ForEach(episodes) { episode in
                    let ref = client.mediaRef(for: episode)
                    Button { coordinator.play(ref: ref) } label: {
                        HStack(alignment: .top, spacing: 32) {
                            ZStack(alignment: .bottom) {
                                PosterImage(url: episode.imageURL, maxPixel: 480, symbol: "play.rectangle")
                                    .frame(width: 320, height: 180)
                                    .clipped()
                                if let progress = localProgress(ref, episode) {
                                    ProgressView(value: progress).tint(.white).padding(10)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 8) {
                                Text(episode.title).font(.headline).lineLimit(1)
                                if let subtitle = episode.subtitle {
                                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                                if let overview = episode.overview {
                                    Text(overview).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                }
                            }
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contextMenu {
                        Button("Play from beginning") { coordinator.play(ref: ref, startOver: true) }
                        Button(store.isFavorite(ref.key) ? "Remove from Favorites" : "Add to Favorites") {
                            store.toggleFavorite(ref)
                        }
                    }
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 30)
        }
    }

    private func localProgress(_ ref: MediaRef, _ item: ServerItem) -> Double? {
        if let record = store.record(for: ref.key), record.isInProgress { return record.fraction }
        return item.progress
    }
}

struct ServerItemDetailView: View {
    let client: any MediaServerClient
    let item: ServerItem

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    private var ref: MediaRef { client.mediaRef(for: item) }

    private var resumeAt: Double? {
        if let local = store.position(for: ref.key), local > 0 { return local }
        return item.resumeSeconds > 10 ? item.resumeSeconds : nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 60) {
            PosterImage(url: item.imageURL, maxPixel: 720, symbol: item.kind.symbol)
                .frame(width: 400, height: 600)
                .clipShape(RoundedRectangle(cornerRadius: 20))
            VStack(alignment: .leading, spacing: 24) {
                Text(item.title)
                    .font(.title.weight(.bold))
                    .lineLimit(2)
                HStack(spacing: 20) {
                    if let subtitle = item.subtitle { Text(subtitle) }
                    if item.durationSeconds > 0 { Text(TimeText.clock(item.durationSeconds)) }
                    Text(client.kind.label)
                }
                .foregroundStyle(.secondary)
                if let overview = item.overview {
                    Text(overview)
                        .font(.body)
                        .lineLimit(8)
                }
                HStack(spacing: 30) {
                    if let resumeAt, store.resumeEnabled {
                        Button("Resume from \(TimeText.clock(resumeAt))") { coordinator.play(ref: ref) }
                        Button("Play from beginning") { coordinator.play(ref: ref, startOver: true) }
                    } else {
                        Button("Play") { coordinator.play(ref: ref, startOver: true) }
                    }
                    Button {
                        store.toggleFavorite(ref)
                    } label: {
                        Label(store.isFavorite(ref.key) ? "Favorited" : "Favorite",
                              systemImage: store.isFavorite(ref.key) ? "star.fill" : "star")
                    }
                }
                .padding(.top, 20)
                Spacer()
            }
            Spacer()
        }
        .padding(80)
    }
}
