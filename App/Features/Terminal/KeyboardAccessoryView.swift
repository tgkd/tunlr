import UIKit
import SwiftTerm

struct KeyMapping: Sendable {
    static func applyCtrl(to character: UInt8) -> UInt8 {
        switch character {
        case 0x61...0x7a: return character - 0x60
        case 0x41...0x5a: return character - 0x40
        case 0x40: return 0x00
        case 0x5b: return 0x1b
        case 0x5c: return 0x1c
        case 0x5d: return 0x1d
        case 0x5e: return 0x1e
        case 0x5f: return 0x1f
        default: return character
        }
    }

    static func hardwareKeyBytes(
        keyCode: UIKeyboardHIDUsage,
        modifierFlags: UIKeyModifierFlags,
        characters: String?
    ) -> [UInt8]? {
        if modifierFlags.contains(.command), let chars = characters, !chars.isEmpty {
            return [0x1b] + Array(chars.utf8)
        }
        return nil
    }
}

enum ModifierLatch: Sendable {
    case off
    case oneShot
    case locked

    var isActive: Bool { self != .off }

    var next: ModifierLatch {
        switch self {
        case .off: return .oneShot
        case .oneShot: return .locked
        case .locked: return .off
        }
    }
}

private final class KeyScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        true
    }
}

@MainActor
final class SimpleTerminalAccessory: UIInputView, UIInputViewAudioFeedback {
    weak var terminalView: TerminalView?
    var onMicrophoneTapped: (() -> Void)?

    var showMicButton = false {
        didSet {
            guard oldValue != showMicButton else { return }
            micButton.isHidden = !showMicButton
            setNeedsLayout()
        }
    }

    var isKeyboardDocked = false {
        didSet {
            if oldValue != isKeyboardDocked { updateKeyboardButton() }
        }
    }

    var isCovered = false {
        didSet {
            controls.isHidden = isCovered
            isUserInteractionEnabled = !isCovered
            if isCovered { cancelRepeat() }
        }
    }

    private let haptics = UIImpactFeedbackGenerator(style: .light)
    private let controls = UIView()
    private let scrollView = KeyScrollView()
    private let menuButton = UIButton(type: .system)
    private let micButton = UIButton(type: .system)
    private let keyboardButton = UIButton(type: .system)
    private var pinnedButtons: [UIButton] = []
    private var actionButtons: [UIButton] = []
    private var ctrlButton: UIButton?
    private var altButton: UIButton?
    private var repeatTask: Task<Void, Never>?

    var controlLatch: ModifierLatch = .off {
        didSet {
            applyLatchStyle(to: ctrlButton, latch: controlLatch)
            terminalView?.controlModifier = controlLatch.isActive
            if controlLatch.isActive, metaLatch.isActive { metaLatch = .off }
        }
    }

    var metaLatch: ModifierLatch = .off {
        didSet {
            applyLatchStyle(to: altButton, latch: metaLatch)
            terminalView?.metaModifier = metaLatch.isActive
            if metaLatch.isActive, controlLatch.isActive { controlLatch = .off }
        }
    }

    var enableInputClicksWhenVisible: Bool { true }

