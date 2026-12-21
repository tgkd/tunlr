import Testing
import Foundation
import Network
@testable import DivineMarssh

// MARK: - Mock Types

final class MockSSHClient: SSHClientWrapping, @unchecked Sendable {
    var isConnected: Bool = true
    var closeCalled = false
    var disconnectCallbacks: [@Sendable () -> Void] = []
    var shellOpened = false
    var lastPTY: PTYConfiguration?
    var lastHandle: MockShellHandle?
    var lastCommand: String?
    var lastOnEnd: (@Sendable (SessionTermination) -> Void)?
    var executedCommands: [String] = []
    var commandResults: [String: CommandResult] = [:]
    var openShellError: Error?
    var executeError: Error?

    func close() async throws {
        isConnected = false
        closeCalled = true
    }

    func onDisconnect(perform: @escaping @Sendable () -> Void) {
        disconnectCallbacks.append(perform)
    }

    func execute(_ command: String) async throws -> CommandResult {
        executedCommands.append(command)
        if let executeError { throw executeError }
        return commandResults[command] ?? CommandResult(stdout: Data(), stderr: Data(), termination: .exited(status: 0))
    }

    func openShell(
        pty: PTYConfiguration,
        command: String?,
        onOutput: @escaping @Sendable (ShellOutput) -> Void,
        onEnd: @escaping @Sendable (SessionTermination) -> Void
    ) async throws -> any SSHShellHandle {
        if let openShellError { throw openShellError }
        shellOpened = true
        lastPTY = pty
        lastCommand = command
        lastOnEnd = onEnd
        let handle = MockShellHandle(onOutput: onOutput, onEnd: onEnd)
        lastHandle = handle
        return handle
    }

    func simulateDisconnect() {
        isConnected = false
        for callback in disconnectCallbacks {
            callback()
        }
    }

    func simulateEnd(_ termination: SessionTermination) {
        lastOnEnd?(termination)
    }
}

final class MockShellHandle: SSHShellHandle, @unchecked Sendable {
    var writtenData: [Data] = []
    var windowChanges: [(cols: Int, rows: Int, pixelWidth: Int, pixelHeight: Int)] = []
    var cancelled = false
    var writeError: Error?
    var windowChangeError: Error?
    let onOutput: @Sendable (ShellOutput) -> Void
    let onEnd: @Sendable (SessionTermination) -> Void

    init(
        onOutput: @escaping @Sendable (ShellOutput) -> Void,
        onEnd: @escaping @Sendable (SessionTermination) -> Void
    ) {
        self.onOutput = onOutput
        self.onEnd = onEnd
    }

    func write(_ data: Data) async throws {
        if let writeError { throw writeError }
        writtenData.append(data)
    }

    func changeWindowSize(cols: Int, rows: Int, pixelWidth: Int, pixelHeight: Int) async throws {
        if let windowChangeError { throw windowChangeError }
        windowChanges.append((cols: cols, rows: rows, pixelWidth: pixelWidth, pixelHeight: pixelHeight))
    }

    func cancel() {
        cancelled = true
    }
}

final class FailingSSHClient: SSHClientWrapping, @unchecked Sendable {
    var isConnected: Bool = false

    func close() async throws {}
    func onDisconnect(perform: @escaping @Sendable () -> Void) {}
    func execute(_ command: String) async throws -> CommandResult {
        throw SSHSessionError.notConnected
    }
    func openShell(
        pty: PTYConfiguration,
        command: String?,
        onOutput: @escaping @Sendable (ShellOutput) -> Void,
        onEnd: @escaping @Sendable (SessionTermination) -> Void
    ) async throws -> any SSHShellHandle {
        throw SSHSessionError.noActiveShell
    }
}

struct MockConnectionHandler: SSHConnectionHandling {
    let clientToReturn: any SSHClientWrapping
    let shouldFail: Bool
    let error: Error

    init(client: any SSHClientWrapping, shouldFail: Bool = false) {
        self.clientToReturn = client
        self.shouldFail = shouldFail
        self.error = SSHSessionError.authenticationFailed
    }

    init(error: Error) {
        self.clientToReturn = MockSSHClient()
        self.shouldFail = true
        self.error = error
    }

