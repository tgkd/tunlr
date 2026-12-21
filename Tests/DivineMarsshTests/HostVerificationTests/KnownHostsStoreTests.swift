import XCTest
@testable import DivineMarssh

final class KnownHostsStoreTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDown() {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        super.tearDown()
    }

    private func makeStore() throws -> KnownHostsStore {
        try KnownHostsStore(directory: tempDir)
    }

    private func makeHostKey(
        hostname: String = "example.com",
        port: UInt16 = 22,
        keyType: String = "ssh-ed25519",
        publicKeyData: Data? = nil,
        fingerprint: String = "SHA256:testfingerprint"
    ) -> SSHHostKey {
        SSHHostKey(
            hostname: hostname,
            port: port,
            keyType: keyType,
            publicKeyData: publicKeyData ?? Data(repeating: 0xAB, count: 32),
            fingerprint: fingerprint,
            firstSeenDate: Date()
        )
    }

    // MARK: - Trust and Lookup

    func testTrustAndLookup() async throws {
        let store = try makeStore()
        let hostKey = makeHostKey()

        try await store.trust(hostKey: hostKey)
        let found = try await store.lookup(hostname: "example.com", port: 22, keyType: "ssh-ed25519")

        XCTAssertNotNil(found)
        XCTAssertEqual(found?.hostname, "example.com")
        XCTAssertEqual(found?.port, 22)
        XCTAssertEqual(found?.keyType, "ssh-ed25519")
        XCTAssertEqual(found?.fingerprint, "SHA256:testfingerprint")
    }

    func testLookupReturnsNilForUnknownHost() async throws {
        let store = try makeStore()
        let found = try await store.lookup(hostname: "unknown.host", port: 22, keyType: "ssh-ed25519")
        XCTAssertNil(found)
    }

    func testLookupMatchesAllFields() async throws {
        let store = try makeStore()
        let hostKey = makeHostKey(hostname: "host.com", port: 2222, keyType: "ecdsa-sha2-nistp256")

        try await store.trust(hostKey: hostKey)

        let wrongPort = try await store.lookup(hostname: "host.com", port: 22, keyType: "ecdsa-sha2-nistp256")
        XCTAssertNil(wrongPort)
        let wrongType = try await store.lookup(hostname: "host.com", port: 2222, keyType: "ssh-ed25519")
        XCTAssertNil(wrongType)
        let wrongHost = try await store.lookup(hostname: "other.com", port: 2222, keyType: "ecdsa-sha2-nistp256")
        XCTAssertNil(wrongHost)
        let correct = try await store.lookup(hostname: "host.com", port: 2222, keyType: "ecdsa-sha2-nistp256")
        XCTAssertNotNil(correct)
    }

    // MARK: - Trust replaces existing

    func testTrustReplacesExistingKeyForSameHostPortType() async throws {
        let store = try makeStore()
        let key1 = makeHostKey(publicKeyData: Data([1, 2, 3]), fingerprint: "fp1")
        let key2 = makeHostKey(publicKeyData: Data([4, 5, 6]), fingerprint: "fp2")

        try await store.trust(hostKey: key1)
        try await store.trust(hostKey: key2)

        let all = try await store.allHostKeys()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.fingerprint, "fp2")
        XCTAssertEqual(all.first?.publicKeyData, Data([4, 5, 6]))
    }

    // MARK: - Multiple hosts

    func testMultipleHosts() async throws {
        let store = try makeStore()

        try await store.trust(hostKey: makeHostKey(hostname: "host1.com"))
        try await store.trust(hostKey: makeHostKey(hostname: "host2.com"))
        try await store.trust(hostKey: makeHostKey(hostname: "host3.com"))

        let all = try await store.allHostKeys()
        XCTAssertEqual(all.count, 3)
    }

    // MARK: - Revoke

    func testRevokeRemovesAllKeysForHostPort() async throws {
        let store = try makeStore()

        try await store.trust(hostKey: makeHostKey(hostname: "revoke.me", keyType: "ssh-ed25519"))
        try await store.trust(hostKey: makeHostKey(hostname: "revoke.me", keyType: "ecdsa-sha2-nistp256"))

        try await store.revoke(hostname: "revoke.me", port: 22)

        let all = try await store.allHostKeys()
        XCTAssertTrue(all.isEmpty)
    }

    func testRevokeDoesNotAffectOtherHosts() async throws {
        let store = try makeStore()

        try await store.trust(hostKey: makeHostKey(hostname: "keep.me"))
        try await store.trust(hostKey: makeHostKey(hostname: "revoke.me"))

        try await store.revoke(hostname: "revoke.me", port: 22)

        let all = try await store.allHostKeys()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.hostname, "keep.me")
    }

    func testRevokeNonexistentIsNoOp() async throws {
        let store = try makeStore()
        try await store.revoke(hostname: "nonexistent.host", port: 22)
        let all = try await store.allHostKeys()
        XCTAssertTrue(all.isEmpty)
    }

    func testRevokeOnlyRemovesMatchingPort() async throws {
        let store = try makeStore()
        try await store.trust(hostKey: makeHostKey(hostname: "shared.example", port: 22))
        try await store.trust(hostKey: makeHostKey(hostname: "shared.example", port: 2222))

        try await store.revoke(hostname: "shared.example", port: 22)

        let all = try await store.allHostKeys()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.port, 2222)
    }

    // MARK: - Persistence across instances

    func testPersistenceAcrossInstances() async throws {
        let store1 = try makeStore()
        try await store1.trust(hostKey: makeHostKey(hostname: "persistent.host"))

        let store2 = try KnownHostsStore(directory: tempDir)
        let all = try await store2.allHostKeys()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.hostname, "persistent.host")
    }

    func testStoreInstancesOnSameDirectorySeeRevocation() async throws {
        let store1 = try makeStore()
        let store2 = try makeStore()
        try await store1.trust(hostKey: makeHostKey(hostname: "sync.example", keyType: "ssh-ed25519"))
        try await store1.trust(hostKey: makeHostKey(hostname: "sync.example", keyType: "ecdsa-sha2-nistp256"))

        let before = try await store2.lookupAll(hostname: "sync.example", port: 22)
        XCTAssertEqual(before.count, 2)

        try await store2.revoke(hostname: "sync.example", port: 22)

        let after = try await store1.lookupAll(hostname: "sync.example", port: 22)
        XCTAssertTrue(after.isEmpty)
    }

    func testSeparateDirectoriesAreIsolated() async throws {
        let storeA = try KnownHostsStore(directory: tempDir.appendingPathComponent("A", isDirectory: true))
        let storeB = try KnownHostsStore(directory: tempDir.appendingPathComponent("B", isDirectory: true))
        try await storeA.trust(hostKey: makeHostKey(hostname: "isolated.example"))

        let allA = try await storeA.allHostKeys()
        let allB = try await storeB.allHostKeys()
        XCTAssertEqual(allA.count, 1)
        XCTAssertTrue(allB.isEmpty)
    }

    // MARK: - Mismatch detection

    func testMismatchDetection() async throws {
        let store = try makeStore()
        let originalData = Data([1, 2, 3, 4, 5])
        let mismatchData = Data([6, 7, 8, 9, 10])

        try await store.trust(hostKey: makeHostKey(publicKeyData: originalData, fingerprint: "fp-original"))

        let stored = try await store.lookup(hostname: "example.com", port: 22, keyType: "ssh-ed25519")
        XCTAssertNotNil(stored)
        XCTAssertEqual(stored?.publicKeyData, originalData)
        XCTAssertNotEqual(stored?.publicKeyData, mismatchData)
    }

    func testLookupIsCaseInsensitive() async throws {
        let store = try makeStore()
        try await store.trust(hostKey: makeHostKey(hostname: "Example.COM"))

        let lower = try await store.lookup(hostname: "example.com", port: 22, keyType: "ssh-ed25519")
        let mixed = try await store.lookup(hostname: "ExAmPlE.cOm", port: 22, keyType: "ssh-ed25519")
        XCTAssertNotNil(lower)
        XCTAssertNotNil(mixed)
    }

    func testLookupIgnoresTrailingDot() async throws {
        let store = try makeStore()
        try await store.trust(hostKey: makeHostKey(hostname: "example.com."))

        let found = try await store.lookup(hostname: "example.com", port: 22, keyType: "ssh-ed25519")
        XCTAssertNotNil(found)

        let all = try await store.allHostKeys()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.hostname, "example.com")
    }

    func testTrustDoesNotDuplicateEquivalentHostnames() async throws {
        let store = try makeStore()
        try await store.trust(hostKey: makeHostKey(hostname: "example.com"))
        try await store.trust(hostKey: makeHostKey(hostname: "EXAMPLE.com."))

        let all = try await store.allHostKeys()
        XCTAssertEqual(all.count, 1)
    }

    func testIPv6BracketsAreCanonicalized() async throws {
        let store = try makeStore()
        try await store.trust(hostKey: makeHostKey(hostname: "[::1]"))

        let found = try await store.lookup(hostname: "::1", port: 22, keyType: "ssh-ed25519")
        XCTAssertNotNil(found)
    }

    func testRevokeIsCanonicalized() async throws {
        let store = try makeStore()
        try await store.trust(hostKey: makeHostKey(hostname: "revoke.example.com"))

        try await store.revoke(hostname: "Revoke.Example.Com.", port: 22)

        let all = try await store.allHostKeys()
        XCTAssertTrue(all.isEmpty)
    }

    func testUnreadableStoreBlocksLookupsAndMutations() async throws {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let fileURL = tempDir.appendingPathComponent("known_hosts.json")
        try Data("{ not json".utf8).write(to: fileURL)

        let store = try KnownHostsStore(directory: tempDir)

        do {
            _ = try await store.lookupAll(hostname: "example.com", port: 22)
            XCTFail("Expected lookupAll to fail closed")
        } catch {
            XCTAssertEqual(error as? KnownHostsStoreError, .storeUnreadable)
        }

        do {
            try await store.trust(hostKey: makeHostKey())
            XCTFail("Expected trust to fail closed")
        } catch {
            XCTAssertEqual(error as? KnownHostsStoreError, .storeUnreadable)
        }

        do {
            try await store.revoke(hostname: "example.com", port: 22)
            XCTFail("Expected revoke to fail closed")
        } catch {
            XCTAssertEqual(error as? KnownHostsStoreError, .storeUnreadable)
        }

        let preserved = try Data(contentsOf: fileURL)
        XCTAssertEqual(String(data: preserved, encoding: .utf8), "{ not json")
    }

    func testKnownHostsSettingsViewModelLoadsAndRemovesAllKeyTypesForHostPort() async throws {
        let store = try makeStore()
        let firstSeen = Date(timeIntervalSince1970: 1_700_000_000)
        let edKey = SSHHostKey(
            hostname: "multi.example.com", port: 22, keyType: "ssh-ed25519",
            publicKeyData: Data([1]), fingerprint: "SHA256:ed", firstSeenDate: firstSeen
        )
        let ecKey = SSHHostKey(
            hostname: "multi.example.com", port: 22, keyType: "ecdsa-sha2-nistp256",
            publicKeyData: Data([2]), fingerprint: "SHA256:ec", firstSeenDate: firstSeen
        )
        let otherKey = SSHHostKey(
            hostname: "other.example.com", port: 2222, keyType: "ssh-ed25519",
            publicKeyData: Data([3]), fingerprint: "SHA256:other", firstSeenDate: firstSeen
        )
        try await store.trust(hostKey: edKey)
        try await store.trust(hostKey: ecKey)
        try await store.trust(hostKey: otherKey)

        let vm = await MainActor.run { KnownHostsSettingsViewModel(store: store) }
        await vm.load()

        let loaded = await vm.keys
        let loadError = await vm.errorMessage
        XCTAssertNil(loadError)
        XCTAssertEqual(loaded.count, 3)
        XCTAssertEqual(Set(loaded.map(\.fingerprint)), Set(["SHA256:ed", "SHA256:ec", "SHA256:other"]))
        XCTAssertEqual(loaded.first?.firstSeenDate, firstSeen)
        XCTAssertEqual(loaded.filter { $0.hostname == "multi.example.com" }.map(\.keyType), ["ecdsa-sha2-nistp256", "ssh-ed25519"])
        XCTAssertEqual(KnownHostsSettingsViewModel.hostPortLabel(edKey), "multi.example.com:22")
        XCTAssertEqual(
            KnownHostsSettingsViewModel.hostPortLabel(makeHostKey(hostname: "::1")),
            "[::1]:22"
        )

        let warning = KnownHostsSettingsViewModel.removalWarning(hostname: "multi.example.com", port: 22)
        XCTAssertTrue(warning.contains("multi.example.com:22"))
        XCTAssertTrue(warning.contains("every trusted key type"))
        XCTAssertTrue(warning.contains("next connection will trust"))

        await vm.remove(hostname: "multi.example.com", port: 22)

        let remaining = await vm.keys
        let removeError = await vm.errorMessage
        XCTAssertNil(removeError)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.hostname, "other.example.com")
        let removed = try await store.lookupAll(hostname: "multi.example.com", port: 22)
        XCTAssertTrue(removed.isEmpty)
    }

    func testKnownHostsSettingsViewModelSurfacesUnreadableStoreError() async throws {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let fileURL = tempDir.appendingPathComponent("known_hosts.json")
        try Data("{ not json".utf8).write(to: fileURL)

        let store = try makeStore()
        let vm = await MainActor.run { KnownHostsSettingsViewModel(store: store) }
        await vm.load()

        let loaded = await vm.keys
        let loadError = await vm.errorMessage
        XCTAssertTrue(loaded.isEmpty)
        XCTAssertEqual(loadError, KnownHostsStoreError.storeUnreadable.errorDescription)

        await vm.remove(hostname: "example.com", port: 22)
        let removeError = await vm.errorMessage
        XCTAssertEqual(removeError, KnownHostsStoreError.storeUnreadable.errorDescription)

        let preserved = try Data(contentsOf: fileURL)
        XCTAssertEqual(String(data: preserved, encoding: .utf8), "{ not json")
    }

    // MARK: - iCloud backup exclusion

    func testFileExcludedFromBackup() async throws {
        let store = try makeStore()
        try await store.trust(hostKey: makeHostKey())

        let fileURL = tempDir.appendingPathComponent("known_hosts.json")
        let resourceValues = try fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(resourceValues.isExcludedFromBackup, true)
    }
}
