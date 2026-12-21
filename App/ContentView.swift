import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel: ConnectionViewModel
    @ObservedObject var sessionManager: SSHSessionManager
    @ObservedObject var appearanceViewModel: AppearanceViewModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    let knownHosts: KnownHostsStore

    init(knownHosts: KnownHostsStore, profileStore: ProfileStore, keyManager: KeyManager, sessionManager: SSHSessionManager, appearanceViewModel: AppearanceViewModel) {
        self.knownHosts = knownHosts
        _viewModel = StateObject(wrappedValue: ConnectionViewModel(
            profileStore: profileStore,
            keyManager: keyManager
        ))
        self.sessionManager = sessionManager
        self.appearanceViewModel = appearanceViewModel
    }

    @State private var selectedProfile: SSHConnectionProfile?
    @State private var showTerminal = false
    @State private var connectionError: String?
    @State private var showingConnectionError = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .doubleColumn
    @State private var isSwitchingConnection = false
    @State private var sessionCreateError: String?

    private static let creatableBackends: [SessionBackendKind] = RemoteSessionBackends.all.compactMap { backend in
        backend.createCommand(name: "tunlr") == nil ? nil : backend.kind
    }

    var body: some View {
        Group {
            if sizeClass == .regular {
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    connectionList
                } detail: {
                    if showTerminal {
                        terminalOrConnecting
                    } else {
                        ContentUnavailableView(
                            "No Active Session",
                            systemImage: "network",
                            description: Text("Select a connection to start.")
                        )
                    }
                }
            } else {
                NavigationStack {
                    connectionList
                        .navigationDestination(isPresented: $showTerminal) {
                            terminalOrConnecting
                        }
                }
            }
        }
        .sheet(item: Binding(
            get: { sessionManager.sessionChoice },
            set: { _ in }
        )) { choice in
            SessionPickerView(
                choice: choice,
                creatableBackends: Self.creatableBackends,
                onSelect: { entry in
                    Task { await sessionManager.chooseRemoteSession(entry) }
                },
                onCreate: { backend, name in
                    Task {
                        do {
                            try await sessionManager.createRemoteSession(backend: backend, name: name)
                        } catch {
                            sessionCreateError = Self.sessionCreateMessage(for: error)
                        }
                    }
                },
                onCancel: {
                    if sessionManager.activeSession != nil {
                        sessionManager.cancelChoice()
                        return
                    }
                    showTerminal = false
                    selectedProfile = nil
                }
            )
            .interactiveDismissDisabled()
            .alert("Could Not Create Session", isPresented: Binding(
                get: { sessionCreateError != nil },
                set: { presented in if !presented { sessionCreateError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(sessionCreateError ?? "")
            }
        }
        .alert("Connection Failed", isPresented: $showingConnectionError) {
            Button("OK") {
                showTerminal = false
                selectedProfile = nil
            }
        } message: {
            Text(connectionError ?? "")
        }
        .alert("Host Key Changed", isPresented: Binding(
            get: { sessionManager.pendingHostKeyMismatch != nil },
            set: { presented in if !presented { sessionManager.dismissPendingHostKey() } }
        ), presenting: sessionManager.pendingHostKeyMismatch) { pending in
            Button("Trust & Connect", role: .destructive) {
                guard let profile = selectedProfile else { return }
                Task {
                    do {
                        try await sessionManager.trust(pending)
                        if sessionManager.activeSession != nil {
                            if sessionManager.interruption != nil { await sessionManager.retry(manual: true) }
                            else { await sessionManager.beginSwitch() }
                            return
                        }
                        try await sessionManager.startSession(for: profile)
                        try? await viewModel.markConnected(id: profile.id)
                    } catch SSHSessionManagerError.superseded {
                    } catch {
                        if sessionManager.pendingHostKeyMismatch == nil {
                            connectionError = SSHConnectionErrorPresentation(error: error).detail
                            showingConnectionError = true
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                sessionManager.dismissPendingHostKey()
                guard sessionManager.activeSession == nil else { return }
                showTerminal = false
                selectedProfile = nil
            }
        } message: { pending in
            Text("""
            The host key for \(pending.hostname):\(String(pending.port)) has changed. This could indicate a man-in-the-middle attack.

            Stored:   \(pending.existingFingerprint)
            Received: \(pending.newFingerprint)

            Only continue if you expected this change.
            """)
        }
        .onChange(of: showTerminal) { _, isShowing in
            if sizeClass == .regular {
                columnVisibility = isShowing ? .detailOnly : .doubleColumn
            }
            if isShowing, let profile = selectedProfile {
                Task {
                    do {
                        try await sessionManager.startSession(for: profile)
                        try? await viewModel.markConnected(id: profile.id)
                    } catch SSHSessionManagerError.superseded {
                    } catch {
                        if sessionManager.pendingHostKeyMismatch == nil {
                            connectionError = SSHConnectionErrorPresentation(error: error).detail
                            showingConnectionError = true
                        }
                    }
                }
            } else if !isShowing {
                Task {
                    await sessionManager.disconnect()
                }
            }
        }
        .onChange(of: sessionManager.restoredProfileID) { _, profileID in
            guard let profileID else { return }
            Task {
                await viewModel.loadProfiles()
                if let profile = viewModel.profiles.first(where: { $0.id == profileID }),
                   profile.autoReconnect {
                    selectedProfile = profile
                    showTerminal = true
                }
                await sessionManager.clearRestoredSession()
            }
        }
        .onChange(of: sessionManager.state) { oldState, newState in
            guard showTerminal, newState == .idle else { return }
            switch oldState {
            case .backgrounded, .reconnecting, .active:
                showTerminal = false
                selectedProfile = nil
            case .idle:
                break
            }
        }
    }

    private static func sessionCreateMessage(for error: Error) -> String {
        switch error as? SSHSessionManagerError {
        case .remoteSessionCreateFailed(let detail):
            return detail
        case .remoteSessionNotFound(let name):
            return "“\(name)” was created but the server does not list it."
        case .remoteSessionCreateUnsupported(let backend):
            return "tunlr cannot create \(backend.displayName) sessions."
        default:
            return error.localizedDescription
        }
    }

    private var connectionList: some View {
        ConnectionListView(
            knownHosts: knownHosts,
            viewModel: viewModel,
            appearanceViewModel: appearanceViewModel,
            activeProfileID: showTerminal ? selectedProfile?.id : nil
        ) { profile in
            connectToProfile(profile)
        }
    }

    @ViewBuilder
    private var terminalOrConnecting: some View {
        if let profile = selectedProfile {
            if let session = sessionManager.activeSession {
                TerminalScreen(
                    manager: sessionManager,
                    profile: profile,
                    sshSession: session,
                    appearanceViewModel: appearanceViewModel,
                    onDisconnect: {
                        guard !isSwitchingConnection, sessionManager.activeSession === session else { return }
                        showTerminal = false
                        selectedProfile = nil
                    }
                )
                .navigationBarBackButtonHidden()
                .id(ObjectIdentifier(session))
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Connecting to \(profile.host)...")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
                .navigationBarBackButtonHidden()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Cancel") {
                            showTerminal = false
                            selectedProfile = nil
                        }
                    }
                }
            }
        }
    }

    private func connectToProfile(_ profile: SSHConnectionProfile) {
        let wasShowingTerminal = showTerminal
        selectedProfile = profile
        showTerminal = true

        if sizeClass == .regular {
            columnVisibility = .detailOnly
        }

        if wasShowingTerminal {
            isSwitchingConnection = true
            Task {
                await sessionManager.disconnect()
                do {
                    try await sessionManager.startSession(for: profile)
                    try? await viewModel.markConnected(id: profile.id)
                } catch SSHSessionManagerError.superseded {
                } catch {
                    if sessionManager.pendingHostKeyMismatch == nil {
                        connectionError = SSHConnectionErrorPresentation(error: error).detail
                        showingConnectionError = true
                    }
                }
                isSwitchingConnection = false
            }
        }
    }
}