    func connect(profile: SSHConnectionProfile) async throws -> any SSHClientWrapping {
        if shouldFail {
            throw error
        }
        return clientToReturn
    }
}

enum TestTransportError: Error, Equatable {
    case connectFailed
    case openShellFailed
    case writeFailed
    case resizeFailed
    case commandFailed
}

private func waitForSessionEnd(_ session: SSHSession) async -> SSHSessionEndReason? {
    for _ in 0..<100 {
        if await session.connectionState == .disconnected {
            return await session.endReason
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await session.endReason
}

// MARK: - ConnectionState Tests

struct ConnectionStateTests {
    @Test func allCasesAreDistinct() {
        let states: [ConnectionState] = [.disconnected, .connecting, .connected, .reconnecting]
        for i in 0..<states.count {
            for j in (i + 1)..<states.count {
                #expect(states[i] != states[j])
            }
        }
    }

    @Test func equalityWorks() {
        #expect(ConnectionState.disconnected == ConnectionState.disconnected)
        #expect(ConnectionState.connecting == ConnectionState.connecting)
        #expect(ConnectionState.connected == ConnectionState.connected)
        #expect(ConnectionState.reconnecting == ConnectionState.reconnecting)
    }
}

// MARK: - SSHSession State Transition Tests

struct SSHSessionStateTests {
    private func makeTestProfile() -> SSHConnectionProfile {
        SSHConnectionProfile(
            host: "test.example.com",
            port: 22,
            username: "testuser",
            authMethod: .password
        )
    }

    @Test func initialStateIsDisconnected() async {
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: MockSSHClient()))
        let state = await session.connectionState
        #expect(state == .disconnected)
    }

    @Test func connectTransitionsToConnected() async throws {
        let mockClient = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: mockClient))

        try await session.connect(profile: makeTestProfile())

        let state = await session.connectionState
        #expect(state == .connected)
    }

    @Test func connectFailureReturnsToDisconnected() async {
        let handler = MockConnectionHandler(error: SSHSessionError.authenticationFailed)
        let session = SSHSession(connectionHandler: handler)

        do {
            try await session.connect(profile: makeTestProfile())
            Issue.record("Expected error")
        } catch {
            // Expected
        }

        let state = await session.connectionState
        #expect(state == .disconnected)
    }

    @Test func connectWhenAlreadyConnectedThrows() async throws {
        let mockClient = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: mockClient))
        try await session.connect(profile: makeTestProfile())

        await #expect(throws: SSHSessionError.self) {
            try await session.connect(profile: makeTestProfile())
        }
    }

    @Test func disconnectTransitionsToDisconnected() async throws {
        let mockClient = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: mockClient))
        try await session.connect(profile: makeTestProfile())

        await session.disconnect()

        let state = await session.connectionState
        #expect(state == .disconnected)
        #expect(mockClient.closeCalled)
    }

    @Test func disconnectWhenAlreadyDisconnectedIsNoOp() async {
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: MockSSHClient()))
        await session.disconnect()
        let state = await session.connectionState
        #expect(state == .disconnected)
    }

    @Test func disconnectAfterDisconnectIsNoOp() async throws {
        let mockClient = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: mockClient))
        try await session.connect(profile: makeTestProfile())

        await session.disconnect()
        await session.disconnect()

        let state = await session.connectionState
        #expect(state == .disconnected)
    }

    @Test func stateStreamYieldsCurrentState() async {
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: MockSSHClient()))
        let stream = await session.connectionStateStream()

        var states: [ConnectionState] = []
        for await state in stream {
            states.append(state)
            if states.count >= 1 { break }
        }

        #expect(states == [.disconnected])
    }

    @Test func stateStreamYieldsTransitions() async throws {
        let mockClient = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: mockClient))
        let stream = await session.connectionStateStream()

        var states: [ConnectionState] = []

        // Collect initial state
        for await state in stream {
            states.append(state)
            break
        }

        // Connect
        try await session.connect(profile: makeTestProfile())

        for await state in stream {
            states.append(state)
            if state == .connected { break }
        }

        #expect(states.contains(.disconnected))
        #expect(states.contains(.connected))
    }
}

// MARK: - PTY Configuration Tests

