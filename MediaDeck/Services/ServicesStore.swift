import Foundation
import Combine

/// Server accounts. Non-secret settings live in UserDefaults; tokens live in the Keychain,
/// so sign-ins persist across launches and re-installs over the top.
@MainActor
final class ServicesStore: ObservableObject {
    @Published private(set) var jellyfin: JellyfinConfig?
    @Published private(set) var plex: PlexConfig?

    private var jellyfinClient: JellyfinClient?
    private var plexClient: PlexClient?

    private enum Keys {
        static let jellyfin = "mediadeck.jellyfin.config"
        static let plex = "mediadeck.plex.config"
        static let jellyfinToken = "jellyfin.token"
        static let plexToken = "plex.token"
    }

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Keys.jellyfin),
           let config = try? JSONDecoder().decode(JellyfinConfig.self, from: data),
           let token = Keychain.get(Keys.jellyfinToken) {
            jellyfin = config
            jellyfinClient = JellyfinClient(config: config, token: token)
        }
        if let data = defaults.data(forKey: Keys.plex),
           let config = try? JSONDecoder().decode(PlexConfig.self, from: data),
           let token = Keychain.get(Keys.plexToken) {
            plex = config
            plexClient = PlexClient(config: config, token: token)
        }
    }

    func client(for kind: MediaSourceKind) -> (any MediaServerClient)? {
        switch kind {
        case .jellyfin: return jellyfinClient
        case .plex: return plexClient
        case .url: return nil
        }
    }

    func saveJellyfin(_ config: JellyfinConfig, token: String) {
        Keychain.set(token, for: Keys.jellyfinToken)
        UserDefaults.standard.set(try? JSONEncoder().encode(config), forKey: Keys.jellyfin)
        jellyfin = config
        jellyfinClient = JellyfinClient(config: config, token: token)
    }

    func signOutJellyfin() {
        Keychain.delete(Keys.jellyfinToken)
        UserDefaults.standard.removeObject(forKey: Keys.jellyfin)
        jellyfin = nil
        jellyfinClient = nil
        Diagnostics.log("Signed out of Jellyfin")
    }

    func savePlex(_ config: PlexConfig, token: String) {
        Keychain.set(token, for: Keys.plexToken)
        UserDefaults.standard.set(try? JSONEncoder().encode(config), forKey: Keys.plex)
        plex = config
        plexClient = PlexClient(config: config, token: token)
        Diagnostics.log("Plex connected: \(config.serverName)")
    }

    func signOutPlex() {
        Keychain.delete(Keys.plexToken)
        UserDefaults.standard.removeObject(forKey: Keys.plex)
        plex = nil
        plexClient = nil
        Diagnostics.log("Signed out of Plex")
    }
}
