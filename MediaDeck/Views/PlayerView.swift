import SwiftUI
import AVKit
import Combine

/// Owns the AVPlayer for one viewing session and surfaces load errors.
final class PlayerSession: ObservableObject {
    let player: AVPlayer
    @Published var errorMessage: String?
    private var cancellables = Set<AnyCancellable>()

    init(item: PlayableItem, startAt: Double?) {
        let playerItem = AVPlayerItem(url: item.url)

        // tvOS-only: the title shown in the player's info panel.
        let titleMeta = AVMutableMetadataItem()
        titleMeta.identifier = .commonIdentifierTitle
        titleMeta.value = item.title as NSString
        titleMeta.extendedLanguageTag = "und"
        playerItem.externalMetadata = [titleMeta]

        player = AVPlayer(playerItem: playerItem)

        playerItem.publisher(for: \.status)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                if status == .failed {
                    self?.errorMessage = playerItem.error?.localizedDescription
                        ?? "This stream could not be played."
                }
            }
            .store(in: &cancellables)

        if let startAt, startAt > 0 {
            player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600))
        }
    }

    var currentSeconds: Double {
        let s = player.currentTime().seconds
        return s.isFinite ? s : 0
    }

    var durationSeconds: Double {
        guard let d = player.currentItem?.duration.seconds, d.isFinite else { return 0 }
        return d
    }
}

/// Apple's own player UI: Siri Remote play/pause, scrubbing, skip, info panel,
/// subtitles and audio-track selection all come with it.
struct SystemPlayerController: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
}

struct PlayerScreen: View {
    let item: PlayableItem
    let store: LibraryStore

    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: PlayerSession

    init(item: PlayableItem, store: LibraryStore) {
        self.item = item
        self.store = store
        let start = store.resumeEnabled ? store.position(for: item.url) : nil
        _session = StateObject(wrappedValue: PlayerSession(item: item, startAt: start))
    }

    var body: some View {
        SystemPlayerController(player: session.player)
            .ignoresSafeArea()
            .onAppear { session.player.play() }
            .onDisappear {
                session.player.pause()
                store.savePosition(session.currentSeconds,
                                   duration: session.durationSeconds,
                                   for: item.url)
            }
            .alert("Playback failed",
                   isPresented: Binding(
                       get: { session.errorMessage != nil },
                       set: { shown in
                           if !shown {
                               session.errorMessage = nil
                               dismiss()
                           }
                       })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(session.errorMessage ?? "")
            }
    }
}
