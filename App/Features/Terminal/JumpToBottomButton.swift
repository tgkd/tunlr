import UIKit

@MainActor
final class JumpToBottomButton: UIButton {
    var onTap: (() -> Void)?

    init() {
        super.init(frame: .zero)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func setShown(_ shown: Bool, animated: Bool) {
        isHidden = !shown
    }
}
