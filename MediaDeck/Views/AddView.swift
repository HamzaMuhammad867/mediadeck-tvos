import SwiftUI

struct AddView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    @State private var title = ""
    @State private var urlText = ""
    @State private var subtitleText = ""
    @State private var kind: Bookmark.Kind = .video
    @State private var message: String?
    @State private var isChecking = false

    private var parsedURL: URL? { Bookmark.validatedURL(from: urlText) }
    private var parsedSubtitle: URL? {
        subtitleText.trimmingCharacters(in: .whitespaces).isEmpty ? nil : Bookmark.validatedURL(from: subtitleText)
    }
    private var subtitleInvalid: Bool {
        !subtitleText.trimmingCharacters(in: .whitespaces).isEmpty && parsedSubtitle == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title (optional)", text: $title)
                    TextField("URL – https://….mp4, .m3u8 or .m3u", text: $urlText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Picker("Type", selection: $kind) {
                        ForEach(Bookmark.Kind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    if kind == .video {
                        TextField("External subtitles URL (optional .srt or .vtt)", text: $subtitleText)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("New bookmark")
                } footer: {
                    Text("Tip: use the Apple TV Remote keyboard on your iPhone (Control Centre) to type or paste long URLs. The type is detected automatically for .m3u8 links.")
                }

                Section {
                    Button(isChecking ? "Checking link…" : "Save to Library") { Task { await save() } }
                        .disabled(parsedURL == nil || isChecking || subtitleInvalid)
                    Button("Play now") {
                        guard let url = parsedURL else { return }
                        coordinator.play(url: url, title: resolvedTitle(for: url), subtitle: url.host,
                                         subtitleURL: parsedSubtitle)
                    }
                    .disabled(parsedURL == nil || kind == .playlist || subtitleInvalid)
                }

                if let message {
                    Section { Text(message).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Add")
            .onChange(of: urlText) { _, newValue in
                if let url = Bookmark.validatedURL(from: newValue) {
                    kind = Bookmark.guessKind(for: url)
                }
                message = nil
            }
        }
    }

    private func resolvedTitle(for url: URL) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let last = url.deletingPathExtension().lastPathComponent
        return last.isEmpty || last == "/" ? (url.host ?? "Untitled") : last
    }

    private func save() async {
        guard let url = parsedURL else {
            message = "Enter a full http:// or https:// address."
            return
        }
        var finalKind = kind
        if url.pathExtension.lowercased() == "m3u8" || url.pathExtension.lowercased() == "m3u" {
            isChecking = true
            if let detected = await M3UParser.detectKind(for: url) {
                finalKind = detected
            }
            isChecking = false
        }
        let name = resolvedTitle(for: url)
        store.add(Bookmark(title: name, url: url, kind: finalKind,
                           subtitleURL: finalKind == .video ? parsedSubtitle : nil))
        message = "Saved “\(name)” to the Library as \(finalKind.label.lowercased())."
        title = ""
        urlText = ""
        subtitleText = ""
    }
}
