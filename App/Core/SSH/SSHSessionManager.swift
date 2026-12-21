import Foundation
import Network
import UIKit

enum SSHSessionManagerError: Error, Equatable {
    case superseded
    case noPendingSession
    case remoteSessionCreateUnsupported(SessionBackendKind)
    case remoteSessionCreateFailed(String)
    case remoteSessionNotFound(String)
}

enum SessionManagerState: Sendable, Equatable {
    case idle
    case active(profileID: UUID)
    case backgrounded(profileID: UUID)
    case reconnecting(profileID: UUID)
}

protocol ScenePhaseProviding: Sendable {
    func scenePhaseStream() -> AsyncStream<ScenePhaseValue>
}

enum ScenePhaseValue: Sendable, Equatable {
    case active
    case inactive
    case background
}

protocol NetworkPathProviding: Sendable {
    func currentPathSatisfied() async -> Bool
}

@MainActor
protocol BackgroundTaskProviding: Sendable {
    func beginBackgroundTask(name: String, expirationHandler: (@Sendable () -> Void)?) -> UIBackgroundTaskIdentifier
    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier)
}

@MainActor
final class SSHSessionManager: ObservableObject, Sendable {
    @Published private(set) var state: SessionManagerState = .idle
    @Published private(set) var activeSession: SSHSession?
    @Published private(set) var activeProfile: SSHConnectionProfile?
    @Published private(set) var restoredProfileID: UUID?
    @Published private(set) var pendingHostKeyMismatch: PendingHostKeyMismatch?
    @Published private(set) var sessionChoice: RemoteSessionChoice?

    private let connectionHandlerFactory: @Sendable () -> any SSHConnectionHandling
    private let profileStore: ProfileStore
    private let terminalStateCache: TerminalStateCache?
    private let hostKeyVerifier: HostKeyVerifier?
    private let scenePhaseProvider: any ScenePhaseProviding
    private let networkPathProvider: any NetworkPathProviding
    private let backgroundTaskProvider: any BackgroundTaskProviding
    private let sessionDiscovery: @Sendable (any RemoteCommandRunning) async -> [RemoteSessionEntry]
    private let sessionBackends: [any RemoteSessionBackend]

    private var scenePhaseTask: Task<Void, Never>?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var connectionGeneration: Int = 0
    private var restoredPTY: (profileID: UUID, configuration: PTYConfiguration)?
    private var pendingAttach: PendingAttach?
    private var reconnectTarget: RemoteSessionEntry?
    private var retryTask: Task<Void, Never>?
    private var preparedOutput: AsyncStream<ShellOutput>?
    @Published private(set) var interruption: String?
    @Published private(set) var attempt = 0
    @Published private(set) var switching = false
    @Published var switchFailure: String?
    static let attemptLimit = 4

    var plainShell: Bool { reconnectTarget == nil }
    var canSend: Bool { interruption == nil && activeSession != nil }

    func takeOutput(for session: SSHSession) -> AsyncStream<ShellOutput>? {
        guard session === activeSession else { return nil }
        defer { preparedOutput = nil }
        return preparedOutput
    }

    private struct PendingAttach {
        let session: SSHSession
        let profileID: UUID
        let generation: Int
    }

    private enum AttachResolution {
        case attach(RemoteSessionEntry?)
        case choose(entries: [RemoteSessionEntry], missingName: String?)
    }

    init(
        connectionHandlerFactory: @escaping @Sendable () -> any SSHConnectionHandling,
        profileStore: ProfileStore,
        terminalStateCache: TerminalStateCache? = nil,
        hostKeyVerifier: HostKeyVerifier? = nil,
        scenePhaseProvider: any ScenePhaseProviding = DefaultScenePhaseProvider(),
        networkPathProvider: any NetworkPathProviding = DefaultNetworkPathProvider(),
        backgroundTaskProvider: any BackgroundTaskProviding = DefaultBackgroundTaskProvider(),
        sessionDiscovery: @escaping @Sendable (any RemoteCommandRunning) async -> [RemoteSessionEntry] = {
            await RemoteSessionDiscovery().discover(using: $0)
        },
        sessionBackends: [any RemoteSessionBackend] = RemoteSessionBackends.all
    ) {
        self.connectionHandlerFactory = connectionHandlerFactory
        self.profileStore = profileStore
        self.terminalStateCache = terminalStateCache
        self.hostKeyVerifier = hostKeyVerifier
        self.scenePhaseProvider = scenePhaseProvider
        self.networkPathProvider = networkPathProvider
        self.backgroundTaskProvider = backgroundTaskProvider
        self.sessionDiscovery = sessionDiscovery
        self.sessionBackends = sessionBackends
    }

