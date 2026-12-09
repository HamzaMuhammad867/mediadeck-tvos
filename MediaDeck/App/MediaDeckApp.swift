import SwiftUI
import AVFoundation
import UIKit

@main
struct MediaDeckApp: App {
    @StateObject private var store: LibraryStore
    @StateObject private var services: ServicesStore
    @StateObject private var coordinator: PlaybackCoordinator
    @Environment(\.scenePhase) private var scenePhase

    private let previousRunEndedUnexpectedly: Bool

    init() {
        // Bounded caches: Apple TV HD has 2 GB RAM shared with the system.
        URLCache.shared = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 150 * 1024 * 1024, directory: nil)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)

        let unclean = Diagnostics.beginSession()
        previousRunEndedUnexpectedly = unclean
        let memoryGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        Diagnostics.log("Launch MediaDeck \(AppInfo.version) (\(AppInfo.build)) on tvOS \(UIDevice.current.systemVersion), \(String(format: "%.1f", memoryGB)) GB RAM")
        if unclean {
            Diagnostics.log("Previous session ended unexpectedly (crash or forced quit while in use)", level: .warning)
        }

        let store = LibraryStore()
        let services = ServicesStore()
        _store = StateObject(wrappedValue: store)
        _services = StateObject(wrappedValue: services)
        _coordinator = StateObject(wrappedValue: PlaybackCoordinator(store: store, services: services))
    }

    var body: some Scene {
        WindowGroup {
            RootView(previousRunEndedUnexpectedly: previousRunEndedUnexpectedly)
                .environmentObject(store)
                .environmentObject(services)
                .environmentObject(coordinator)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Diagnostics.markForeground()
            case .background: Diagnostics.markBackground()
            default: break
            }
        }
    }
}

struct RootView: View {
    let previousRunEndedUnexpectedly: Bool

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @State private var didRunStartup = false
    @State private var showCrashNotice = false

    var body: some View {
        TabView(selection: $store.selectedTab) {
            HomeView()
                .tag(AppTab.home)
                .tabItem { Label(AppTab.home.label, systemImage: AppTab.home.symbol) }
            LibraryView()
                .tag(AppTab.library)
                .tabItem { Label(AppTab.library.label, systemImage: AppTab.library.symbol) }
            ServersView()
                .tag(AppTab.servers)
                .tabItem { Label(AppTab.servers.label, systemImage: AppTab.servers.symbol) }
            AddView()
                .tag(AppTab.add)
                .tabItem { Label(AppTab.add.label, systemImage: AppTab.add.symbol) }
            SettingsView()
                .tag(AppTab.settings)
                .tabItem { Label(AppTab.settings.label, systemImage: AppTab.settings.symbol) }
        }
        .overlay {
            if coordinator.isResolving {
                ZStack {
                    Color.black.opacity(0.55).ignoresSafeArea()
                    VStack(spacing: 24) {
                        ProgressView().scaleEffect(1.5)
                        Text("Preparing stream…").font(.headline)
                    }
                }
            }
        }
        .fullScreenCover(item: $coordinator.current) { request in
            PlayerScreen(request: request, store: store) { coordinator.dismissPlayer() }
        }
        .alert("Can't play this", isPresented: Binding(
            get: { coordinator.resolveError != nil },
            set: { if !$0 { coordinator.resolveError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(coordinator.resolveError ?? "")
        }
        .alert("MediaDeck closed unexpectedly last time", isPresented: $showCrashNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Automatic resume was skipped for safety. Details are in Settings → Diagnostics.")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            ImageLoader.shared.clearMemory()
            Diagnostics.log("Memory warning – cleared image cache", level: .warning)
        }
        .task { runStartupOnce() }
    }

    private func runStartupOnce() {
        guard !didRunStartup else { return }
        didRunStartup = true
        if previousRunEndedUnexpectedly {
            showCrashNotice = true
            return
        }
        if store.autoResumeOnLaunch, let ref = store.interruptedRef {
            Diagnostics.log("Auto-resuming interrupted playback: \(ref.title)")
            coordinator.play(ref: ref)
        }
    }
}
