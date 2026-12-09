import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if let interrupted = store.interruptedRef {
                        InterruptedBanner(ref: interrupted,
                                          position: store.position(for: interrupted.key),
                                          resume: { coordinator.play(ref: interrupted) },
                                          dismiss: { store.dismissInterrupted() })
                            .padding(.horizontal, 80)
                    }

                    if !store.continueWatching.isEmpty {
                        Shelf(title: "Continue Watching") {
                            ForEach(store.continueWatching) { record in
                                card(record.ref, progress: record.fraction)
                            }
                        }
                    }

                    if !store.favorites.isEmpty {
                        Shelf(title: "Favorites") {
                            ForEach(store.favorites) { ref in
                                card(ref, progress: store.record(for: ref.key)?.fraction)
                            }
                        }
                    }

                    if !store.recentlyPlayed.isEmpty {
                        Shelf(title: "Recently Played") {
                            ForEach(store.recentlyPlayed) { record in
                                card(record.ref, progress: record.isInProgress ? record.fraction : nil)
                            }
                        }
                    }

                    if store.history.isEmpty && store.favorites.isEmpty && store.interruptedRef == nil {
                        VStack(spacing: 32) {
                            ContentUnavailableView("Nothing played yet", systemImage: "play.tv",
                                                   description: Text("Connect Jellyfin or Plex in Servers, add a link in Add, or load the demo streams."))
                            Button("Load demo streams") {
                                store.addDemoContent()
                                store.selectedTab = .library
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                    }
                }
                .padding(.vertical, 40)
            }
        }
    }

    private func card(_ ref: MediaRef, progress: Double?) -> some View {
        Button { coordinator.play(ref: ref) } label: {
            MediaCard(ref: ref, progress: progress)
        }
        .buttonStyle(.card)
        .contextMenu {
            Button("Play from beginning") { coordinator.play(ref: ref, startOver: true) }
            Button(store.isFavorite(ref.key) ? "Remove from Favorites" : "Add to Favorites") {
                store.toggleFavorite(ref)
            }
            Button("Remove from history", role: .destructive) { store.removeFromHistory(ref.key) }
        }
    }
}

private struct InterruptedBanner: View {
    let ref: MediaRef
    let position: Double?
    let resume: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 40) {
            Image(systemName: "arrow.counterclockwise.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 6) {
                Text("Pick up where you left off")
                    .font(.headline)
                Text(ref.title + (position.map { " · \(TimeText.clock($0))" } ?? ""))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button("Resume", action: resume)
            Button("Dismiss", action: dismiss)
        }
        .padding(32)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .focusSection()
    }
}
