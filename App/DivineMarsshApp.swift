import SwiftUI

@main
struct DivineMarsshApp: App {
    private let knownHosts: KnownHostsStore
    private let profileStore: ProfileStore
    private let keyManager: KeyManager
    @StateObject private var sessionManager: SSHSessionManager
    @StateObject private var appearanceViewModel: AppearanceViewModel
    @State private var idleTimerController: IdleTimerController?

    init() {
        let store: ProfileStore
        let kcManager: KeychainKeyManager
        let knownHostsStore: KnownHostsStore
        let terminalStateCache: TerminalStateCache

        do {
            store = try ProfileStore()
            kcManager = try KeychainKeyManager()
            knownHostsStore = try KnownHostsStore()
            terminalStateCache = try TerminalStateCache()
        } catch {
            fatalError("Failed to initialize app storage: \(error.localizedDescription)")
        }

        knownHosts = knownHostsStore
        self.profileStore = store
        let seManager = SecureEnclaveKeyManager()
        let km = KeyManager(secureEnclaveManager: seManager, keychainManager: kcManager)
        self.keyManager = km

        let hostKeyVerifier = HostKeyVerifier(store: knownHostsStore)

        _sessionManager = StateObject(wrappedValue: SSHSessionManager(
            connectionHandlerFactory: {
                NIOSSHConnectionHandler(
                    hostKeyVerifier: hostKeyVerifier,
                    keyManager: km,
                    profileStore: store
                )
            },
            profileStore: store,
            terminalStateCache: terminalStateCache,
            hostKeyVerifier: hostKeyVerifier
        ))

        let appearanceStore: AppearanceStore
        do {
            appearanceStore = try AppearanceStore()
        } catch {
            fatalError("Failed to initialize appearance storage: \(error.localizedDescription)")
        }
        _appearanceViewModel = StateObject(wrappedValue: AppearanceViewModel(store: appearanceStore))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                knownHosts: knownHosts,
                profileStore: profileStore,
                keyManager: keyManager,
                sessionManager: sessionManager,
                appearanceViewModel: appearanceViewModel
            )
            .task {
                await sessionManager.checkForRestoredSession()
                await appearanceViewModel.load()
                idleTimerController = IdleTimerController(
                    sessionManager: sessionManager,
                    appearanceViewModel: appearanceViewModel
                )
            }
        }
    }
}
