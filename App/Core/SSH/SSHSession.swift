import Foundation

enum ShellOutput: Sendable {
    case stdout(Data)
    case stderr(Data)
}

struct PTYConfiguration: Sendable, Equatable {
    var cols: Int
    var rows: Int
    var term: String
    var cellPixelWidth: Int
    var cellPixelHeight: Int

    init(
        cols: Int = 80,
        rows: Int = 24,
        term: String = "xterm-256color",
        cellPixelWidth: Int = 0,
        cellPixelHeight: Int = 0
    ) {
        self.cols = cols
        self.rows = rows
        self.term = term
        self.cellPixelWidth = cellPixelWidth
        self.cellPixelHeight = cellPixelHeight
    }

    var pixelWidth: Int { cols * cellPixelWidth }
    var pixelHeight: Int { rows * cellPixelHeight }
}

enum SessionTermination: Sendable, Equatable {
    case exited(status: Int)
    case signaled(name: String)
    case failed(String)
    case closedWithoutStatus
}

struct CommandResult: Sendable, Equatable {
    let stdout: Data
    let stderr: Data
    let termination: SessionTermination

    var standardOutput: String {
        String(decoding: stdout, as: UTF8.self)
    }
}

enum SSHSessionError: Error, Equatable {
    case notConnected
    case alreadyConnected
    case noActiveShell
    case authenticationFailed
    case unsupportedKeyType(String)
}

// MARK: - Testability Protocols

protocol SSHConnectionHandling: Sendable {
    func connect(profile: SSHConnectionProfile) async throws -> any SSHClientWrapping
}

protocol SSHClientWrapping: AnyObject, Sendable {
    var isConnected: Bool { get }
    func close() async throws
    func onDisconnect(perform: @escaping @Sendable () -> Void)
    func openShell(
        pty: PTYConfiguration,
        command: String?,
        onOutput: @escaping @Sendable (ShellOutput) -> Void,
        onEnd: @escaping @Sendable (SessionTermination) -> Void
    ) async throws -> any SSHShellHandle
    func execute(_ command: String) async throws -> CommandResult
}

protocol SSHShellHandle: Sendable {
    func write(_ data: Data) async throws
    func changeWindowSize(cols: Int, rows: Int, pixelWidth: Int, pixelHeight: Int) async throws
    func cancel()
}

// MARK: - SSHSession Actor

