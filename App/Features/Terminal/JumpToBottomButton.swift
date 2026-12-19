import UIKit

@MainActor
final class JumpToBottomButton: UIButton {
    var onTap: (() -> Void)?
    private var isShown = false

    override var intrinsicContentSize: CGSize {
        CGSize(width: 44, height: 44)
    }

    init() {
        super.init(frame: .zero)
        isHidden = true
        alpha = 0
        accessibilityLabel = "Jump to bottom"
        backgroundColor = .systemFill
        layer.cornerRadius = 22
        tintColor = .label
        setImage(UIImage(systemName: "chevron.down"), for: .normal)
        addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setShown(_ shown: Bool, animated: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        isUserInteractionEnabled = shown
        isHidden = false
        UIView.animate(
            withDuration: animated ? 0.2 : 0,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.alpha = shown ? 1 : 0
        } completion: { _ in
            self.isHidden = !self.isShown
        }
    }
}
