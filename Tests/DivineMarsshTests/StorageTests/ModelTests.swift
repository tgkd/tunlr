import XCTest
@testable import DivineMarssh

final class ModelTests: XCTestCase {

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    // MARK: - SSHAuthMethod round-trips

    func testAuthMethodSecureEnclaveRoundTrip() throws {
        let method = SSHAuthMethod.secureEnclaveKey(keyTag: "com.test.key1")
        let data = try encoder.encode(method)
        let decoded = try decoder.decode(SSHAuthMethod.self, from: data)
        XCTAssertEqual(decoded, method)
    }

    func testAuthMethodImportedKeyRoundTrip() throws {
        let id = UUID()
        let method = SSHAuthMethod.importedKey(keyID: id)
        let data = try encoder.encode(method)
        let decoded = try decoder.decode(SSHAuthMethod.self, from: data)
        XCTAssertEqual(decoded, method)
    }

    func testAuthMethodPasswordRoundTrip() throws {
        let method = SSHAuthMethod.password
        let data = try encoder.encode(method)
        let decoded = try decoder.decode(SSHAuthMethod.self, from: data)
        XCTAssertEqual(decoded, method)
    }

    // MARK: - SSHHostKey round-trip

    func testHostKeyRoundTrip() throws {
        let hostKey = SSHHostKey(
            hostname: "example.com",
            port: 22,
            keyType: "ssh-ed25519",
            publicKeyData: Data([0x01, 0x02, 0x03]),
            fingerprint: "SHA256:abc123",
            firstSeenDate: Date(timeIntervalSince1970: 1700000000)
        )
        let data = try encoder.encode(hostKey)
        let decoded = try decoder.decode(SSHHostKey.self, from: data)
        XCTAssertEqual(decoded, hostKey)
        XCTAssertEqual(decoded.id, "example.com:22:ssh-ed25519")
    }

    // MARK: - SSHIdentity round-trip

    func testIdentityRoundTrip() throws {
        let identity = SSHIdentity(
            id: UUID(),
            label: "My Key",
            keyType: "ecdsa-sha2-nistp256",
            publicKeyData: Data([0xAA, 0xBB]),
            createdAt: Date(timeIntervalSince1970: 1700000000),
            storageType: .secureEnclave
        )
        let data = try encoder.encode(identity)
        let decoded = try decoder.decode(SSHIdentity.self, from: data)
        XCTAssertEqual(decoded, identity)
    }

    func testIdentityKeychainStorageType() throws {
        let identity = SSHIdentity(
            id: UUID(),
            label: "Imported",
            keyType: "ssh-ed25519",
            publicKeyData: Data([0x01]),
            createdAt: Date(timeIntervalSince1970: 1700000000),
            storageType: .keychain
        )
        let data = try encoder.encode(identity)
        let decoded = try decoder.decode(SSHIdentity.self, from: data)
        XCTAssertEqual(decoded.storageType, .keychain)
    }

    // MARK: - SSHConnectionProfile round-trip

    func testConnectionProfileRoundTrip() throws {
        let profile = SSHConnectionProfile(
            host: "192.168.1.1",
            port: 2222,
            username: "admin",
            authMethod: .password,
            lastConnected: Date(timeIntervalSince1970: 1700000000),
            autoReconnect: true
        )
        let data = try encoder.encode(profile)
        let decoded = try decoder.decode(SSHConnectionProfile.self, from: data)
        XCTAssertEqual(decoded, profile)
    }

    func testConnectionProfileDefaultValues() {
        let profile = SSHConnectionProfile(
            host: "server.local",
            username: "user",
            authMethod: .secureEnclaveKey(keyTag: "tag")
        )
        XCTAssertEqual(profile.port, 22)
        XCTAssertNil(profile.lastConnected)
        XCTAssertFalse(profile.autoReconnect)
    }

    func testConnectionProfileWithImportedKey() throws {
        let keyID = UUID()
        let profile = SSHConnectionProfile(
            host: "host.com",
            username: "deploy",
            authMethod: .importedKey(keyID: keyID)
        )
        let data = try encoder.encode(profile)
        let decoded = try decoder.decode(SSHConnectionProfile.self, from: data)
        XCTAssertEqual(decoded.authMethod, .importedKey(keyID: keyID))
    }

    func testConnectionProfileWithoutSessionAttachDecodesToShell() throws {
        let profile = SSHConnectionProfile(
            host: "legacy.example.com",
            username: "user",
            authMethod: .password,
            sessionAttach: .always(backend: .zmx, name: "old")
        )
        let encoded = try encoder.encode(profile)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNotNil(object.removeValue(forKey: "sessionAttach"))
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try decoder.decode(SSHConnectionProfile.self, from: legacyData)
        XCTAssertEqual(decoded.sessionAttach, .shell)
        XCTAssertEqual(decoded.host, "legacy.example.com")
    }

