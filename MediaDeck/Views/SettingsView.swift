import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var confirm: Confirmation?
    @State private var cacheBytes = URLCache.shared.currentDiskUsage

    private enum Confirmation: Identifiable {
        case deleteBookmarks, clearHistory, clearFavorites, resetAll
        var id: Self { self }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Startup") {
                    Picker("Open at launch", selection: $store.startupScreen) {
                        ForEach(StartupScreen.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Resume interrupted playback automatically", isOn: $store.autoResumeOnLaunch)
                }

                Section("Playback") {
                    Toggle("Resume where I left off", isOn: $store.resumeEnabled)
                    Picker("Default quality limit", selection: $store.defaultQuality) {
                        ForEach(QualityPreset.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Buffering", selection: $store.bufferPreset) {
                        ForEach(BufferPreset.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("External subtitle size", selection: $store.subtitleSize) {
                        ForEach(SubtitleSize.allCases) { Text($0.label).tag($0) }
                    }
                    Button("Clear resume positions (\(store.positions.count))") { store.clearPositions() }
                        .disabled(store.positions.isEmpty)
                }

                Section("Library") {
                    Button("Load / refresh demo streams") { store.addDemoContent() }
                    Button("Clear watch history (\(store.history.count))") { confirm = .clearHistory }
                        .disabled(store.history.isEmpty)
                    Button("Clear favorites (\(store.favorites.count))") { confirm = .clearFavorites }
                        .disabled(store.favorites.isEmpty)
                    Button("Delete all bookmarks", role: .destructive) { confirm = .deleteBookmarks }
                        .disabled(store.bookmarks.isEmpty)
                }

                Section("Storage") {
                    LabeledContent("Image & data cache", value: ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file))
                    Button("Clear cache") {
                        URLCache.shared.removeAllCachedResponses()
                        ImageLoader.shared.clearMemory()
                        cacheBytes = URLCache.shared.currentDiskUsage
                        Diagnostics.log("Cache cleared by user")
                    }
                    Button("Reset all MediaDeck data", role: .destructive) { confirm = .resetAll }
                }

                Section("Support") {
                    NavigationLink("Diagnostics & logs") { DiagnosticsView() }
                    LabeledContent("Version", value: "\(AppInfo.version) (\(AppInfo.build))")
                    Text("Plays content you're entitled to: your own Jellyfin/Plex servers, your own files and public or openly licensed streams. DRM-protected services aren't supported; use their official Apple TV apps.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .onAppear { cacheBytes = URLCache.shared.currentDiskUsage }
            .confirmationDialog(title(for: confirm), isPresented: Binding(
                get: { confirm != nil },
                set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
                Button("Confirm", role: .destructive) { perform(confirm) }
                Button("Cancel", role: .cancel) { confirm = nil }
            }
        }
    }

    private func title(for confirmation: Confirmation?) -> String {
        switch confirmation {
        case .deleteBookmarks: return "Delete every bookmark?"
        case .clearHistory: return "Clear watch history and Continue Watching?"
        case .clearFavorites: return "Clear all favorites?"
        case .resetAll: return "Reset all MediaDeck data? Server sign-ins are kept."
        case nil: return ""
        }
    }

    private func perform(_ confirmation: Confirmation?) {
        switch confirmation {
        case .deleteBookmarks: store.removeAllBookmarks()
        case .clearHistory: store.clearHistory()
        case .clearFavorites: store.clearFavorites()
        case .resetAll:
            store.resetAll()
            URLCache.shared.removeAllCachedResponses()
            ImageLoader.shared.clearMemory()
            cacheBytes = URLCache.shared.currentDiskUsage
        case nil: break
        }
        confirm = nil
    }
}

struct DiagnosticsView: View {
    @State private var lines: [String] = []

    var body: some View {
        List {
            Section("Device") {
                LabeledContent("tvOS", value: UIDevice.current.systemVersion)
                LabeledContent("Model", value: UIDevice.current.model)
                LabeledContent("Memory", value: ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory))
                LabeledContent("MediaDeck", value: "\(AppInfo.version) (\(AppInfo.build))")
                LabeledContent("Device ID", value: String(DeviceIdentity.id.prefix(8)))
            }
            Section {
                Button("Refresh") { lines = Diagnostics.shared.snapshot().reversed() }
                Button("Clear log", role: .destructive) {
                    Diagnostics.shared.clear()
                    lines = []
                }
            }
            Section("Recent events (newest first)") {
                if lines.isEmpty {
                    Text("No events logged yet.").foregroundStyle(.secondary)
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 22, design: .monospaced))
                        .foregroundStyle(line.contains("[ERROR]") ? .red : line.contains("[WARN]") ? .orange : .primary)
                        .lineLimit(3)
                }
            }
        }
        .navigationTitle("Diagnostics")
        .onAppear { lines = Diagnostics.shared.snapshot().reversed() }
    }
}