struct PTYConfigurationTests {
    @Test func defaultPTYConfiguration() async {
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: MockSSHClient()))
        let config = await session.ptyConfiguration
        #expect(config.cols == 80)
        #expect(config.rows == 24)
        #expect(config.term == "xterm-256color")
    }

    @Test func requestPTYUpdatesConfiguration() async {
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: MockSSHClient()))
        await session.requestPTY(cols: 120, rows: 40, term: "xterm")

        let config = await session.ptyConfiguration
        #expect(config.cols == 120)
        #expect(config.rows == 40)
        #expect(config.term == "xterm")
    }

    @Test func requestPTYDefaultTerm() async {
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: MockSSHClient()))
        await session.requestPTY(cols: 100, rows: 50)

        let config = await session.ptyConfiguration
        #expect(config.cols == 100)
        #expect(config.rows == 50)
        #expect(config.term == "xterm-256color")
    }

    @Test func ptyConfigurationEquality() {
        let a = PTYConfiguration(cols: 80, rows: 24, term: "xterm-256color")
        let b = PTYConfiguration(cols: 80, rows: 24, term: "xterm-256color")
        let c = PTYConfiguration(cols: 120, rows: 40, term: "xterm")
        #expect(a == b)
        #expect(a != c)
    }

    @Test func ptyConfigurationPassedToShell() async throws {
        let mockClient = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: mockClient))
        try await session.connect(profile: SSHConnectionProfile(
            host: "test", username: "user", authMethod: .password
        ))

        await session.requestPTY(cols: 132, rows: 43, term: "vt100")
        _ = try await session.openShellChannel()

        #expect(mockClient.lastPTY?.cols == 132)
        #expect(mockClient.lastPTY?.rows == 43)
        #expect(mockClient.lastPTY?.term == "vt100")
    }
}

// MARK: - Shell and Write Tests

struct SSHSessionShellTests {
    private func makeTestProfile() -> SSHConnectionProfile {
        SSHConnectionProfile(
            host: "test.example.com",
            port: 22,
            username: "testuser",
            authMethod: .password
        )
    }

    @Test func openShellWhenNotConnectedThrows() async {
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: MockSSHClient()))
        await #expect(throws: SSHSessionError.self) {
            _ = try await session.openShellChannel()
        }
    }

    @Test func writeWhenNoShellThrows() async {
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: MockSSHClient()))
        await #expect(throws: SSHSessionError.self) {
            try await session.write(Data("test".utf8))
        }
    }

    @Test func sendWindowChangeWhenNoShellThrows() async {
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: MockSSHClient()))
        await #expect(throws: SSHSessionError.self) {
            try await session.sendWindowChange(cols: 80, rows: 24)
        }
    }

    @Test func sendWindowChangeUpdatesPTYConfig() async throws {
        let mockClient = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: mockClient))
        try await session.connect(profile: makeTestProfile())
        _ = try await session.openShellChannel()

        try await session.sendWindowChange(cols: 200, rows: 50)

        let config = await session.ptyConfiguration
        #expect(config.cols == 200)
        #expect(config.rows == 50)
    }

    @Test func ptyRequestCarriesPixelSizeFromCellSize() async throws {
        let mockClient = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: mockClient))
        try await session.connect(profile: makeTestProfile())
        await session.setCellPixelSize(width: 21, height: 42)
        await session.requestPTY(cols: 100, rows: 30)
        _ = try await session.openShellChannel()

        #expect(mockClient.lastPTY?.pixelWidth == 2100)
        #expect(mockClient.lastPTY?.pixelHeight == 1260)
    }

    @Test func sendWindowChangeCarriesPixelSize() async throws {
        let mockClient = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: mockClient))
        try await session.connect(profile: makeTestProfile())
        await session.setCellPixelSize(width: 20, height: 40)
        _ = try await session.openShellChannel()

        try await session.sendWindowChange(cols: 120, rows: 45)

        let change = try #require(mockClient.lastHandle?.windowChanges.last)
        #expect(change.pixelWidth == 2400)
        #expect(change.pixelHeight == 1800)
    }
}

// MARK: - Error Type Tests

struct SSHSessionErrorTests {
    @Test func errorsAreEquatable() {
        #expect(SSHSessionError.notConnected == SSHSessionError.notConnected)
        #expect(SSHSessionError.alreadyConnected == SSHSessionError.alreadyConnected)
        #expect(SSHSessionError.noActiveShell == SSHSessionError.noActiveShell)
        #expect(SSHSessionError.authenticationFailed == SSHSessionError.authenticationFailed)
        #expect(SSHSessionError.notConnected != SSHSessionError.alreadyConnected)
    }
}

