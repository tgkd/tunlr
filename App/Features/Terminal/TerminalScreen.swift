import SwiftUI
import UIKit
import class SwiftTerm.TerminalView

struct TerminalScreen: View {
    @ObservedObject var manager: SSHSessionManager
    @State private var review: PasteDraft?
    @State private var pasteFailed = false
    let profile: SSHConnectionProfile
    let sshSession: SSHSession
    @ObservedObject var appearanceViewModel: AppearanceViewModel
    let onDisconnect: () -> Void

    @State private var eventReactor: TerminalEventReactor?
    @State private var flashColor: Color?
    @State private var terminalTitle: String = ""
    @State private var connectionState: ConnectionState = .disconnected
    @State private var showSwitchWarning = false
    @State private var showDisconnectAlert = false
    @AppStorage("voiceInputEnabled") private var voiceInputEnabled = false
    @State private var dictation: DictationComposeModel
    @State private var showAppearance = false
    @State private var showNotifications = false
    @Environment(\.dismiss) private var dismiss

    private var themeBackgroundColor: Color {
        appearanceViewModel.currentTheme.backgroundColor.swiftUIColor
    }

    init(
        manager: SSHSessionManager,
        profile: SSHConnectionProfile,
        sshSession: SSHSession,
        appearanceViewModel: AppearanceViewModel,
        onDisconnect: @escaping () -> Void
    ) {
        self.manager = manager
        self.profile = profile
        self.sshSession = sshSession
        _appearanceViewModel = ObservedObject(wrappedValue: appearanceViewModel)
        self.onDisconnect = onDisconnect
        _dictation = State(initialValue: DictationComposeModel(send: { data in
            _ = try? await sshSession.write(data)
        }))
    }

