# CLAUDE.md

## Branding
- The user-facing app name is **tunlr**. Never show "DivineMarssh" in UI — that is only the internal/Xcode project name.

## Build and Test

```bash
# Build
xcodebuild build -project DivineMarssh.xcodeproj -scheme DivineMarssh -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.2'

# Test (all)
xcodebuild test -project DivineMarssh.xcodeproj -scheme DivineMarssh -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.2' -parallel-testing-enabled NO

# Test (single suite)
xcodebuild test -project DivineMarssh.xcodeproj -scheme DivineMarssh -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.2' -parallel-testing-enabled NO -only-testing:DivineMarsshTests/ProfileStoreTests

# Integration test SSH server (Docker)
docker compose up -d    # start server on port 2222
docker compose down     # stop server
```

Never launch or boot the iOS Simulator. The user tests in Xcode directly. Only use `xcodebuild build` and `xcodebuild test` for CLI verification.

## Constraints

- **Never run `xcodegen generate`** — it resets App Store configuration in pbxproj and Info.plist. The `project.yml` is a reference, not the source of truth.
- New source files must be manually added to `project.pbxproj` in 4 places: PBXFileReference, PBXGroup children, PBXBuildFile, PBXSourcesBuildPhase.
- Passwords go in Keychain, never in profile JSON.

## Key Patterns

- Swift 6 strict concurrency: all stores are actors, models are Sendable
- Tests use both Swift Testing (`@Test`, `#expect`) and XCTest (`XCTestCase`); prefer Swift Testing for new tests
- UI views use `@MainActor` isolation
- Dependency injection via protocols for testability
- Known hosts file excluded from iCloud backup

## Architecture: Settings & Appearance

Settings follow a consistent pattern: **Model → Actor Store → ViewModel → View → Terminal**.

1. `TerminalAppearance` (Codable, Sendable struct) — all terminal settings (font, theme, cursor, scrollback, toolbar buttons, shortcut packs). Uses custom `init(from:)` with `decodeIfPresent` for backward-compatible JSON decoding.
2. `AppearanceStore` (actor) — persists to `appearance.json` in Application Support
3. `AppearanceViewModel` (@MainActor, ObservableObject) — bridges actor ↔ SwiftUI
4. Settings views use `binding(\.keyPath)` helper for generic property bindings
5. `TerminalViewRepresentable.updateUIViewController()` calls `TerminalViewController.applyAppearance()` to apply settings to SwiftTerm

To add a new setting: add property with default to `TerminalAppearance` + add `decodeIfPresent` line in `init(from:)` + add UI in settings view + apply in `applyAppearance()`.

## Architecture: SSH Connections

### Connection Lifecycle
1. User taps profile → `SSHSessionManager.startSession(profile)` → creates `SSHSession` actor
2. `SSHSession.connect()` sets state to `.connecting`, delegates to `NIOSSHConnectionHandler` (`SSHTransport.swift`)
3. `NIOSSHConnectionHandler` resolves auth, validates host key (TOFU) and connects with apple/swift-nio-ssh directly over NIOTransportServices; session channels (PTY, exec, window change) are built by hand in the same file
4. On success: state → `.connected`, opens PTY (80×24, xterm-256color) + shell channel
5. `SSHTerminalDataSource` bridges SSH I/O ↔ SwiftTerm `TerminalView`
6. Disconnect: cancels shell, closes client, state → `.disconnected`

### Attaching to Remote Sessions (tmux, zmx, agterm)
- A profile's `sessionAttach` preference (shell / pick / always attach to a named session) is resolved by `SSHSessionManager` after connect: it runs discovery over exec channels, then either publishes a `RemoteSessionChoice` (ContentView shows `SessionPickerView`) or attaches directly.
- Attaching means `SSHSession.setShellCommand(entry.attachCommand)` before the session is published; `openShellChannel()` then requests a PTY and execs that command instead of a login shell. Foreground reconnect rediscovers and re-attaches the same session by backend and name.
- Backends are data: conform to `RemoteSessionBackend` (list command, parser, attach command baked into each entry, optional create command) and append to `RemoteSessionBackends.all`. Remote commands run in a non-login shell, so they extend `PATH` themselves.
- tmux attach uses `attach-session -t <session_id>`, never `new -A`: a vanished session must fail, not silently become a new one. zmx attach creates on a missing name, which is why zmx/agterm are marked experimental.
- kitty has no attach, so it is a `RemoteWindowSource`, not a backend: `RemoteSessionDiscovery` joins its windows to live tmux/zmx entries and keeps their backend, name and attach command.

### Background/Foreground Handling (`SSHSessionManager`)
- Background: caches terminal state, gracefully disconnects SSH session
- Foreground: if `autoReconnect` enabled + network available → reconnects and restores PTY config

### Authentication Methods
- **Secure Enclave key**: P-256 ECDSA, biometric-protected
- **Imported key**: Ed25519/P-256 from files, stored in Keychain
- **Password**: stored in Keychain with biometric protection

## Architecture: Terminal UI

- `SimpleTerminalAccessory` (UIInputView) — the always-visible bottom key row, a plain subview pinned to `keyboardLayoutGuide`, never an `inputAccessoryView`. Content comes from appearance settings: pinned Ctrl/Alt, the other configured keys, then favorites. No keyboard notifications and no manual keyboard height.
- Predefined shortcut packs (Shell, Tmux, Vim, Claude) are defined in `ShortcutPackCatalog`. Enabled packs open from the row's menu, which sends one shortcut; a star in the pack settings adds a shortcut to the favorites in the row.
- Voice input via on-device WhisperKit speech-to-text (not cloud-based). `DictationComposeModel` owns all dictation state; `WhisperService` only records and transcribes. `DictationBar` is hosted over the key row, so dictation never resizes the PTY.
- Links from remote output are untrusted: only a URL from `TerminalLinkValidator` may open, always after a confirmation, in the default browser.
