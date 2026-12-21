import SwiftUI
import SwiftTerm

struct TerminalViewRepresentable: UIViewControllerRepresentable {
    let manager: SSHSessionManager
    let sshSession: SSHSession
    @Binding var terminalTitle: String
    @ObservedObject var appearanceViewModel: AppearanceViewModel
    let dictation: DictationComposeModel
    let dictationPhase: DictationPhase
    var voiceInputEnabled: Bool = false
    var onReview: ((String?, TerminalView) -> Void)?
    var onTerminalReady: ((TerminalViewController) -> Void)?
    var onTerminalEvent: ((TerminalEvent) -> Void)?

    func makeUIViewController(context: Context) -> TerminalViewController {
        let dataSource = SSHTerminalDataSource(sshSession: sshSession, preparedOutput: manager.takeOutput(for: sshSession))
        let viewController = TerminalViewController(dataSource: dataSource, dictation: dictation)
        let appearanceViewModel = appearanceViewModel
        viewController.onTitleChange = { title in
            terminalTitle = title
        }
        viewController.onFontSizeCommit = { size in
            var updated = appearanceViewModel.appearance
            guard updated.fontSize != size else { return }
            updated.fontSize = size
            Task { await appearanceViewModel.update(updated) }
        }
        viewController.onReview = onReview
        viewController.onTerminalEvent = onTerminalEvent
        viewController.voiceInputEnabled = voiceInputEnabled
        context.coordinator.viewController = viewController
        return viewController
    }

    func updateUIViewController(_ uiViewController: TerminalViewController, context: Context) {
        uiViewController.applyAppearance(appearanceViewModel.appearance)
        uiViewController.voiceInputEnabled = voiceInputEnabled
        uiViewController.setDictationPhase(dictationPhase)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    @MainActor
    final class Coordinator {
        let parent: TerminalViewRepresentable
        weak var viewController: TerminalViewController? {
            didSet {
                if let viewController {
                    parent.onTerminalReady?(viewController)
                }
            }
        }

        init(_ parent: TerminalViewRepresentable) {
            self.parent = parent
        }
    }
}
