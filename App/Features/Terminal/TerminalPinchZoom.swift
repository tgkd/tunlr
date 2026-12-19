import SwiftTerm
import UIKit

@MainActor
final class TerminalPinchZoom: NSObject {
    private weak var terminalView: TerminalView?
    private weak var previewContainer: UIView?
    private let onCommit: (CGFloat) -> Void

    init(terminalView: TerminalView, previewContainer: UIView, onCommit: @escaping (CGFloat) -> Void) {
        self.terminalView = terminalView
        self.previewContainer = previewContainer
        self.onCommit = onCommit
        super.init()
    }
}