    func startSession(for profile: SSHConnectionProfile) async throws {
        connectionGeneration += 1
        let generation = connectionGeneration

        await cleanupCurrentSession()
        guard generation == connectionGeneration else {
            throw SSHSessionManagerError.superseded
        }

        let session = SSHSession(connectionHandler: connectionHandlerFactory())
        if let restoredPTY, restoredPTY.profileID == profile.id {
            await session.requestPTY(
                cols: restoredPTY.configuration.cols,
                rows: restoredPTY.configuration.rows,
                term: restoredPTY.configuration.term
            )
            self.restoredPTY = nil
        }
        activeProfile = profile

        do {
            try await session.connect(profile: profile)
        } catch {
            let pending = await hostKeyVerifier?.takePendingMismatch(
                hostname: profile.host,
                port: profile.port
            )
            guard generation == connectionGeneration else {
                throw SSHSessionManagerError.superseded
            }
            activeSession = nil
            activeProfile = nil
            state = .idle
            if let pending {
                pendingHostKeyMismatch = pending
            }
            throw error
        }

        guard generation == connectionGeneration else {
            await session.disconnect()
            throw SSHSessionManagerError.superseded
        }

        let resolution = try await resolveAttachment(
            for: profile.sessionAttach,
            session: session,
            generation: generation
        )
        switch resolution {
        case .attach(let entry):
            await session.setShellCommand(entry?.attachCommand)
            try await ensureCurrent(generation, disconnecting: session)
            activate(session: session, profileID: profile.id, entry: entry)
        case .choose(let entries, let missingName):
            hold(
                session: session,
                profileID: profile.id,
                generation: generation,
                entries: entries,
                missingName: missingName
            )
        }
    }

    /// Pin the key the user approved from the mismatch warning. Takes the value
    /// explicitly (captured from the alert) because the published property may
    /// already be cleared by the alert's dismissal by the time this runs. The
    /// caller is responsible for retrying `startSession` afterwards.
    func trust(_ pending: PendingHostKeyMismatch) async throws {
        guard let hostKeyVerifier else { return }
        try await hostKeyVerifier.trust(pending)
        pendingHostKeyMismatch = nil
    }

    func dismissPendingHostKey() {
        pendingHostKeyMismatch = nil
    }

    func chooseRemoteSession(_ entry: RemoteSessionEntry?) async {
        guard let pending = pendingAttach, pending.generation == connectionGeneration else { return }
        pendingAttach = nil
        sessionChoice = nil
        if let previous = activeSession {
            do {
                try await replace(previous, with: pending.session, entry: entry, generation: pending.generation)
            } catch {
                await pending.session.disconnect()
                guard connectionGeneration == pending.generation else { return }
                if switching {
                    switching = false
                    switchFailure = failureText(error)
                } else {
                    interruption = failureText(error)
                }
            }
            return
        }

        await pending.session.setShellCommand(entry?.attachCommand)
        guard pending.generation == connectionGeneration else {
            await pending.session.disconnect()
            return
        }
        activate(session: pending.session, profileID: pending.profileID, entry: entry)
    }