// MARK: - HostKeyValidatorAdapter Tests

struct HostKeyValidatorAdapterTests {
    @Test func extractKeyTypeEd25519() {
        var data = Data()
        let keyType = "ssh-ed25519"
        var len = UInt32(keyType.utf8.count).bigEndian
        data.append(Data(bytes: &len, count: 4))
        data.append(Data(keyType.utf8))
        data.append(Data(repeating: 0xAB, count: 32))

        let result = HostKeyValidatorAdapter.extractKeyType(from: data)
        #expect(result == "ssh-ed25519")
    }

    @Test func extractKeyTypeECDSA() {
        var data = Data()
        let keyType = "ecdsa-sha2-nistp256"
        var len = UInt32(keyType.utf8.count).bigEndian
        data.append(Data(bytes: &len, count: 4))
        data.append(Data(keyType.utf8))

        let result = HostKeyValidatorAdapter.extractKeyType(from: data)
        #expect(result == "ecdsa-sha2-nistp256")
    }

    @Test func extractKeyTypeRSA() {
        var data = Data()
        let keyType = "ssh-rsa"
        var len = UInt32(keyType.utf8.count).bigEndian
        data.append(Data(bytes: &len, count: 4))
        data.append(Data(keyType.utf8))

        let result = HostKeyValidatorAdapter.extractKeyType(from: data)
        #expect(result == "ssh-rsa")
    }

    @Test func extractKeyTypeFromEmptyDataReturnsUnknown() {
        let result = HostKeyValidatorAdapter.extractKeyType(from: Data())
        #expect(result == "unknown")
    }

    @Test func extractKeyTypeFromTruncatedDataReturnsUnknown() {
        let data = Data([0x00, 0x00, 0x00, 0x20])
        let result = HostKeyValidatorAdapter.extractKeyType(from: data)
        #expect(result == "unknown")
    }
}


struct SSHSessionEndReasonTests {
    private func makeProfile() -> SSHConnectionProfile {
        SSHConnectionProfile(
            host: "test.example.com",
            port: 22,
            username: "testuser",
            authMethod: .password
        )
    }

    private func makeConnectedSession(client: MockSSHClient) async throws -> SSHSession {
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: client))
        try await session.connect(profile: makeProfile())
        return session
    }

    @Test func userDisconnectSetsEndReason() async throws {
        let client = MockSSHClient()
        let session = try await makeConnectedSession(client: client)

        await session.disconnect()

        let reason = await session.endReason
        #expect(reason == .userDisconnect)
    }

    @Test func backgroundExpirationSetsEndReason() async throws {
        let client = MockSSHClient()
        let session = try await makeConnectedSession(client: client)

        await session.disconnect(reason: .backgroundExpiration)

        let reason = await session.endReason
        #expect(reason == .backgroundExpiration)
    }

    @Test func remoteExitStatusSetsEndReason() async throws {
        let client = MockSSHClient()
        let session = try await makeConnectedSession(client: client)
        _ = try await session.openShellChannel()

        client.simulateEnd(.exited(status: 42))

        let reason = await waitForSessionEnd(session)
        #expect(reason == .remoteExit(.status(42)))
        let termination = await session.lastTermination
        #expect(termination == .exited(status: 42))
    }

    @Test func remoteExitSignalSetsEndReason() async throws {
        let client = MockSSHClient()
        let session = try await makeConnectedSession(client: client)
        _ = try await session.openShellChannel()

        client.simulateEnd(.signaled(name: "TERM"))

        let reason = await waitForSessionEnd(session)
        #expect(reason == .remoteExit(.signal("TERM")))
    }

    @Test func closedWithoutStatusIsUnknownNotTransportLoss() async throws {
        let client = MockSSHClient()
        let session = try await makeConnectedSession(client: client)
        _ = try await session.openShellChannel()

        client.simulateEnd(.closedWithoutStatus)

        let reason = await waitForSessionEnd(session)
        #expect(reason == .unknown)
        #expect(reason != .transportLoss(nil))
    }

    @Test func failedTerminationIsTransportLossWithMessage() async throws {
        let client = MockSSHClient()
        let session = try await makeConnectedSession(client: client)
        _ = try await session.openShellChannel()

        client.simulateEnd(.failed("channel reset"))

        let reason = await waitForSessionEnd(session)
        #expect(reason == .transportLoss("channel reset"))
    }

    @Test func transportDisconnectSetsTransportLoss() async throws {
        let client = MockSSHClient()
        let session = try await makeConnectedSession(client: client)

        client.simulateDisconnect()

        let reason = await waitForSessionEnd(session)
        #expect(reason == .transportLoss(nil))
    }

    @Test func disconnectAfterRemoteExitDoesNotOverwriteReason() async throws {
        let client = MockSSHClient()
        let session = try await makeConnectedSession(client: client)
        _ = try await session.openShellChannel()
        client.simulateEnd(.exited(status: 1))
        _ = await waitForSessionEnd(session)

        await session.disconnect()

        let reason = await session.endReason
        #expect(reason == .remoteExit(.status(1)))
    }

    @Test func reconnectClearsPreviousEndReason() async throws {
        let client = MockSSHClient()
        let session = try await makeConnectedSession(client: client)
        await session.disconnect()
        let firstReason = await session.endReason
        #expect(firstReason == .userDisconnect)

        try await session.connect(profile: makeProfile())

        let resetReason = await session.endReason
        #expect(resetReason == nil)
    }
}


