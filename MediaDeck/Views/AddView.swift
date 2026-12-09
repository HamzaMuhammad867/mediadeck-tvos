import SwiftUI

struct AddView: View {
    @EnvironmentObject private var store: LibraryStore

    @State private var title = ""
    @State private var urlText = ""
    @State private var kind: Bookmark.Kind = .video
    @State private var message: String?
    @State private var playing: PlayableItem?

    private var parsedURL: URL? { Bookmark.validatedURL(from: urlText) }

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
                } header: {
                    Text("New bookmark")
                } footer: {
                    Text("Tip: open Control Centre on your iPhone and use the Apple TV Remote keyboard to type or paste long URLs.")
                }

                Section {
                    Button("Save to Library") { save() }
                        .disabled(parsedURL == nil)
                    Button("Play now") {
                        if let url = parsedURL {
                            playing = PlayableItem(title: resolvedTitle(for: url), url: url)
                        }
                    }
                    .disabled(parsedURL == nil || kind == .playlist)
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
        .fullScreenCover(item: $playing) { item in
            PlayerScreen(item: item, store: store)
        }
    }

    private func resolvedTitle(for url: URL) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let last = url.deletingPathExtension().lastPathComponent
        return last.isEmpty || last == "/" ? (url.host ?? "Untitled") : last
    }

    private func save() {
        guard let url = parsedURL else {
            message = "Enter a full http:// or https:// address."
            return
        }
        let name = resolvedTitle(for: url)
        store.add(Bookmark(title: name, url: url, kind: kind))
        message = "Saved “\(name)” to the Library."
        title = ""
        urlText = ""
    }
}