    private var textColor: UIColor = .label
    private let gap: CGFloat = 6
    private var metrics: ToolbarMetrics {
        ToolbarMetrics.metrics(isPad: traitCollection.userInterfaceIdiom == .pad)
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: metrics.rowHeight)
    }

    init(frame: CGRect, terminalView: TerminalView) {
        self.terminalView = terminalView
        super.init(frame: frame, inputViewStyle: .default)
        addSubview(controls)
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delaysContentTouches = false
        controls.addSubview(scrollView)

        menuButton.showsMenuAsPrimaryAction = true
        menuButton.accessibilityLabel = "Shortcuts"
        menuButton.isHidden = true
        menuButton.addAction(UIAction { [weak self] _ in self?.playPressFeedback() }, for: .menuActionTriggered)
        controls.addSubview(menuButton)
        micButton.accessibilityLabel = "Dictate"
        micButton.isHidden = true
        micButton.addTarget(self, action: #selector(micTapped), for: .touchUpInside)
        controls.addSubview(micButton)
        keyboardButton.addTarget(self, action: #selector(toggleKeyboard), for: .touchUpInside)
        controls.addSubview(keyboardButton)
        updateKeyboardButton()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(controlModifierWasReset(_:)),
            name: .terminalViewControlModifierReset,
            object: terminalView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(metaModifierWasReset(_:)),
            name: .terminalViewMetaModifierReset,
            object: terminalView
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(from appearance: TerminalAppearance, textColor: UIColor) {
        self.textColor = textColor
        cancelRepeat()
        for button in pinnedButtons + actionButtons { button.removeFromSuperview() }
        pinnedButtons.removeAll()
        actionButtons.removeAll()
        ctrlButton = nil
        altButton = nil

        for kind in appearance.toolbarButtons {
            let button = makeKeyCap(title: kind.displayTitle)
            button.accessibilityLabel = kind.settingsLabel
            button.addAction(UIAction { [weak self] _ in
                self?.press(kind)
            }, for: kind.isRepeatable ? .touchDown : .touchUpInside)
            if kind.isRepeatable {
                button.addTarget(
                    self,
                    action: #selector(cancelRepeat),
                    for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit]
                )
            }
            if kind.isModifier {
                if kind == .ctrl { ctrlButton = button } else { altButton = button }
                pinnedButtons.append(button)
                controls.addSubview(button)
            } else {
                actionButtons.append(button)
                scrollView.addSubview(button)
            }
        }
        for shortcut in appearance.favoriteShortcuts {
            let title = shortcut.shortcutDisplay.isEmpty ? shortcut.label : shortcut.shortcutDisplay
            let button = makeKeyCap(title: title)
            button.accessibilityLabel = shortcut.label
            button.addAction(shortcutAction(shortcut), for: .touchUpInside)
            actionButtons.append(button)
            scrollView.addSubview(button)
        }

        if ctrlButton == nil { controlLatch = .off }
        if altButton == nil { metaLatch = .off }
        applyLatchStyle(to: ctrlButton, latch: controlLatch)
        applyLatchStyle(to: altButton, latch: metaLatch)
        menuButton.configuration = glyphConfiguration("square.grid.2x2")
        menuButton.menu = makeMenu(from: appearance)
        menuButton.isHidden = menuButton.menu == nil
        micButton.configuration = glyphConfiguration("mic")
        updateKeyboardButton()
        setNeedsLayout()
    }

    private func shortcutAction(_ shortcut: Shortcut) -> UIAction {
        let action = UIAction(title: shortcut.label, image: UIImage(systemName: shortcut.icon)) { [weak self] _ in
            self?.playPressFeedback()
            self?.terminalView?.send(shortcut.bytes)
        }
        action.subtitle = shortcut.shortcutDisplay
        return action
    }

    private func makeMenu(from appearance: TerminalAppearance) -> UIMenu? {
        let packs = appearance.enabledShortcutPacks.filter {
            $0 != .favorites && !appearance.shortcuts(for: $0).isEmpty
        }
        guard !packs.isEmpty else { return nil }
        var children: [UIMenuElement] = []
        for pack in packs {
            let actions = appearance.shortcuts(for: pack).map { shortcutAction($0) }
            if packs.count == 1 { return UIMenu(children: actions) }
            children.append(UIMenu(title: pack.displayName, image: UIImage(systemName: pack.icon), children: actions))
        }
        return UIMenu(children: children)
    }

    private func glyphConfiguration(_ symbol: String) -> UIButton.Configuration {
        var cfg = UIButton.Configuration.plain()
        cfg.image = UIImage(systemName: symbol)
        cfg.baseForegroundColor = textColor
        cfg.contentInsets = .zero
        cfg.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
            pointSize: metrics.glyphPointSize,
            weight: .regular
        )
        return cfg
    }

    private func updateKeyboardButton() {
        keyboardButton.configuration = glyphConfiguration(isKeyboardDocked ? "keyboard.chevron.compact.down" : "keyboard")
        keyboardButton.accessibilityLabel = isKeyboardDocked ? "Hide keyboard" : "Show keyboard"
    }

    private func makeKeyCap(title: String) -> UIButton {
        var cfg = UIButton.Configuration.gray()
        cfg.baseForegroundColor = textColor
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = metrics.keyCornerRadius
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 9, bottom: 0, trailing: 9)
        var attributes = AttributeContainer()
        attributes.font = .systemFont(ofSize: metrics.keyFontSize, weight: .regular)
        cfg.attributedTitle = AttributedString(title, attributes: attributes)
        let button = UIButton(type: .system)
        button.configuration = cfg
        return button
    }

    private func applyLatchStyle(to button: UIButton?, latch: ModifierLatch) {
        button?.isSelected = latch.isActive
        let background: UIColor? = switch latch {
        case .off: nil
        case .oneShot: UIColor.tintColor.withAlphaComponent(0.45)
        case .locked: UIColor.tintColor
        }
        button?.configuration?.baseBackgroundColor = background
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        controls.frame = bounds
        let target = metrics.glyphTarget
        let glyphY = (bounds.height - target) / 2
        let capY = (bounds.height - metrics.keyHeight) / 2
        var trailing = bounds.width
        for button in [keyboardButton, micButton, menuButton] where !button.isHidden {
            trailing -= target
            button.frame = CGRect(x: trailing, y: glyphY, width: target, height: target)
        }

        var leading = gap
        for button in pinnedButtons {
            let width = max(button.intrinsicContentSize.width, target)
            button.frame = CGRect(x: leading, y: capY, width: width, height: metrics.keyHeight)
            leading += width + gap
        }
        scrollView.frame = CGRect(x: leading, y: 0, width: max(0, trailing - leading), height: bounds.height)
        var x: CGFloat = 0
        for button in actionButtons {
            let width = max(button.intrinsicContentSize.width, target)
            button.frame = CGRect(x: x, y: capY, width: width, height: metrics.keyHeight)
            x += width + gap
        }
        scrollView.contentSize = CGSize(width: max(0, x - gap), height: bounds.height)
    }

    @objc private func controlModifierWasReset(_ notification: Notification) {
        switch controlLatch {
        case .locked: terminalView?.controlModifier = true
        case .oneShot: controlLatch = .off
        case .off: break
        }
    }

    @objc private func metaModifierWasReset(_ notification: Notification) {
        switch metaLatch {
        case .locked: terminalView?.metaModifier = true
        case .oneShot: metaLatch = .off
        case .off: break
        }
    }

    private func playPressFeedback() {
        UIDevice.current.playInputClick()
        haptics.impactOccurred()
        haptics.prepare()
    }

    private func press(_ kind: ToolbarButtonKind) {
        playPressFeedback()
        if kind == .ctrl {
            controlLatch = controlLatch.next
        } else if kind == .alt {
            metaLatch = metaLatch.next
        } else if let bytes = kind.bytes {
            terminalView?.send(bytes)
            if kind.isRepeatable { startRepeat(bytes: bytes) }
        }
    }

    private func startRepeat(bytes: [UInt8]) {
        cancelRepeat()
        repeatTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            while !Task.isCancelled {
                guard let self else { return }
                self.terminalView?.send(bytes)
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
    }

    @objc private func cancelRepeat() {
        repeatTask?.cancel()
        repeatTask = nil
    }

    @objc private func micTapped() {
        playPressFeedback()
        onMicrophoneTapped?()
    }

    @objc private func toggleKeyboard() {
        playPressFeedback()
        if isKeyboardDocked {
            _ = terminalView?.resignFirstResponder()
        } else {
            if terminalView?.isFirstResponder == true {
                _ = terminalView?.resignFirstResponder()
            }
            _ = terminalView?.becomeFirstResponder()
        }
    }
}