struct SSHSessionErrorPropagationTests {
    private func makeProfile() -> SSHConnectionProfile {
        SSHConnectionProfile(
            host: "test.example.com",
            port: 22,
            username: "testuser",
            authMethod: .password
        )
    }

    @Test func connectPropagatesUnderlyingError() async {
        let session = SSHSession(connectionHandler: MockConnectionHandler(error: TestTransportError.connectFailed))

        do {
            try await session.connect(profile: makeProfile())
            Issue.record("Expected error")
        } catch {
            #expect((error as? TestTransportError) == .connectFailed)
        }
        let reason = await session.endReason
        #expect(reason == nil)
    }

    @Test func openShellPropagatesClientError() async throws {
        let client = MockSSHClient()
        client.openShellError = TestTransportError.openShellFailed
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: client))
        try await session.connect(profile: makeProfile())

        do {
            _ = try await session.openShellChannel()
            Issue.record("Expected error")
        } catch {
            #expect((error as? TestTransportError) == .openShellFailed)
        }
        let state = await session.connectionState
        #expect(state == .connected)
    }

    @Test func writePropagatesShellError() async throws {
        let client = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: client))
        try await session.connect(profile: makeProfile())
        _ = try await session.openShellChannel()
        client.lastHandle?.writeError = TestTransportError.writeFailed

        do {
            try await session.write(Data("test".utf8))
            Issue.record("Expected error")
        } catch {
            #expect((error as? TestTransportError) == .writeFailed)
        }
    }

    @Test func windowChangePropagatesShellErrorAndKeepsPTY() async throws {
        let client = MockSSHClient()
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: client))
        try await session.connect(profile: makeProfile())
        _ = try await session.openShellChannel()
        client.lastHandle?.windowChangeError = TestTransportError.resizeFailed

        do {
            try await session.sendWindowChange(cols: 200, rows: 50)
            Issue.record("Expected error")
        } catch {
            #expect((error as? TestTransportError) == .resizeFailed)
        }
        let pty = await session.ptyConfiguration
        #expect(pty.cols == 80)
        #expect(pty.rows == 24)
    }

    @Test func runCommandPropagatesClientError() async throws {
        let client = MockSSHClient()
        client.executeError = TestTransportError.commandFailed
        let session = SSHSession(connectionHandler: MockConnectionHandler(client: client))
        try await session.connect(profile: makeProfile())

        do {
            _ = try await session.runCommand("echo test")
            Issue.record("Expected error")
        } catch {
            #expect((error as? TestTransportError) == .commandFailed)
        }
    }
}


private struct SecretBearingError: LocalizedError {
    var errorDescription: String? {
        "password=supersecret key=PRIVATE-KEY-DATA"
    }
}

