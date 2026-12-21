import SwiftUI

struct SessionPickerView: View {
    let choice: RemoteSessionChoice
    let creatableBackends: [SessionBackendKind]
    let onSelect: (RemoteSessionEntry?) -> Void
    let onCreate: (SessionBackendKind, String) -> Void
    let onCancel: () -> Void

    @State private var newSessionName: String = ""
    @State private var newSessionBackend: SessionBackendKind?

    private var trimmedNewSessionName: String {
        newSessionName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var resolvedNewSessionBackend: SessionBackendKind? {
        if let newSessionBackend, creatableBackends.contains(newSessionBackend) {
            return newSessionBackend
        }
        return creatableBackends.first
    }

    var body: some View {
        NavigationStack {
            List {
                if let missingName = choice.missingName {
                    Section {
                        Label("“\(missingName)” could not be matched. Choose a session.", systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(SessionBackendKind.allCases, id: \.self) { backend in
                    sessionSection(
                        backend.displayName,
                        experimental: backend.isExperimental,
                        entries: choice.entries.filter { $0.kittyWindow == nil && $0.backend == backend }
                    )
                }
                sessionSection("kitty", experimental: true, entries: choice.entries.filter { $0.kittyWindow != nil })

                Section {
                    Button {
                        onSelect(nil)
                    } label: {
                        Label("Plain shell", systemImage: "terminal")
                    }
                }

                if !creatableBackends.isEmpty {
                    newSessionSection
                }
            }
            .navigationTitle("Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel() }
                }
            }
        }
    }

    @ViewBuilder
    private func sessionSection(_ title: String, experimental: Bool, entries: [RemoteSessionEntry]) -> some View {
        if !entries.isEmpty {
            Section {
                ForEach(entries) { entry in
                    SessionPickerEntryRow(entry: entry) {
                        onSelect(entry)
                    }
                }
            } header: {
                SessionPickerBackendHeader(title: title, experimental: experimental)
            }
        }
    }

    private var newSessionSection: some View {
        Section("New session") {
            TextField("Session name", text: $newSessionName)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
                .onSubmit { create() }

            if creatableBackends.count > 1 {
                Picker("Backend", selection: Binding(
                    get: { resolvedNewSessionBackend ?? creatableBackends[0] },
                    set: { newSessionBackend = $0 }
                )) {
                    ForEach(creatableBackends, id: \.self) { backend in
                        Text(backend.displayName).tag(backend)
                    }
                }
                .pickerStyle(.segmented)
            }

            Button("Create") { create() }
                .disabled(trimmedNewSessionName.isEmpty)
        }
    }

    private func create() {
        let name = trimmedNewSessionName
        guard !name.isEmpty, let backend = resolvedNewSessionBackend else {
            return
        }
        onCreate(backend, name)
    }
}

private struct SessionPickerBackendHeader: View {
    let title: String
    let experimental: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            if experimental {
                Text("Experimental")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct SessionPickerEntryRow: View {
    let entry: RemoteSessionEntry
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayTitle)
                    .foregroundStyle(.primary)
                if !entry.detail.isEmpty {
                    Text(entry.detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .tint(.primary)
    }
}
