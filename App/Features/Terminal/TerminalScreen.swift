import SwiftUI
import UIKit

struct TerminalScreen: View {
    let profile: SSHConnectionProfile
    let sshSession: SSHSession
    @ObservedObject var appearanceViewModel: AppearanceViewModel
    let onDisconnect: () -> Void

    @State private var eventReactor: TerminalEventReactor?
    @State private var flashColor: Color?
    @State private var terminalTitle: String = ""
    @State private var connectionState: ConnectionState = .disconnected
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
        profile: SSHConnectionProfile,
        sshSession: SSHSession,
        appearanceViewModel: AppearanceViewModel,
        onDisconnect: @escaping () -> Void
    ) {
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
                sshSession: sshSession,
                terminalTitle: $terminalTitle,
                appearanceViewModel: appearanceViewModel,
                dictation: dictation,
                dictationPhase: dictation.phase,
                voiceInputEnabled: voiceInputEnabled,
                onTerminalEvent: { event in
                    eventReactor?.handle(event)
                }
            )
            .ignoresSafeArea(.container, edges: .bottom)

            if let flashColor {
                RoundedRectangle(cornerRadius: 0)
                    .stroke(flashColor, lineWidth: 4)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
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
                Text(terminalTitle.isEmpty ? "\(profile.username)@\(profile.host)" : terminalTitle)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(appearanceViewModel.currentTheme.isDark ? .white : .primary)
                    .lineLimit(1)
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
        .alert("Disconnect", isPresented: $showDisconnectAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) {
                Task {
                    await sshSession.disconnect()
                    onDisconnect()
                }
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

    private func observeConnectionState() async {
        for await state in await sshSession.connectionStateStream() {
            connectionState = state
            if state == .disconnected {
                onDisconnect()
                return
            }
        }
    }

}