struct SSHConnectionErrorPresentationTests {
    @Test func dnsFailureIsClassified() {
        let presentation = SSHConnectionErrorPresentation(error: NWError.dns(-65554))
        #expect(presentation.kind == .dns)
        #expect(presentation.isRetryable)
        #expect(!presentation.nextStep.isEmpty)
    }

    @Test func refusedFailureIsClassified() {
        let presentation = SSHConnectionErrorPresentation(error: NWError.posix(.ECONNREFUSED))
        #expect(presentation.kind == .refused)
        #expect(presentation.isRetryable)
    }

    @Test func timeoutFailureIsClassified() {
        let error = NSError(domain: NSPOSIXErrorDomain, code: Int(ETIMEDOUT))
        let presentation = SSHConnectionErrorPresentation(error: error)
        #expect(presentation.kind == .timeout)
        #expect(presentation.isRetryable)
    }

    @Test func offlineFailureIsClassified() {
        let presentation = SSHConnectionErrorPresentation(error: NWError.posix(.ENETUNREACH))
        #expect(presentation.kind == .offline)
        #expect(presentation.isRetryable)
    }

    @Test func urlErrorFallbacksAreClassified() {
        let dns = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost)
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        #expect(SSHConnectionErrorPresentation(error: dns).kind == .dns)
        #expect(SSHConnectionErrorPresentation(error: offline).kind == .offline)
    }

    @Test func wrappedUnderlyingErrorIsClassified() {
        let underlying = NSError(domain: NSPOSIXErrorDomain, code: Int(ECONNREFUSED))
        let wrapped = NSError(domain: "NIOConnectionError", code: 1, userInfo: [NSUnderlyingErrorKey: underlying])
        #expect(SSHConnectionErrorPresentation(error: wrapped).kind == .refused)
    }

    @Test func authenticationFailureIsNotRetryable() {
        let presentation = SSHConnectionErrorPresentation(error: SSHSessionError.authenticationFailed)
        #expect(presentation.kind == .authentication)
        #expect(!presentation.isRetryable)
    }

    @Test func unsupportedKeyIsNotRetryable() {
        let presentation = SSHConnectionErrorPresentation(error: SSHSessionError.unsupportedKeyType("ssh-dss"))
        #expect(presentation.kind == .unsupportedKey)
        #expect(!presentation.isRetryable)
        #expect(!presentation.message.contains("ssh-dss"))
    }

    @Test func hostKeyChangeHasNextStepAndNoPrivateData() {
        let error = HostKeyVerificationError.mismatch(
            existingFingerprint: "SHA256:private-existing-fingerprint",
            newFingerprint: "SHA256:private-new-fingerprint"
        )
        let presentation = SSHConnectionErrorPresentation(error: error)

        #expect(presentation.kind == .hostKeyChanged)
        #expect(!presentation.isRetryable)
        #expect(presentation.nextStep.contains("fingerprint"))
        for text in [presentation.title, presentation.message, presentation.nextStep] {
            #expect(!text.contains("private-existing-fingerprint"))
            #expect(!text.contains("private-new-fingerprint"))
        }
    }

    @Test func unknownErrorDoesNotExposeRawDescription() {
        let presentation = SSHConnectionErrorPresentation(error: SecretBearingError())

        #expect(presentation.kind == .unknown)
        #expect(!presentation.isRetryable)
        for text in [presentation.title, presentation.message, presentation.nextStep] {
            #expect(!text.contains("supersecret"))
            #expect(!text.contains("PRIVATE-KEY-DATA"))
        }
    }

    @Test func presentationIsStableAcrossInitialAndRetryMapping() {
        let error = SSHSessionError.authenticationFailed
        let initial = SSHConnectionErrorPresentation(error: error)
        let retry = SSHConnectionErrorPresentation.presentation(for: error)
        #expect(initial == retry)
    }

    @Test func retryabilityMatchesKind() {
        let retryable: [SSHConnectionFailureKind] = [.dns, .refused, .timeout, .offline]
        let nonRetryable: [SSHConnectionFailureKind] = [.authentication, .unsupportedKey, .hostKeyChanged, .unknown]
        for kind in retryable {
            #expect(SSHConnectionErrorPresentation(kind: kind).isRetryable)
        }
        for kind in nonRetryable {
            #expect(!SSHConnectionErrorPresentation(kind: kind).isRetryable)
        }
    }
}