    func createRemoteSession(backend: SessionBackendKind, name: String) async throws {
        guard let pending = pendingAttach, pending.generation == connectionGeneration else {
            throw SSHSessionManagerError.noPendingSession
        }
        guard let command = createCommand(for: backend, name: name) else {
            throw SSHSessionManagerError.remoteSessionCreateUnsupported(backend)
        }

        let result = try await pending.session.runCommand(command)
        guard isCurrentPending(pending) else {
            throw SSHSessionManagerError.superseded
        }
        guard result.termination == .exited(status: 0) else {
            throw SSHSessionManagerError.remoteSessionCreateFailed(failureDescription(for: result))
        }

        let entries = await sessionDiscovery(pending.session)
        guard isCurrentPending(pending) else {
            throw SSHSessionManagerError.superseded
        }
        guard let match = matchingEntry(in: entries, backend: backend, name: name) else {
            throw SSHSessionManagerError.remoteSessionNotFound(name)
        }
        await chooseRemoteSession(match)
    }

    func disconnect() async {
        connectionGeneration += 1
        let generation = connectionGeneration
        await cleanupCurrentSession()
        guard generation == connectionGeneration else { return }
        await markExplicitQuit()
        guard generation == connectionGeneration else { return }
        state = .idle
        activeSession = nil
        activeProfile = nil
    }

    func checkForRestoredSession() async {
        guard let cache = terminalStateCache else { return }
        guard let cached = await cache.load() else { return }
        guard !cached.wasExplicitQuit else {
            await cache.clear()
            return
        }
        restoredPTY = (
            profileID: cached.profileID,
            configuration: PTYConfiguration(
                cols: cached.ptyConfiguration.cols,
                rows: cached.ptyConfiguration.rows,
                term: cached.ptyConfiguration.term
            )
        )
        restoredProfileID = cached.profileID
    }

    func clearRestoredSession() async {
        restoredProfileID = nil
        await terminalStateCache?.clear()
    }

    func handleScenePhaseChange(_ phase: ScenePhaseValue) async {
        switch phase {
        case .background:
            await handleEnteredBackground()
        case .active:
            await handleEnteredForeground()
        case .inactive:
            break
        }
    }

    // MARK: - Background Handling

    private func handleEnteredBackground() async {
        guard let profile = activeProfile, let session = activeSession else { return }

        if switching || interruption != nil {
            retryTask?.cancel()
            cancelChoice()
            if attempt < Self.attemptLimit { attempt = 0 }
        }
        let generation = connectionGeneration

        state = .backgrounded(profileID: profile.id)

        await saveTerminalState(profileID: profile.id, session: session, wasExplicitQuit: false)

        let taskID = backgroundTaskProvider.beginBackgroundTask(
            name: "ssh-keepalive"
        ) { [weak self] in
            Task { @MainActor [weak self] in
                await self?.expireBackgroundTask(session: session, generation: generation)
            }
        }
        backgroundTaskID = taskID
    }

    func handleBackgroundExpiration() async {
        guard let session = activeSession else {
            endBackgroundTaskIfNeeded()
            return
        }
        await expireBackgroundTask(session: session, generation: connectionGeneration)
    }

    private func expireBackgroundTask(session: SSHSession, generation: Int) async {
        guard generation == connectionGeneration, activeSession === session else { return }
        await session.disconnect(reason: .backgroundExpiration)
        endBackgroundTaskIfNeeded()
    }

    private func handleEnteredForeground() async {
        guard case .backgrounded(let profileID) = state else { return }
        guard let profile = activeProfile, profile.id == profileID else { return }

        let expected = connectionGeneration

        endBackgroundTaskIfNeeded()

        var wasConnected = false
        if let session = activeSession {
            wasConnected = await session.connectionState == .connected
        }
        guard expected == connectionGeneration else { return }

        if wasConnected {
            state = .active(profileID: profileID)
            return
        }

        guard let session = activeSession else { return }
        state = .active(profileID: profile.id)
        await sessionEnded(session)
    }

    func sessionEnded(_ session: SSHSession) async {
        let reason = await session.endReason
        guard session === activeSession, case .active = state, let profile = activeProfile else { return }
        if switching { cancelChoice() }
        switch reason {
        case .userDisconnect, .remoteExit(.status(0)):
            await disconnect()
            return
        case .remoteExit(.status(let code)):
            interruption = "The remote process exited with status \(code)."
        case .remoteExit(.signal(let signal)):
            interruption = "The remote process ended with signal \(signal)."
        case .backgroundExpiration:
            interruption = "The background connection expired."
        case .transportLoss:
            interruption = "The network connection was lost."
        default:
            interruption = "The session ended without an exit status."
        }
        state = .reconnecting(profileID: profile.id)
        guard profile.autoReconnect, attempt == 0 else { return }
        switch reason {
        case .transportLoss, .backgroundExpiration: await retry()
        default: break
        }
    }