actor SSHSession {
    private(set) var connectionState: ConnectionState = .disconnected
    private(set) var ptyConfiguration: PTYConfiguration = PTYConfiguration()
    private(set) var lastTermination: SessionTermination?
    private(set) var shellCommand: String?
    private(set) var endReason: SSHSessionEndReason?

    private var client: (any SSHClientWrapping)?
    private var shellHandle: (any SSHShellHandle)?
    private var keepaliveTask: Task<Void, Never>?
    private var stateContinuations: [UUID: AsyncStream<ConnectionState>.Continuation] = [:]
    private var connectionToken = 0

    private let connectionHandler: any SSHConnectionHandling

    init(connectionHandler: any SSHConnectionHandling) {
        self.connectionHandler = connectionHandler
    }

    init(
        hostKeyVerifier: HostKeyVerifier,
        keyManager: KeyManager,
        profileStore: ProfileStore
    ) {
        self.connectionHandler = NIOSSHConnectionHandler(
            hostKeyVerifier: hostKeyVerifier,
            keyManager: keyManager,
            profileStore: profileStore
        )
    }

    func connectionStateStream() -> AsyncStream<ConnectionState> {
        let id = UUID()
        return AsyncStream { continuation in
            continuation.yield(self.connectionState)
            self.stateContinuations[id] = continuation
            continuation.onTermination = { @Sendable [weak self] _ in
                Task { await self?.removeStateContinuation(id: id) }
            }
        }
    }

    func connect(profile: SSHConnectionProfile) async throws {
        guard connectionState == .disconnected else {
            throw SSHSessionError.alreadyConnected
        }

        endReason = nil
        lastTermination = nil
        connectionToken += 1
        let token = connectionToken
        updateState(.connecting)

        do {
            let newClient = try await connectionHandler.connect(profile: profile)
            guard token == connectionToken, connectionState == .connecting else {
                try? await newClient.close()
                throw SSHSessionError.notConnected
            }
            self.client = newClient
            updateState(.connected)

            newClient.onDisconnect { [weak self] in
                Task { await self?.handleTransportDisconnect(token: token) }
            }

            startKeepalive(interval: profile.keepaliveInterval)
        } catch {
            if token == connectionToken, connectionState == .connecting {
                updateState(.disconnected)
            }
            throw error
        }
    }

    func disconnect(reason: SSHSessionEndReason = .userDisconnect) async {
        await finish(reason: reason)
    }

    func requestPTY(cols: Int, rows: Int, term: String = "xterm-256color") {
        ptyConfiguration = PTYConfiguration(
            cols: cols,
            rows: rows,
            term: term,
            cellPixelWidth: ptyConfiguration.cellPixelWidth,
            cellPixelHeight: ptyConfiguration.cellPixelHeight
        )
    }

    func setCellPixelSize(width: Int, height: Int) {
        ptyConfiguration.cellPixelWidth = width
        ptyConfiguration.cellPixelHeight = height
    }

    func setShellCommand(_ command: String?) {
        shellCommand = command
    }

    func openShellChannel(command: String? = nil) async throws -> AsyncStream<ShellOutput> {
        guard let client, connectionState == .connected else {
            throw SSHSessionError.notConnected
        }

        let (stream, continuation) = AsyncStream<ShellOutput>.makeStream()
        lastTermination = nil

        let handle = try await client.openShell(
            pty: ptyConfiguration,
            command: command ?? shellCommand,
            onOutput: { data in
                continuation.yield(data)
            },
            onEnd: { [weak self] termination in
                continuation.finish()
                Task { await self?.handleShellEnded(termination) }
            }
        )

        guard connectionState == .connected else {
            handle.cancel()
            return stream
        }
        self.shellHandle = handle
        return stream
    }

    func runCommand(_ command: String) async throws -> CommandResult {
        guard let client, connectionState == .connected else {
            throw SSHSessionError.notConnected
        }
        return try await client.execute(command)
    }

    func sendWindowChange(cols: Int, rows: Int) async throws {
        guard let shellHandle else {
            throw SSHSessionError.noActiveShell
        }
        try await shellHandle.changeWindowSize(
            cols: cols,
            rows: rows,
            pixelWidth: cols * ptyConfiguration.cellPixelWidth,
            pixelHeight: rows * ptyConfiguration.cellPixelHeight
        )
        ptyConfiguration.cols = cols
        ptyConfiguration.rows = rows
    }

    func write(_ data: Data) async throws {
        guard let shellHandle else {
            throw SSHSessionError.noActiveShell
        }
        try await shellHandle.write(data)
    }

    // MARK: - Private

    private func updateState(_ state: ConnectionState) {
        connectionState = state
        for continuation in stateContinuations.values {
            continuation.yield(state)
        }
    }

    private func removeStateContinuation(id: UUID) {
        stateContinuations.removeValue(forKey: id)
    }

    private func startKeepalive(interval: TimeInterval) {
        guard interval.isFinite,
              interval >= SSHConnectionProfile.minimumKeepaliveInterval else { return }
        let bounded = min(interval, SSHConnectionProfile.maximumKeepaliveInterval)
        keepaliveTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(bounded))
                guard !Task.isCancelled else { break }
                self.sendKeepalive()
            }
        }
    }

    private func sendKeepalive() {
        guard connectionState == .connected, let shellHandle else { return }
        Task { try? await shellHandle.write(Data()) }
    }

    private func finish(reason: SSHSessionEndReason) async {
        guard connectionState != .disconnected else { return }
        connectionToken += 1
        endReason = reason
        keepaliveTask?.cancel()
        keepaliveTask = nil

        let handle = shellHandle
        shellHandle = nil
        handle?.cancel()

        let currentClient = client
        client = nil
        updateState(.disconnected)
        if let currentClient {
            try? await currentClient.close()
        }
    }

    private func handleTransportDisconnect(token: Int) async {
        guard token == connectionToken, connectionState != .disconnected else { return }
        await finish(reason: .transportLoss(nil))
    }

    private func handleShellEnded(_ termination: SessionTermination) async {
        guard connectionState == .connected else { return }
        lastTermination = termination
        shellHandle = nil
        let reason: SSHSessionEndReason = switch termination {
        case .exited(let status):
            .remoteExit(.status(status))
        case .signaled(let name):
            .remoteExit(.signal(name))
        case .failed(let message):
            .transportLoss(message)
        case .closedWithoutStatus:
            .unknown
        }
        await finish(reason: reason)
    }
}
