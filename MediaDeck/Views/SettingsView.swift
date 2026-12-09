import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var confirmDeleteAll = false

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Playback") {
                    Toggle("Resume where I left off", isOn: $store.resumeEnabled)
                    Button("Clear resume positions (\(store.positions.count))") {
                        store.clearPositions()
                    }
                    .disabled(store.positions.isEmpty)
                }

                Section("Library") {
                    Button("Add demo streams") { store.addDemoContent() }
                    Button("Delete all bookmarks", role: .destructive) { confirmDeleteAll = true }
                        .disabled(store.bookmarks.isEmpty)
                }

                Section("About") {
                    LabeledContent("Version", value: version)
                    LabeledContent("Bookmarks", value: "\(store.bookmarks.count)")
                    Text("Plays streams you are entitled to watch: your own media server, public test streams and services that publish open HLS/MP4 links. DRM-protected services are not supported; use their official Apple TV apps.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .confirmationDialog("Delete every bookmark?",
                                isPresented: $confirmDeleteAll,
                                titleVisibility: .visible) {
                Button("Delete all", role: .destructive) { store.removeAll() }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}
