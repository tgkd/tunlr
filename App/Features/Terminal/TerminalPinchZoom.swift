import SwiftTerm
import UIKit

@MainActor
final class TerminalPinchZoom: NSObject {
    private let preview = UILabel()
    private let onCommit: (CGFloat) -> Void
    private var baseSize: CGFloat = 0
    private var candidate: CGFloat?

    init(terminalView: TerminalView, previewContainer: UIView, onCommit: @escaping (CGFloat) -> Void) {
        self.onCommit = onCommit
        super.init()

        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.isHidden = true
        preview.isUserInteractionEnabled = false
        preview.textAlignment = .center
        preview.backgroundColor = .secondarySystemBackground
        preview.layer.cornerRadius = 12
        preview.clipsToBounds = true
        previewContainer.addSubview(preview)
        NSLayoutConstraint.activate([
            preview.centerXAnchor.constraint(equalTo: previewContainer.centerXAnchor),
            preview.centerYAnchor.constraint(equalTo: previewContainer.centerYAnchor),
            preview.widthAnchor.constraint(equalToConstant: 72),
            preview.heightAnchor.constraint(equalToConstant: 56),
        ])

        terminalView.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        guard let terminalView = gesture.view as? TerminalView else { return }
        switch gesture.state {
        case .began, .changed:
            if gesture.state == .began {
                baseSize = terminalView.font.pointSize
            }
            let range = TerminalAppearance.fontSizeRange
            let size = min(range.upperBound, max(range.lowerBound, (baseSize * gesture.scale).rounded()))
            guard size != candidate else { return }
            candidate = size
            preview.font = terminalView.font.withSize(size)
            preview.text = String(Int(size))
            preview.isHidden = false
        case .ended, .cancelled, .failed:
            preview.isHidden = true
            let size = candidate
            candidate = nil
            if gesture.state == .ended, let size, size != baseSize {
                onCommit(size)
            }
        default:
            break
        }
    }
}