    var body: some View {
        ZStack {
            themeBackgroundColor
                .ignoresSafeArea()

            TerminalViewRepresentable(
                manager: manager,
                sshSession: sshSession,
                terminalTitle: $terminalTitle,
                appearanceViewModel: appearanceViewModel,
                dictation: dictation,
                dictationPhase: dictation.phase,
                voiceInputEnabled: voiceInputEnabled,
                onReview: { text, view in
                    let draft = PasteDraft(text: text ?? "", view: view)
                    if let text, !ReviewedPaste.needsReview(text) {
                        send(draft, enter: false, confirmed: false)
                    } else {
                        review = draft
                    }
                },
                onTerminalEvent: { event in
                    eventReactor?.handle(event)
                }
            )
            .ignoresSafeArea(.container, edges: .bottom)

            .disabled(!manager.canSend)
            .allowsHitTesting(manager.canSend)
            if let flashColor {
                RoundedRectangle(cornerRadius: 0)
                    .stroke(flashColor, lineWidth: 4)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .top) {
            if let message = manager.interruption {
                VStack(spacing: 8) {
                    Text(message)
                    if manager.plainShell { Text("Reconnecting starts a new shell.") }
                    if manager.attempt > 0 {
                        Text("Attempt \(manager.attempt) of \(SSHSessionManager.attemptLimit)")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Retry") { Task { await manager.retry(manual: true) } }
                            .buttonStyle(.borderedProminent)
                        Button("Close", action: onDisconnect).buttonStyle(.bordered)
                    }
                }
                .font(.callout)
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: .infinity)
                .background(.regularMaterial)
            } else if manager.switching && manager.sessionChoice == nil {
                HStack(spacing: 14) {
                    Text("Opening session")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                    Button("Cancel") { manager.cancelChoice() }
                        .lineLimit(1)
                        .fixedSize()
                }
                .font(.callout)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
            }
        }
        .ignoresSafeArea(.keyboard)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showDisconnectAlert = true
                } label: {
                    connectionIndicator
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            ToolbarItem(placement: .principal) {
                Button {
                    if manager.plainShell { showSwitchWarning = true }
                    else { Task { await manager.beginSwitch() } }
                } label: {
                    HStack(spacing: 4) {
                        VStack {
                            let address = "\(profile.username)@\(profile.host)"
                            Text(profile.name ?? (terminalTitle.isEmpty ? address : terminalTitle))
                                .font(.subheadline.monospaced())
                            if profile.name != nil { Text(address).font(.caption).foregroundStyle(.secondary) }
                        }
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(!manager.canSend || manager.switching)
                .accessibilityHint("Switch sessions")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showAppearance = true
                    } label: {
                        Label("Appearance", systemImage: "paintbrush")
                    }
                    Button {
                        showNotifications = true
                    } label: {
                        Label("Notifications", systemImage: "bell.badge")
                    }
                } label: {
                    Image(systemName: "gearshape")
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .tint(appearanceViewModel.currentTheme.isDark ? .white : .primary)
            }
        }
        .sheet(item: $review) { draft in
            PasteEditor(draft: draft) { edited, enter, confirmed in
                send(edited, enter: enter, confirmed: confirmed)
            }
        }
        .alert("Text was not sent", isPresented: $pasteFailed) {
            Button("OK") {}
        }
        .sheet(isPresented: $showAppearance) {
            NavigationStack {
                VisualSettingsView(viewModel: appearanceViewModel)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showAppearance = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showNotifications) {
            NavigationStack {
                NotificationSettingsView(viewModel: appearanceViewModel)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showNotifications = false }
                        }
                    }
            }
        }
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(appearanceViewModel.currentTheme.backgroundColor.swiftUIColor, for: .navigationBar)
        .toolbarColorScheme(appearanceViewModel.currentTheme.isDark ? .dark : .light, for: .navigationBar)
        .preferredColorScheme(appearanceViewModel.currentTheme.isDark ? .dark : .light)
        .alert("Switch sessions?", isPresented: $showSwitchWarning) {
            Button("Cancel", role: .cancel) {}
            Button("Continue") { Task { await manager.beginSwitch() } }
        } message: {
            Text("Opening another session will close this shell. Unsaved work may be lost.")
        }
        .alert("Could Not Switch Sessions", isPresented: Binding(
            get: { manager.switchFailure != nil },
            set: { if !$0 { manager.switchFailure = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(manager.switchFailure ?? "")
        }
        .alert("Disconnect", isPresented: $showDisconnectAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) {
                onDisconnect()
            }
        } message: {
            Text("Are you sure you want to disconnect from \(profile.host)?")
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            dictation.cancel()
        }
        .onDisappear {
            dictation.cancel()
        }
        .task {
            await observeConnectionState()
        }
        .task {
            if voiceInputEnabled {
                await dictation.prewarm()
            }
        }
        .onAppear {
            let reactor = TerminalEventReactor(appearanceViewModel: appearanceViewModel)
            reactor.onFlash = { style in
                let color: Color = switch style {
                case .bell: .orange
                case .success: .green
                case .failure: .red
                }
                withAnimation(.easeIn(duration: 0.05)) { flashColor = color }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    withAnimation(.easeOut(duration: 0.2)) { flashColor = nil }
                }
            }
            eventReactor = reactor
        }
        .onChange(of: terminalTitle) { _, newTitle in
            eventReactor?.updateTitle(newTitle)
        }
    }

    @ViewBuilder
    private var connectionIndicator: some View {
        switch connectionState {
        case .connected:
            Circle()
                .fill(Color(red: 0.3, green: 0.85, blue: 0.4))
                .frame(width: 8, height: 8)
        case .connecting, .reconnecting:
            ProgressView()
                .tint(.white)
                .scaleEffect(0.6)
        case .disconnected:
            Circle()
                .fill(Color(red: 1.0, green: 0.3, blue: 0.3))
                .frame(width: 8, height: 8)
        }
    }

    private func send(_ draft: PasteDraft, enter: Bool, confirmed: Bool) {
        guard let data = ReviewedPaste.encode(draft.text, bracketed: draft.bracketed, confirmed: confirmed,
                                              enter: enter, current: manager.activeSession === sshSession && manager.canSend) else {
            pasteFailed = true
            return
        }
        Task {
            do { try await sshSession.write(data) }
            catch { pasteFailed = true }
        }
    }

    private func observeConnectionState() async {
        for await state in await sshSession.connectionStateStream() {
            connectionState = state
            if state == .disconnected {
                guard !Task.isCancelled else { return }
                dictation.cancel()
                review = nil
                await manager.sessionEnded(sshSession)
                return
            }
        }
    }

}

private struct PasteDraft: Identifiable {
    let id = UUID()
    var text: String
    let view: TerminalView
    @MainActor var bracketed: Bool { view.terminalStateSnapshot().bracketedPasteMode }
}

private struct PasteEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: PasteDraft
    let send: (PasteDraft, Bool, Bool) -> Void
    @State private var confirm = false
    @State private var appendEnter = false
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $draft.text)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($editing)
                if draft.text.unicodeScalars.last.map({ CharacterSet.newlines.contains($0) }) == true {
                    Label("Ends with a line break", systemImage: "return")
                }
                if !draft.bracketed {
                    Label("Line breaks may run commands immediately.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                }
                HStack {
                    Button("Paste") { submit(false) }.buttonStyle(.borderedProminent)
                    Button("Paste + Enter") { submit(true) }.buttonStyle(.bordered)
                }
                .disabled(draft.text.isEmpty)
            }
            .padding()
            .navigationTitle("Compose")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear { editing = true }
            .alert("Line breaks may run commands immediately.", isPresented: $confirm) {
                Button("Cancel", role: .cancel) {}
                Button(appendEnter ? "Paste + Enter" : "Paste", role: .destructive) {
                    dismiss()
                    send(draft, appendEnter, true)
                }
            }
        }
    }

    private func submit(_ enter: Bool) {
        if !draft.bracketed && ReviewedPaste.multiline(draft.text) {
            appendEnter = enter
            confirm = true
        } else {
            dismiss()
            send(draft, enter, false)
        }
    }
}
