import SwiftUI

struct ConnectionEditorView: View {
    @ObservedObject var viewModel: ConnectionViewModel
    let existingProfile: SSHConnectionProfile?
    let onSave: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var host: String = ""
    @State private var portString: String = "22"
    @State private var username: String = ""
    @State private var authSelection: AuthSelection = .password
    @State private var password: String = ""
    @State private var passwordEdited: Bool = false
    @State private var selectedKeyID: UUID?
    @State private var autoReconnect: Bool = false
    @State private var keepaliveIntervalString: String = "60"
    @State private var sessionAttachSelection: SessionAttachSelection = .shell
    @State private var attachBackend: SessionBackendKind = .tmux
    @State private var attachSessionName: String = ""

    @State private var errorMessage: String?
    @State private var showingError: Bool = false
    @State private var showingAddKey: Bool = false

    enum AuthSelection: String, CaseIterable {
        case secureEnclaveKey = "Secure Enclave Key"
        case importedKey = "Imported Key"
        case password = "Password"
    }

    enum SessionAttachSelection: String, CaseIterable {
        case shell = "Shell"
        case pick = "Choose session"
        case always = "Always attach"
    }

    var isEditing: Bool { existingProfile != nil }

    var body: some View {
        Form {
            connectionSection
            authSection
            sessionSection
            advancedSection
            testSection
        }
        .navigationTitle(isEditing ? "Edit Connection" : "New Connection")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
            }
        }
        .alert("Error", isPresented: $showingError) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "Unknown error")
        }
        .sheet(isPresented: $showingAddKey) {
            NavigationStack {
                AddKeyView(
                    viewModel: KeyManagerViewModel(keyManager: viewModel.keyManager),
                    onDone: {
                        showingAddKey = false
                        Task { await viewModel.loadKeys() }
                    }
                )
            }
        }
        .task {
            await viewModel.loadKeys()
            if let profile = existingProfile {
                loadProfile(profile)
            }
        }
    }

    // MARK: - Sections

    private var connectionSection: some View {
        Section("Connection") {
            TextField("Name (optional)", text: $name)
                .autocorrectionDisabled()

            TextField("Hostname or IP", text: $host)
                .textContentType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)

            TextField("Port", text: $portString)
                .keyboardType(.numberPad)

            TextField("Username", text: $username)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
    }

    private var authSection: some View {
        Section("Authentication") {
            Picker("Method", selection: $authSelection) {
                ForEach(AuthSelection.allCases, id: \.self) { method in
                    Text(method.rawValue).tag(method)
                }
            }

            switch authSelection {
            case .secureEnclaveKey:
                seKeyPicker
            case .importedKey:
                importedKeyPicker
            case .password:
                SecureField("Password", text: Binding(
                    get: { password },
                    set: { newValue in
                        password = newValue
                        passwordEdited = true
                    }
                ))
                .textContentType(.oneTimeCode)
            }
        }
    }

    private var sessionSection: some View {
        Section("Session") {
            Picker("On connect", selection: $sessionAttachSelection) {
                ForEach(SessionAttachSelection.allCases, id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }

            if sessionAttachSelection == .always {
                Picker("Backend", selection: $attachBackend) {
                    ForEach(SessionBackendKind.allCases, id: \.self) { backend in
                        Text(backend.displayName).tag(backend)
                    }
                }
                TextField("Session name", text: $attachSessionName)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        }
    }

    private var advancedSection: some View {
        Section("Advanced") {
            HStack {
                Text("Keepalive Interval")
                Spacer()
                TextField("seconds", text: $keepaliveIntervalString)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
                Text("s")
                    .foregroundStyle(.secondary)
            }
            Toggle("Auto-Reconnect", isOn: $autoReconnect)
        }
    }

    private var testSection: some View {
        Section {
            Button {
                Task {
                    let port = UInt16(portString) ?? 22
                    await viewModel.testConnection(host: host, port: port)
                }
            } label: {
                HStack {
                    Text("Test Connection")
                    Spacer()
                    if viewModel.isTestingConnection {
                        ProgressView()
                    } else if let result = viewModel.testConnectionResult {
                        switch result {
                        case .success:
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        case .failure:
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isTestingConnection)
        }
    }

    // MARK: - Key Pickers

    private var seKeyPicker: some View {
        let seKeys = viewModel.availableKeys.filter { $0.storageType == .secureEnclave }
        return Group {
            if seKeys.isEmpty {
                Button {
                    showingAddKey = true
                } label: {
                    Label("Create Secure Enclave Key", systemImage: "plus.circle")
                        .font(.subheadline)
                }
            } else {
                Picker("Key", selection: $selectedKeyID) {
                    Text("Select a key").tag(nil as UUID?)
                    ForEach(seKeys) { key in
                        Text(key.label).tag(key.id as UUID?)
                    }
                }
                Button {
                    showingAddKey = true
                } label: {
                    Label("Create New Key", systemImage: "plus.circle")
                        .font(.subheadline)
                }
            }
        }
    }

    private var importedKeyPicker: some View {
        let importedKeys = viewModel.availableKeys.filter { $0.storageType == .keychain }
        return Group {
            if importedKeys.isEmpty {
                Button {
                    showingAddKey = true
                } label: {
                    Label("Import Key", systemImage: "plus.circle")
                        .font(.subheadline)
                }
            } else {
                Picker("Key", selection: $selectedKeyID) {
                    Text("Select a key").tag(nil as UUID?)
                    ForEach(importedKeys) { key in
                        HStack {
                            Text(key.label)
                            Text("(\(key.keyType))")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                        }
                        .tag(key.id as UUID?)
                    }
                }
                Button {
                    showingAddKey = true
                } label: {
                    Label("Import New Key", systemImage: "plus.circle")
                        .font(.subheadline)
                }
            }
        }
    }

    // MARK: - Actions

    private func loadProfile(_ profile: SSHConnectionProfile) {
        name = profile.name ?? ""
        host = profile.host
        portString = String(profile.port)
        username = profile.username
        autoReconnect = profile.autoReconnect
        keepaliveIntervalString = String(Int(profile.keepaliveInterval))

        switch profile.sessionAttach {
        case .shell:
            sessionAttachSelection = .shell
        case .pick:
            sessionAttachSelection = .pick
        case .always(let backend, let name):
            sessionAttachSelection = .always
            attachBackend = backend
            attachSessionName = name
        }

        switch profile.authMethod {
        case .secureEnclaveKey(let keyTag):
            authSelection = .secureEnclaveKey
            selectedKeyID = UUID(uuidString: keyTag)
        case .importedKey(let keyID):
            authSelection = .importedKey
            selectedKeyID = keyID
        case .password:
            authSelection = .password
        }

        Task {
            let stored = await viewModel.password(for: profile.id)
            guard !passwordEdited, let stored else { return }
            password = stored
        }
    }

    private func save() {
        let port = UInt16(portString) ?? 22

        do {
            try viewModel.validateFields(host: host, username: username, port: port)
        } catch {
            errorMessage = describeError(error)
            showingError = true
            return
        }

        guard let authMethod = buildAuthMethod() else {
            errorMessage = "Please select an SSH key."
            showingError = true
            return
        }

        guard let sessionAttach = buildSessionAttach() else {
            errorMessage = "Session name is required to always attach."
            showingError = true
            return
        }

        Task {
            do {
                let keepalive = TimeInterval(keepaliveIntervalString) ?? 60
                if var existing = existingProfile {
                    existing.name = name
                    existing.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
                    existing.port = port
                    existing.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
                    existing.authMethod = authMethod
                    existing.autoReconnect = autoReconnect
                    existing.keepaliveInterval = keepalive
                    existing.sessionAttach = sessionAttach
                    let pw = authSelection == .password && passwordEdited ? password : nil
                    try await viewModel.updateProfile(existing, password: pw)
                } else {
                    let pw = authSelection == .password ? password : nil
                    try await viewModel.addProfile(
                        host: host,
                        port: port,
                        username: username,
                        name: name,
                        authMethod: authMethod,
                        password: pw,
                        autoReconnect: autoReconnect,
                        keepaliveInterval: keepalive,
                        sessionAttach: sessionAttach
                    )
                }
                onSave()
            } catch {
                errorMessage = describeError(error)
                showingError = true
            }
        }
    }

    private func buildAuthMethod() -> SSHAuthMethod? {
        switch authSelection {
        case .secureEnclaveKey:
            guard let keyID = selectedKeyID else { return nil }
            return .secureEnclaveKey(keyTag: keyID.uuidString)
        case .importedKey:
            guard let keyID = selectedKeyID else { return nil }
            return .importedKey(keyID: keyID)
        case .password:
            return .password
        }
    }

    private func buildSessionAttach() -> SessionAttachPreference? {
        switch sessionAttachSelection {
        case .shell:
            return .shell
        case .pick:
            return .pick
        case .always:
            let name = attachSessionName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else {
                return nil
            }
            return .always(backend: attachBackend, name: name)
        }
    }

    private func describeError(_ error: Error) -> String {
        switch error {
        case ConnectionViewModelError.emptyHost:
            return "Hostname is required."
        case ConnectionViewModelError.emptyUsername:
            return "Username is required."
        case ConnectionViewModelError.invalidPort:
            return "Port must be between 1 and 65535."
        case ConnectionViewModelError.invalidHostFormat:
            return "Hostname contains invalid characters."
        case ConnectionViewModelError.invalidUsernameFormat:
            return "Username contains invalid characters."
        case ConnectionViewModelError.hostTooLong:
            return "Hostname is too long (max 253 characters)."
        case ConnectionViewModelError.usernameTooLong:
            return "Username is too long (max 128 characters)."
        case ConnectionViewModelError.invalidKeepaliveInterval:
            return "Keepalive interval must be between 0 and 86400 seconds."
        default:
            return error.localizedDescription
        }
    }
}