    func retry(manual: Bool = false) async {
        guard let previous = activeSession, let profile = activeProfile, interruption != nil,
              pendingAttach == nil, case .reconnecting = state else { return }
        retryTask?.cancel()
        connectionGeneration += 1
        let generation = connectionGeneration
        attempt = manual ? 1 : attempt + 1
        let session = SSHSession(connectionHandler: connectionHandlerFactory())
        do {
            let online = await networkPathProvider.currentPathSatisfied()
            guard generation == connectionGeneration else { return }
            guard online else { throw URLError(.notConnectedToInternet) }
            try await session.connect(profile: profile)
            try await ensureCurrent(generation, disconnecting: session)
            var entry: RemoteSessionEntry?
            if let target = reconnectTarget {
                let entries = try await discoverSessions(on: session, generation: generation)
                guard let match = Self.match(target, in: entries) else {
                    hold(session: session, profileID: profile.id, generation: generation,
                         entries: entries, missingName: target.name)
                    return
                }
                entry = match
            }
            try await replace(previous, with: session, entry: entry, generation: generation)
        } catch {
            await session.disconnect()
            guard generation == connectionGeneration else { return }
            let mismatch = await hostKeyVerifier?.takePendingMismatch(hostname: profile.host, port: profile.port)
            guard generation == connectionGeneration else { return }
            pendingHostKeyMismatch = mismatch
            let failure = SSHConnectionErrorPresentation(error: error)
            interruption = failureText(error)
            guard mismatch == nil, profile.autoReconnect, failure.isRetryable, attempt < Self.attemptLimit else { return }
            let delay = 1 << attempt
            retryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self, self.connectionGeneration == generation else { return }
                self.retryTask = nil
                await self.retry()
            }
        }
    }

    private func failureText(_ error: Error) -> String {
        let failure = SSHConnectionErrorPresentation(error: error)
        return failure.message + " " + failure.nextStep
    }

    func beginSwitch() async {
        guard let profile = activeProfile, canSend, case .active = state else { return }
        if switching { cancelChoice() }
        connectionGeneration += 1
        let generation = connectionGeneration
        switching = true
        let session = SSHSession(connectionHandler: connectionHandlerFactory())
        do {
            try await session.connect(profile: profile)
            try await ensureCurrent(generation, disconnecting: session)
            let entries = try await discoverSessions(on: session, generation: generation)
            hold(session: session, profileID: profile.id, generation: generation, entries: entries, missingName: nil)
        } catch {
            await session.disconnect()
            guard generation == connectionGeneration else { return }
            let mismatch = await hostKeyVerifier?.takePendingMismatch(hostname: profile.host, port: profile.port)
            guard generation == connectionGeneration else { return }
            switching = false
            pendingHostKeyMismatch = mismatch
            if mismatch == nil { switchFailure = failureText(error) }
        }
    }

    func cancelChoice() {
        connectionGeneration += 1
        switching = false
        let candidate = pendingAttach?.session
        pendingAttach = nil
        sessionChoice = nil
        Task { await candidate?.disconnect() }
    }

    private func replace(_ previous: SSHSession, with session: SSHSession,
                         entry: RemoteSessionEntry?, generation: Int) async throws {
        let size = await previous.ptyConfiguration
        await session.requestPTY(cols: size.cols, rows: size.rows, term: size.term)
        await session.setCellPixelSize(width: size.cellPixelWidth, height: size.cellPixelHeight)
        await session.setShellCommand(entry?.attachCommand)
        try await ensureCurrent(generation, disconnecting: session)
        let stream = try await session.openShellChannel()
        guard await session.connectionState == .connected else { throw SSHSessionError.notConnected }
        guard generation == connectionGeneration, previous === activeSession, let profile = activeProfile else {
            throw SSHSessionManagerError.superseded
        }
        preparedOutput = stream
        activate(session: session, profileID: profile.id, entry: entry)
        await previous.disconnect()
    }

    // MARK: - Private

    private func cleanupCurrentSession() async {
        scenePhaseTask?.cancel()
        scenePhaseTask = nil
        let pending = pendingAttach
        pendingAttach = nil
        sessionChoice = nil
        reconnectTarget = nil
        retryTask?.cancel()
        retryTask = nil
        interruption = nil
        attempt = 0
        switching = false
        switchFailure = nil
        pendingHostKeyMismatch = nil
        preparedOutput = nil
        let previous = activeSession
        activeSession = nil
        endBackgroundTaskIfNeeded()
        if let session = previous {
            await session.disconnect()
        }
        if let pending {
            await pending.session.disconnect()
        }
    }

    private func resolveAttachment(
        for preference: SessionAttachPreference,
        session: SSHSession,
        generation: Int
    ) async throws -> AttachResolution {
        switch preference {
        case .shell:
            return .attach(nil)
        case .pick:
            let entries = try await discoverSessions(on: session, generation: generation)
            if entries.isEmpty {
                return .attach(nil)
            }
            return .choose(entries: entries, missingName: nil)
        case .always(let backend, let name):
            let entries = try await discoverSessions(on: session, generation: generation)
            if let match = matchingEntry(in: entries, backend: backend, name: name) {
                return .attach(match)
            }
            guard !entries.contains(where: { $0.backend == backend && $0.name == name }),
                  let command = createCommand(for: backend, name: name) else {
                return .choose(entries: entries, missingName: name)
            }
            let result = try? await session.runCommand(command)
            try await ensureCurrent(generation, disconnecting: session)
            guard let result, result.termination == .exited(status: 0) else {
                return .choose(entries: entries, missingName: name)
            }
            let refreshed = try await discoverSessions(on: session, generation: generation)
            if let match = matchingEntry(in: refreshed, backend: backend, name: name) {
                return .attach(match)
            }
            return .choose(entries: refreshed, missingName: name)
        }
    }

    private func discoverSessions(on session: SSHSession, generation: Int) async throws -> [RemoteSessionEntry] {
        let entries = await sessionDiscovery(session)
        try await ensureCurrent(generation, disconnecting: session)
        return entries
    }

    private func ensureCurrent(_ generation: Int, disconnecting session: SSHSession) async throws {
        guard generation == connectionGeneration else {
            await session.disconnect()
            throw SSHSessionManagerError.superseded
        }
    }

    private func isCurrentPending(_ pending: PendingAttach) -> Bool {
        pending.generation == connectionGeneration && pendingAttach?.session === pending.session
    }

    private func activate(session: SSHSession, profileID: UUID, entry: RemoteSessionEntry?) {
        reconnectTarget = entry
        interruption = nil
        attempt = 0
        switching = false
        retryTask?.cancel()
        retryTask = nil
        pendingAttach = nil
        sessionChoice = nil
        activeSession = session
        state = .active(profileID: profileID)
        if scenePhaseTask == nil {
            startScenePhaseObservation()
        }
    }

    private func hold(
        session: SSHSession,
        profileID: UUID,
        generation: Int,
        entries: [RemoteSessionEntry],
        missingName: String?
    ) {
        pendingAttach = PendingAttach(session: session, profileID: profileID, generation: generation)
        sessionChoice = RemoteSessionChoice(profileID: profileID, entries: entries, missingName: missingName)
    }

    private func matchingEntry(
        in entries: [RemoteSessionEntry],
        backend: SessionBackendKind,
        name: String
    ) -> RemoteSessionEntry? {
        let matches = entries.filter { $0.backend == backend && $0.name == name }
        return matches.count == 1 ? matches.first : nil
    }

    static func match(_ target: RemoteSessionEntry, in entries: [RemoteSessionEntry]) -> RemoteSessionEntry? {
        let matches = entries.filter { entry in
            guard entry.backend == target.backend else { return false }
            switch entry.backend {
            case .agterm: return entry.targetID == target.targetID
            case .tmux: return entry.targetID == target.targetID && entry.name == target.name
            case .zmx: return entry.name == target.name
            }
        }
        return matches.count == 1 ? matches.first : nil
    }

    private func createCommand(for backend: SessionBackendKind, name: String) -> String? {
        sessionBackends.first { $0.kind == backend }?.createCommand(name: name)
    }

    private func failureDescription(for result: CommandResult) -> String {
        let stderr = String(decoding: result.stderr, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !stderr.isEmpty {
            return stderr
        }
        switch result.termination {
        case .exited(let status):
            return "exit status \(status)"
        case .signaled(let name):
            return "terminated by signal \(name)"
        case .failed(let message):
            return message
        case .closedWithoutStatus:
            return "closed without exit status"
        }
    }

    private func endBackgroundTaskIfNeeded() {
        if backgroundTaskID != .invalid {
            backgroundTaskProvider.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
    }

    private func startScenePhaseObservation() {
        scenePhaseTask?.cancel()
        let provider = scenePhaseProvider
        scenePhaseTask = Task { [weak self] in
            for await phase in provider.scenePhaseStream() {
                guard !Task.isCancelled else { return }
                await self?.handleScenePhaseChange(phase)
            }
        }
    }

    private func saveTerminalState(profileID: UUID, session: SSHSession, wasExplicitQuit: Bool) async {
        guard let cache = terminalStateCache else { return }
        let pty = await session.ptyConfiguration
        let state = CachedTerminalState(
            profileID: profileID,
            ptyConfiguration: CachedTerminalState.CachedPTYConfiguration(
                cols: pty.cols,
                rows: pty.rows,
                term: pty.term
            ),
            terminalTitle: "",
            cursorRow: 0,
            cursorCol: 0,
            scrollbackLineCount: 0,
            screenContent: [],
            timestamp: Date(),
            wasExplicitQuit: wasExplicitQuit
        )
        try? await cache.save(state)
    }

    private func markExplicitQuit() async {
        guard let cache = terminalStateCache, let profile = activeProfile else { return }
        let state = CachedTerminalState(
            profileID: profile.id,
            ptyConfiguration: CachedTerminalState.CachedPTYConfiguration(cols: 80, rows: 24),
            terminalTitle: "",
            cursorRow: 0,
            cursorCol: 0,
            scrollbackLineCount: 0,
            screenContent: [],
            timestamp: Date(),
            wasExplicitQuit: true
        )
        try? await cache.save(state)
    }
}

// MARK: - Default Providers

final class DefaultScenePhaseProvider: ScenePhaseProviding {
    func scenePhaseStream() -> AsyncStream<ScenePhaseValue> {
        AsyncStream { continuation in
            let center = NotificationCenter.default

            let foregroundTask = Task { @MainActor in
                for await _ in center.notifications(named: UIApplication.willEnterForegroundNotification) {
                    continuation.yield(.active)
                }
            }

            let backgroundTask = Task { @MainActor in
                for await _ in center.notifications(named: UIApplication.didEnterBackgroundNotification) {
                    continuation.yield(.background)
                }
            }

            continuation.onTermination = { @Sendable _ in
                foregroundTask.cancel()
                backgroundTask.cancel()
            }
        }
    }
}

final class DefaultNetworkPathProvider: NetworkPathProviding {
    func currentPathSatisfied() async -> Bool {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: "com.divinemarssh.networkcheck")
            monitor.pathUpdateHandler = { path in
                monitor.cancel()
                continuation.resume(returning: path.status == .satisfied)
            }
            monitor.start(queue: queue)
        }
    }
}

final class DefaultBackgroundTaskProvider: BackgroundTaskProviding {
    func beginBackgroundTask(name: String, expirationHandler: (@Sendable () -> Void)?) -> UIBackgroundTaskIdentifier {
        UIApplication.shared.beginBackgroundTask(withName: name) {
            expirationHandler?()
        }
    }

    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {
        UIApplication.shared.endBackgroundTask(identifier)
    }
}
