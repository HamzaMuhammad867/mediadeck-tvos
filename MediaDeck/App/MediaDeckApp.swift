import SwiftUI
import AVFoundation

@main
struct MediaDeckApp: App {
    @StateObject private var store = LibraryStore()

    init() {
        // Video apps should use the playback category so audio keeps working
        // with the TV muted switch / ringer logic and routes correctly over HDMI.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("Library", systemImage: "square.grid.2x2") }
            AddView()
                .tabItem { Label("Add", systemImage: "plus.circle") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}
