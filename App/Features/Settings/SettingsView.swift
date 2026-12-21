import SwiftUI

struct SettingsView: View {
    @ObservedObject var appearanceViewModel: AppearanceViewModel
    @ObservedObject var keyManagerViewModel: KeyManagerViewModel
    let knownHostsStore: KnownHostsStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            NavigationLink {
                KeyManagerView(viewModel: keyManagerViewModel)
            } label: {
                Label("SSH Keys", systemImage: "key")
            }

            NavigationLink {
                KnownHostsSettingsView(store: knownHostsStore)
            } label: {
                Label("Known Hosts", systemImage: "checkmark.shield")
            }

            NavigationLink {
                VisualSettingsView(viewModel: appearanceViewModel)
            } label: {
                Label("Appearance", systemImage: "paintbrush")
            }

            NavigationLink {
                KeyboardSettingsView(viewModel: appearanceViewModel)
            } label: {
                Label("Keyboard", systemImage: "keyboard")
            }

            NavigationLink {
                NotificationSettingsView(viewModel: appearanceViewModel)
            } label: {
                Label("Notifications", systemImage: "bell.badge")
            }

            NavigationLink {
                VoiceInputSettingsView()
            } label: {
                Label("Voice Input", systemImage: "mic")
            }

            Section {
                Toggle("Prevent device sleep while connected", isOn: binding(\.preventDeviceSleepWhileConnected))
                Toggle("Allow remote clipboard writes", isOn: binding(\.allowRemoteClipboardWrite))
            } header: {
                Text("Behavior")
            } footer: {
                Text("When enabled, the remote host can replace your clipboard contents using OSC 52 escape sequences.")
            }

            Section {
                NavigationLink {
                    GettingStartedView()
                } label: {
                    Label("Getting Started", systemImage: "questionmark.circle")
                }
                NavigationLink {
                    AboutView()
                } label: {
                    Label("About", systemImage: "info.circle")
                }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<TerminalAppearance, T>) -> Binding<T> {
        Binding(
            get: { appearanceViewModel.appearance[keyPath: keyPath] },
            set: { newValue in
                var updated = appearanceViewModel.appearance
                updated[keyPath: keyPath] = newValue
                Task { await appearanceViewModel.update(updated) }
            }
        )
    }
}

@MainActor
final class KnownHostsSettingsViewModel: ObservableObject {
    @Published private(set) var keys: [SSHHostKey] = []
    @Published var errorMessage: String?
    @Published private(set) var hasLoaded = false

    private let store: KnownHostsStore

    init(store: KnownHostsStore) {
        self.store = store
    }

    func load() async {
        do {
            keys = Self.sorted(try await store.allHostKeys())
            errorMessage = nil
        } catch {
            keys = []
            errorMessage = Self.message(for: error)
        }
        hasLoaded = true
    }

    func remove(hostname: String, port: UInt16) async {
        do {
            try await store.revoke(hostname: hostname, port: port)
            keys = Self.sorted(try await store.allHostKeys())
            errorMessage = nil
        } catch {
            let remaining = (try? await store.allHostKeys()).map(Self.sorted) ?? []
            keys = remaining
            errorMessage = Self.message(for: error)
        }
    }

    nonisolated static func sorted(_ keys: [SSHHostKey]) -> [SSHHostKey] {
        keys.sorted { lhs, rhs in
            let lhsHost = KnownHostsStore.canonicalHostname(lhs.hostname)
            let rhsHost = KnownHostsStore.canonicalHostname(rhs.hostname)
            if lhsHost != rhsHost { return lhsHost < rhsHost }
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.keyType < rhs.keyType
        }
    }

    nonisolated static func hostPortLabel(_ hostKey: SSHHostKey) -> String {
        let host = hostKey.hostname.contains(":") && !hostKey.hostname.hasPrefix("[")
            ? "[\(hostKey.hostname)]"
            : hostKey.hostname
        return "\(host):\(hostKey.port)"
    }

    nonisolated static func removalWarning(hostname: String, port: UInt16) -> String {
        "Removing this entry deletes every trusted key type for \(hostname):\(port). The next connection will trust whatever key the server presents."
    }

    nonisolated static func message(for error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}

@MainActor
struct KnownHostsSettingsView: View {
    @StateObject private var viewModel: KnownHostsSettingsViewModel
    @State private var pendingRemoval: SSHHostKey?
    @State private var copiedKeyID: String?

    init(store: KnownHostsStore) {
        _viewModel = StateObject(wrappedValue: KnownHostsSettingsViewModel(store: store))
    }

    var body: some View {
        List {
            if let errorMessage = viewModel.errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Button("Retry") {
                        Task { await viewModel.load() }
                    }
                } header: {
                    Text("Known Hosts Error")
                }
            }

            if viewModel.keys.isEmpty {
                if viewModel.errorMessage == nil && viewModel.hasLoaded {
                    ContentUnavailableView(
                        "No Known Hosts",
                        systemImage: "checkmark.shield",
                        description: Text("Host keys are saved automatically when you first connect.")
                    )
                }
            } else {
                Section {
                    ForEach(viewModel.keys) { hostKey in
                        KnownHostRow(
                            hostKey: hostKey,
                            isCopied: copiedKeyID == hostKey.id,
                            onCopy: { copyFingerprint(hostKey) }
                        )
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                pendingRemoval = hostKey
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text("Trusted Host Keys")
                } footer: {
                    Text("Removing an entry deletes every key type for that host and port. The next connection will trust whatever key the server presents.")
                }
            }
        }
        .navigationTitle("Known Hosts")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.load()
        }
        .refreshable {
            await viewModel.load()
        }
        .confirmationDialog(
            "Remove Trusted Host?",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { presented in if !presented { pendingRemoval = nil } }
            ),
            presenting: pendingRemoval
        ) { hostKey in
            Button("Remove \(KnownHostsSettingsViewModel.hostPortLabel(hostKey))", role: .destructive) {
                Task {
                    await viewModel.remove(hostname: hostKey.hostname, port: hostKey.port)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { hostKey in
            Text(KnownHostsSettingsViewModel.removalWarning(hostname: hostKey.hostname, port: hostKey.port))
        }
    }

    private func copyFingerprint(_ hostKey: SSHHostKey) {
        UIPasteboard.general.string = hostKey.fingerprint
        copiedKeyID = hostKey.id
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copiedKeyID == hostKey.id {
                copiedKeyID = nil
            }
        }
    }
}

@MainActor
private struct KnownHostRow: View {
    let hostKey: SSHHostKey
    let isCopied: Bool
    let onCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(KnownHostsSettingsViewModel.hostPortLabel(hostKey))
                    .font(.body.monospaced())
                Spacer()
                Text(hostKey.keyType)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(hostKey.fingerprint)
                .font(.caption2.monospaced())
                .textSelection(.enabled)
            HStack {
                Text("First seen \(hostKey.firstSeenDate.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onCopy) {
                    Label(
                        isCopied ? "Copied" : "Copy Fingerprint",
                        systemImage: isCopied ? "checkmark" : "doc.on.doc"
                    )
                    .font(.caption)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 2)
    }
}
