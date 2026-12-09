import SwiftUI

struct ServersView: View {
    @EnvironmentObject private var services: ServicesStore
    @State private var confirmSignOut: MediaSourceKind?

    var body: some View {
        NavigationStack {
            List {
                Section("Jellyfin") {
                    if let config = services.jellyfin, let client = services.client(for: .jellyfin) {
                        NavigationLink {
                            ServerLibrariesView(client: client)
                        } label: {
                            Label("Browse \(config.serverName)", systemImage: "play.square.stack")
                        }
                        LabeledContent("Signed in as", value: config.userName)
                        LabeledContent("Server", value: config.serverURL.absoluteString)
                        Button("Sign out", role: .destructive) { confirmSignOut = .jellyfin }
                    } else {
                        NavigationLink {
                            JellyfinSetupView()
                        } label: {
                            Label("Connect a Jellyfin server", systemImage: "plus.circle")
                        }
                    }
                }

                Section("Plex") {
                    if let config = services.plex, let client = services.client(for: .plex) {
                        NavigationLink {
                            ServerLibrariesView(client: client)
                        } label: {
                            Label("Browse \(config.serverName)", systemImage: "play.square.stack")
                        }
                        LabeledContent("Server", value: config.serverURL.host ?? config.serverURL.absoluteString)
                        Button("Sign out", role: .destructive) { confirmSignOut = .plex }
                    } else {
                        NavigationLink {
                            PlexSetupView()
                        } label: {
                            Label("Connect a Plex server", systemImage: "plus.circle")
                        }
                    }
                }

                Section {
                    Text("Sign-ins are kept securely on this Apple TV, so you won't need to sign in again after relaunching or reinstalling MediaDeck with Sideloadly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Servers")
            .confirmationDialog("Sign out?", isPresented: Binding(
                get: { confirmSignOut != nil },
                set: { if !$0 { confirmSignOut = nil } }), titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    if confirmSignOut == .jellyfin { services.signOutJellyfin() }
                    if confirmSignOut == .plex { services.signOutPlex() }
                    confirmSignOut = nil
                }
                Button("Cancel", role: .cancel) { confirmSignOut = nil }
            }
        }
    }
}

// MARK: - Jellyfin setup

struct JellyfinSetupView: View {
    @EnvironmentObject private var services: ServicesStore
    @Environment(\.dismiss) private var dismiss

    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                TextField("Server address, e.g. 192.168.1.20:8096", text: $server)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
            } header: {
                Text("Jellyfin server")
            } footer: {
                Text("Use the address you open Jellyfin with in a browser. http:// is assumed if you leave it out; include the port (8096 by default).")
            }
            Section {
                Button(isWorking ? "Signing in…" : "Sign in") { Task { await signIn() } }
                    .disabled(isWorking || server.isEmpty || username.isEmpty)
            }
            if let errorText {
                Section { Text(errorText).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Connect Jellyfin")
    }

    private func signIn() async {
        isWorking = true
        errorText = nil
        do {
            let (config, token) = try await JellyfinClient.signIn(server: server, username: username, password: password)
            services.saveJellyfin(config, token: token)
            dismiss()
        } catch {
            errorText = error.localizedDescription
            Diagnostics.log("Jellyfin sign-in failed: \(error.localizedDescription)", level: .error)
        }
        isWorking = false
    }
}

// MARK: - Plex setup

struct PlexSetupView: View {
    @EnvironmentObject private var services: ServicesStore
    @Environment(\.dismiss) private var dismiss

    @State private var pinCode: String?
    @State private var token: String?
    @State private var resources: [PlexAuth.Resource] = []
    @State private var status: String?
    @State private var errorText: String?
    @State private var isWorking = false
    @State private var pollTask: Task<Void, Never>?

    @State private var manualServer = ""
    @State private var manualToken = ""

    var body: some View {
        Form {
            Section {
                if let pinCode, token == nil {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("On your phone or computer, open plex.tv/link and enter:")
                        Text(pinCode)
                            .font(.system(size: 96, weight: .bold, design: .monospaced))
                            .kerning(12)
                        Text("Waiting for you to approve…").foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 12)
                } else if token == nil {
                    Button("Get a plex.tv/link code") { Task { await startPin() } }
                        .disabled(isWorking)
                }
                if token != nil {
                    if resources.isEmpty {
                        Text(status ?? "No Plex servers found on this account.")
                    }
                    ForEach(resources) { resource in
                        Button {
                            Task { await choose(resource) }
                        } label: {
                            Label(resource.name, systemImage: "server.rack")
                        }
                        .disabled(isWorking)
                    }
                }
            } header: {
                Text("Sign in with plex.tv")
            }

            Section {
                TextField("Server URL, e.g. http://192.168.1.20:32400", text: $manualServer)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("X-Plex-Token", text: $manualToken)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Connect manually") { Task { await connectManually() } }
                    .disabled(isWorking || manualServer.isEmpty || manualToken.isEmpty)
            } header: {
                Text("Or connect directly")
            }

            if let status, token == nil || !resources.isEmpty {
                Section { Text(status).foregroundStyle(.secondary) }
            }
            if let errorText {
                Section { Text(errorText).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Connect Plex")
        .onDisappear { pollTask?.cancel() }
    }

    private func startPin() async {
        isWorking = true
        errorText = nil
        do {
            let pin = try await PlexAuth.createPin()
            pinCode = pin.code
            pollTask?.cancel()
            pollTask = Task { await poll(pinID: pin.id) }
        } catch {
            errorText = error.localizedDescription
        }
        isWorking = false
    }

    private func poll(pinID: Int) async {
        let deadline = Date().addingTimeInterval(600)
        while !Task.isCancelled, Date() < deadline {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            if let pin = try? await PlexAuth.checkPin(pinID), let authToken = pin.authToken, !authToken.isEmpty {
                token = authToken
                status = "Signed in. Looking for servers…"
                Diagnostics.log("Plex PIN approved")
                await loadServers(token: authToken)
                return
            }
        }
        if !Task.isCancelled {
            pinCode = nil
            errorText = "The code expired. Get a new one and try again."
        }
    }

    private func loadServers(token: String) async {
        do {
            resources = try await PlexAuth.servers(token: token)
            status = resources.isEmpty ? "No Plex servers found on this account." : "Choose a server:"
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func choose(_ resource: PlexAuth.Resource) async {
        guard let accountToken = token else { return }
        isWorking = true
        status = "Testing connections to \(resource.name)…"
        let serverToken = resource.accessToken ?? accountToken
        if let url = await PlexAuth.bestConnection(for: resource, token: serverToken) {
            services.savePlex(PlexConfig(serverURL: url, serverName: resource.name, machineID: resource.clientIdentifier),
                              token: serverToken)
            dismiss()
        } else {
            errorText = "Couldn't reach \(resource.name) from this Apple TV. Make sure the server is running and Remote Access or your local network allows it."
        }
        isWorking = false
    }

    private func connectManually() async {
        guard let url = URLBuilder.normalizeServer(manualServer) else {
            errorText = HTTPError.invalidURL.localizedDescription
            return
        }
        isWorking = true
        errorText = nil
        let tokenValue = manualToken.trimmingCharacters(in: .whitespaces)
        do {
            let machineID = try await PlexAuth.identity(server: url, token: tokenValue)
            services.savePlex(PlexConfig(serverURL: url, serverName: url.host ?? "Plex", machineID: machineID),
                              token: tokenValue)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
        isWorking = false
    }
}