    func testSessionAttachPreferenceRoundTrips() throws {
        let preferences: [SessionAttachPreference] = [
            .shell,
            .pick,
            .always(backend: .tmux, name: "work"),
            .always(backend: .zmx, name: "build"),
            .always(backend: .agterm, name: "agent")
        ]
        for preference in preferences {
            let data = try encoder.encode(preference)
            let decoded = try decoder.decode(SessionAttachPreference.self, from: data)
            XCTAssertEqual(decoded, preference)
        }
    }

    func testConnectionProfileSessionAttachRoundTrip() throws {
        let profile = SSHConnectionProfile(
            host: "host.com",
            username: "deploy",
            authMethod: .password,
            sessionAttach: .always(backend: .agterm, name: "main")
        )
        let data = try encoder.encode(profile)
        let decoded = try decoder.decode(SSHConnectionProfile.self, from: data)
        XCTAssertEqual(decoded.sessionAttach, .always(backend: .agterm, name: "main"))
    }

    func testAppearanceWithLegacyToolbarSizeKeepsCustomSettings() throws {
        let data = Data(#"{"toolbarSize":"large","fontSize":19,"toolbarButtons":["alt","arrowLeft"]}"#.utf8)
        let decoded = try decoder.decode(TerminalAppearance.self, from: data)
        XCTAssertEqual(decoded.fontSize, 19)
        XCTAssertEqual(decoded.toolbarButtons, [.alt, .arrowLeft])
    }

    func testAppearanceDefaultsIncludeShiftTab() throws {
        XCTAssertEqual(TerminalAppearance().toolbarButtons, [.esc, .ctrl, .tab, .shiftTab])
        let decoded = try decoder.decode(TerminalAppearance.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded.toolbarButtons, TerminalAppearance.defaultToolbarButtons)
        XCTAssertEqual(decoded.toolbarButtons, [.esc, .ctrl, .tab, .shiftTab])
    }

    func testAppearance16DecodingPreservesCustomOrderThemeShortcutsAndFavorites() throws {
        let json = #"""
        {
          "fontName": "firaCode",
          "fontSize": 18,
          "themeName": "dracula",
          "cursorStyle": "bar",
          "cursorBlink": false,
          "scrollbackSize": 10000,
          "toolbarButtons": ["slash", "arrowLeft", "ctrl", "esc", "tab", "alt", "arrowUp"],
          "enabledShortcutPacks": ["vim", "shell"],
          "favoriteShortcuts": [
            {"label": "Save", "shortcutDisplay": ":w", "icon": "square.and.arrow.down", "bytes": [27, 58, 119, 13]}
          ],
          "customizedPacks": [
            "shell", [
              {"label": "Custom", "shortcutDisplay": "Ctrl+X", "icon": "star", "bytes": [24]}
            ]
          ]
        }
        """#
        let decoded = try decoder.decode(TerminalAppearance.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.fontName, .firaCode)
        XCTAssertEqual(decoded.fontSize, 18)
        XCTAssertEqual(decoded.themeName, .dracula)
        XCTAssertEqual(decoded.cursorStyle, .bar)
        XCTAssertFalse(decoded.cursorBlink)
        XCTAssertEqual(decoded.scrollbackSize, .lines10K)
        XCTAssertEqual(decoded.toolbarButtons, [.slash, .arrowLeft, .ctrl, .esc, .tab, .alt, .arrowUp])
        XCTAssertEqual(decoded.enabledShortcutPacks, [.vim, .shell])
        let favorite = Shortcut(label: "Save", shortcutDisplay: ":w", icon: "square.and.arrow.down", bytes: [27, 58, 119, 13])
        XCTAssertEqual(decoded.favoriteShortcuts, [favorite])
        let custom = Shortcut(label: "Custom", shortcutDisplay: "Ctrl+X", icon: "star", bytes: [24])
        XCTAssertEqual(decoded.shortcuts(for: .shell), [custom])
        XCTAssertEqual(decoded.shortcuts(for: .vim), ShortcutPackCatalog.shortcuts(for: .vim))
        XCTAssertFalse(decoded.useMetalRenderer)
        XCTAssertFalse(decoded.preventDeviceSleepWhileConnected)
        XCTAssertFalse(decoded.allowRemoteClipboardWrite)
    }

    // MARK: - Sendable conformance (compile-time check)

    func testModelsSendable() {
        let profile: any Sendable = SSHConnectionProfile(
            host: "h", username: "u", authMethod: .password
        )
        let hostKey: any Sendable = SSHHostKey(
            hostname: "h", port: 22, keyType: "t",
            publicKeyData: Data(), fingerprint: "f",
            firstSeenDate: Date()
        )
        let identity: any Sendable = SSHIdentity(
            id: UUID(), label: "l", keyType: "t",
            publicKeyData: Data(), createdAt: Date(),
            storageType: .secureEnclave
        )
        let method: any Sendable = SSHAuthMethod.password
        XCTAssertNotNil(profile)
        XCTAssertNotNil(hostKey)
        XCTAssertNotNil(identity)
        XCTAssertNotNil(method)
    }
}
