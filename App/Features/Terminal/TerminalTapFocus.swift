import SwiftTerm
import UIKit

@MainActor
final class TerminalTapFocus: NSObject, UIGestureRecognizerDelegate {
    private weak var terminalView: TerminalView?

    init(terminalView: TerminalView) {
        self.terminalView = terminalView
        super.init()

        let tap = UITapGestureRecognizer(target: self, action: #selector(focusAfterTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        for case let multiTap as UITapGestureRecognizer in terminalView.gestureRecognizers ?? []
        where multiTap.numberOfTapsRequired == 2 {
            tap.require(toFail: multiTap)
        }
        terminalView.addGestureRecognizer(tap)
    }

    @objc private func focusAfterTap(_ gesture: UITapGestureRecognizer) {
        guard let terminalView, !terminalView.isFirstResponder,
              terminalView.linkRequest(at: gesture.location(in: terminalView)) == nil else { return }
        Task { @MainActor [weak terminalView] in
            guard let terminalView, !terminalView.isFirstResponder else { return }
            _ = terminalView.becomeFirstResponder()
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        true
    }
}
