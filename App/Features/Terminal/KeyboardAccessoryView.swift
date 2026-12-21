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

private final class EdgeFadeView: UIView {
    override class var layerClass: AnyClass {
        CAGradientLayer.self
    }

    var gradientLayer: CAGradientLayer {
        layer as! CAGradientLayer
    }
}

@MainActor
private final class ArrowPadAccessibilityElement: UIAccessibilityElement {
    var direction: ToolbarButtonKind = .arrowUp
    weak var pad: ArrowPadView?

    override func accessibilityActivate() -> Bool {
        guard let pad else { return false }
        pad.activateAccessibility(direction)
        return true
    }
}

@MainActor
private final class ArrowPadView: UIView {
    var onDirectionChanged: ((ToolbarButtonKind) -> Void)?
    var onTrackingEnded: (() -> Void)?
    var onFeedback: (() -> Void)?

    var textColor: UIColor = .label {
        didSet {
            guard oldValue != textColor else { return }
            updateAppearance()
        }
    }

    var glyphPointSize: CGFloat = 11 {
        didSet {
            guard oldValue != glyphPointSize else { return }
            updateGlyphConfiguration()
        }
    }

    private let sector = CAShapeLayer()
    private let arrowOrder: [ToolbarButtonKind] = [.arrowUp, .arrowDown, .arrowLeft, .arrowRight]
    private var arrowViews: [ToolbarButtonKind: UIImageView] = [:]
    private var accessibilityArrowElements: [ArrowPadAccessibilityElement] = []
    private var trackingTouch: UITouch?
    private var activeDirection: ToolbarButtonKind? {
        didSet {
            guard oldValue != activeDirection else { return }
            updateAppearance()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .secondarySystemFill
        clipsToBounds = true
        isAccessibilityElement = false
        isMultipleTouchEnabled = false
        sector.fillColor = UIColor.systemBlue.withAlphaComponent(0.56).cgColor
        layer.addSublayer(sector)

        for kind in arrowOrder {
            let imageView = UIImageView()
            imageView.contentMode = .center
            imageView.isUserInteractionEnabled = false
            imageView.clipsToBounds = true
            addSubview(imageView)
            arrowViews[kind] = imageView
        }

        var elements: [ArrowPadAccessibilityElement] = []
        for kind in arrowOrder {
            let element = ArrowPadAccessibilityElement(accessibilityContainer: self)
            element.direction = kind
            element.pad = self
            element.accessibilityLabel = kind.settingsLabel
            element.accessibilityTraits = .button
            elements.append(element)
        }
        accessibilityArrowElements = elements
        accessibilityElements = elements

        updateGlyphConfiguration()
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        layer.cornerRadius = side / 2
        let arrowSize = side * 0.42
        let margin: CGFloat = 2
        let width = bounds.width
        let height = bounds.height
        let frames: [ToolbarButtonKind: CGRect] = [
            .arrowUp: CGRect(x: (width - arrowSize) / 2, y: margin, width: arrowSize, height: arrowSize),
            .arrowDown: CGRect(x: (width - arrowSize) / 2, y: height - margin - arrowSize, width: arrowSize, height: arrowSize),
            .arrowLeft: CGRect(x: margin, y: (height - arrowSize) / 2, width: arrowSize, height: arrowSize),
            .arrowRight: CGRect(x: width - margin - arrowSize, y: (height - arrowSize) / 2, width: arrowSize, height: arrowSize)
        ]
        for (kind, view) in arrowViews {
            view.transform = .identity
            view.frame = frames[kind] ?? .zero
            view.layer.cornerRadius = arrowSize / 2
        }
        for element in accessibilityArrowElements {
            guard let view = arrowViews[element.direction] else { continue }
            element.accessibilityFrameInContainerSpace = view.frame.insetBy(dx: -3, dy: -3)
        }
        updateAppearance()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard trackingTouch == nil, let touch = touches.first else { return }
        trackingTouch = touch
        setPressed(true)
        updateDirection(for: touch)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, touch === trackingTouch else { return }
        updateDirection(for: touch)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, touch === trackingTouch else { return }
        finishTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, touch === trackingTouch else { return }
        finishTracking()
    }

    func cancelInteraction() {
        guard trackingTouch != nil || activeDirection != nil || !transform.isIdentity else { return }
        trackingTouch = nil
        activeDirection = nil
        transform = .identity
        onTrackingEnded?()
    }

    func activateAccessibility(_ kind: ToolbarButtonKind) {
        if trackingTouch != nil || activeDirection != nil {
            cancelInteraction()
        }
        onFeedback?()
        onDirectionChanged?(kind)
        onTrackingEnded?()
    }

    private func symbolName(for kind: ToolbarButtonKind) -> String {
        switch kind {
        case .arrowUp: return "chevron.up"
        case .arrowDown: return "chevron.down"
        case .arrowLeft: return "chevron.left"
        case .arrowRight: return "chevron.right"
        default: return "chevron.up"
        }
    }

    private func updateGlyphConfiguration() {
        let configuration = UIImage.SymbolConfiguration(pointSize: glyphPointSize, weight: .bold)
        for (kind, view) in arrowViews {
            view.image = UIImage(systemName: symbolName(for: kind), withConfiguration: configuration)
        }
    }

    private func updateAppearance() {
        let angle: CGFloat? = switch activeDirection {
        case .arrowRight: 0
        case .arrowLeft: .pi
        case .arrowUp: -.pi / 2
        case .arrowDown: .pi / 2
        default: nil
        }
        let path = UIBezierPath()
        if let angle {
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let radius = bounds.width / 2
            path.addArc(withCenter: center, radius: radius, startAngle: angle - .pi / 4, endAngle: angle + .pi / 4, clockwise: true)
            path.addArc(withCenter: center, radius: radius * 0.28, startAngle: angle + .pi / 4, endAngle: angle - .pi / 4, clockwise: false)
            path.close()
        }
        sector.path = path.cgPath
        for kind in arrowOrder {
            guard let view = arrowViews[kind] else { continue }
            let active = kind == activeDirection
            view.tintColor = active ? textColor : textColor.withAlphaComponent(0.75)
            view.transform = active ? CGAffineTransform(scaleX: 1.12, y: 1.12) : .identity
        }
    }

    private func direction(for point: CGPoint) -> ToolbarButtonKind? {
        let width = bounds.width
        let height = bounds.height
        guard width > 0, height > 0 else { return nil }
        let dx = point.x - width / 2
        let dy = point.y - height / 2
        let distance = hypot(dx, dy)
        guard distance > min(width, height) * 0.14 else { return nil }
        if abs(dx) > abs(dy) {
            return dx > 0 ? .arrowRight : .arrowLeft
        }
        return dy > 0 ? .arrowDown : .arrowUp
    }

    private func updateDirection(for touch: UITouch) {
        let newDirection = direction(for: touch.location(in: self))
        guard newDirection != activeDirection else { return }
        activeDirection = newDirection
        if let newDirection {
            onFeedback?()
            onDirectionChanged?(newDirection)
        } else {
            onTrackingEnded?()
        }
    }

    private func finishTracking() {
        guard trackingTouch != nil || activeDirection != nil else { return }
        trackingTouch = nil
        activeDirection = nil
        onTrackingEnded?()
        setPressed(false)
    }

    private func setPressed(_ pressed: Bool) {
        UIView.animate(
            withDuration: 0.12,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.transform = pressed ? CGAffineTransform(scaleX: 1.28, y: 1.28) : .identity
        }
    }
}

@MainActor
final class SimpleTerminalAccessory: UIInputView, UIInputViewAudioFeedback {
    weak var terminalView: TerminalView?
    var onMicrophoneTapped: (() -> Void)?
    var onPasteReview: (() -> Void)?
    var onCompose: (() -> Void)?

    var showMicButton = false {
        didSet {
            guard oldValue != showMicButton else { return }
            let narrow = shouldPlaceMicInMenu(for: bounds.width)
            micInMenu = narrow
            micButton.isHidden = !showMicButton || micInMenu
            refreshMenu()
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
            if isCovered {
                cancelRepeat()
                arrowPad.cancelInteraction()
            }
        }
    }

    private let haptics = UIImpactFeedbackGenerator(style: .light)
    private let controls = UIView()
    private let scrollView = KeyScrollView()
    private let leftFade = EdgeFadeView(frame: .zero)
    private let rightFade = EdgeFadeView(frame: .zero)
    private let arrowPad = ArrowPadView(frame: .zero)
    private let menuButton = UIButton(type: .system)
    private let micButton = UIButton(type: .system)
    private let keyboardButton = UIButton(type: .system)
    private var pinnedButtons: [UIButton] = []
    private var actionButtons: [UIButton] = []
    private var ctrlButton: UIButton?
    private var altButton: UIButton?
    private var repeatTask: Task<Void, Never>?
    private var currentAppearance: TerminalAppearance?
    private var micInMenu = false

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
        ToolbarMetrics.metrics(isPad: traitCollection.userInterfaceIdiom == .pad && bounds.width >= 440)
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
        scrollView.delegate = self
        controls.addSubview(scrollView)

        leftFade.isUserInteractionEnabled = false
        rightFade.isUserInteractionEnabled = false
        leftFade.isHidden = true
        rightFade.isHidden = true
        leftFade.gradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        leftFade.gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        rightFade.gradientLayer.startPoint = CGPoint(x: 0, y: 0.5)
        rightFade.gradientLayer.endPoint = CGPoint(x: 1, y: 0.5)
        controls.addSubview(leftFade)
        controls.addSubview(rightFade)

        arrowPad.onDirectionChanged = { [weak self] kind in self?.beginArrow(kind) }
        arrowPad.onTrackingEnded = { [weak self] in self?.cancelRepeat() }
        arrowPad.onFeedback = { [weak self] in self?.playPressFeedback() }
        controls.addSubview(arrowPad)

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
        arrowPad.cancelInteraction()
        arrowPad.textColor = textColor
        arrowPad.glyphPointSize = metrics.arrowPadGlyphPointSize
        for button in pinnedButtons + actionButtons { button.removeFromSuperview() }
        pinnedButtons.removeAll()
        actionButtons.removeAll()
        ctrlButton = nil
        altButton = nil

        for kind in appearance.toolbarButtons {
            let button = makeKeyCap(title: kind.displayTitle, symbol: kind.symbolName)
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
        micButton.configuration = glyphConfiguration("mic")
        currentAppearance = appearance
        micInMenu = shouldPlaceMicInMenu(for: bounds.width)
        micButton.isHidden = !showMicButton || micInMenu
        refreshMenu()
        updateKeyboardButton()
        setNeedsLayout()
    }

    private func refreshMenu() {
        guard let appearance = currentAppearance else { return }
        menuButton.menu = makeMenu(from: appearance)
        menuButton.isHidden = menuButton.menu == nil
    }

    private func shortcutAction(_ shortcut: Shortcut) -> UIAction {
        let action = UIAction(title: shortcut.label, image: UIImage(systemName: shortcut.icon)) { [weak self] _ in
            self?.playPressFeedback()
            self?.terminalView?.send(shortcut.bytes)
        }
        action.subtitle = shortcut.shortcutDisplay
        return action
    }

    private func makeMenu(from appearance: TerminalAppearance) -> UIMenu {
        var children: [UIMenuElement] = []
        let paste = UIAction(title: "Paste", image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in
            self?.playPressFeedback()
            self?.onPasteReview?()
        }
        let compose = UIAction(title: "Compose", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
            self?.playPressFeedback()
            self?.onCompose?()
        }
        children.append(paste)
        children.append(compose)
        if showMicButton, micInMenu {
            let dictate = UIAction(title: "Dictate", image: UIImage(systemName: "mic")) { [weak self] _ in
                self?.playPressFeedback()
                self?.onMicrophoneTapped?()
            }
            children.append(dictate)
        }
        let packs = appearance.enabledShortcutPacks.filter {
            $0 != .favorites && !appearance.shortcuts(for: $0).isEmpty
        }
        if packs.count == 1, let pack = packs.first {
            children.append(contentsOf: appearance.shortcuts(for: pack).map { shortcutAction($0) })
        } else if !packs.isEmpty {
            for pack in packs {
                let actions = appearance.shortcuts(for: pack).map { shortcutAction($0) }
                children.append(UIMenu(title: pack.displayName, image: UIImage(systemName: pack.icon), children: actions))
            }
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

    private func makeKeyCap(title: String, symbol: String? = nil) -> UIButton {
        var cfg = UIButton.Configuration.gray()
        cfg.baseForegroundColor = textColor
        cfg.cornerStyle = .fixed
        cfg.background.cornerRadius = metrics.keyCornerRadius
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 9, bottom: 0, trailing: 9)
        if let symbol {
            cfg.image = UIImage(systemName: symbol)
            cfg.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                pointSize: metrics.keyFontSize,
                weight: .regular
            )
        } else {
            var attributes = AttributeContainer()
            attributes.font = .systemFont(ofSize: metrics.keyFontSize, weight: .regular)
            cfg.attributedTitle = AttributedString(title, attributes: attributes)
        }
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

    private func shouldPlaceMicInMenu(for width: CGFloat) -> Bool {
        guard showMicButton, width > 0 else { return false }
        let available = width - pinnedLeadingWidth() - trailingWidth(includeMic: true) - gap
        return available < metrics.minimumScrollWidth
    }

    private func pinnedLeadingWidth() -> CGFloat {
        var total = gap
        for button in pinnedButtons {
            total += max(button.intrinsicContentSize.width, metrics.glyphTarget) + gap
        }
        return total
    }

    private func trailingWidth(includeMic: Bool) -> CGFloat {
        var widths: [CGFloat] = [metrics.arrowPadSize, metrics.glyphTarget, metrics.glyphTarget]
        if includeMic { widths.append(metrics.glyphTarget) }
        return widths.reduce(0, +) + metrics.glyphGap * CGFloat(widths.count - 1)
    }

    private func layoutEdgeFades() {
        let fadeWidth = min(metrics.edgeFadeWidth, scrollView.bounds.width / 2)
        let frame = scrollView.frame
        leftFade.frame = CGRect(x: frame.minX, y: frame.minY, width: fadeWidth, height: frame.height)
        rightFade.frame = CGRect(x: frame.maxX - fadeWidth, y: frame.minY, width: fadeWidth, height: frame.height)
    }

    private func updateEdgeFades() {
        let background = backgroundColor ?? .systemBackground
        let transparent = background.withAlphaComponent(0)
        leftFade.gradientLayer.colors = [background.cgColor, transparent.cgColor]
        rightFade.gradientLayer.colors = [transparent.cgColor, background.cgColor]
        let visibleWidth = scrollView.bounds.width
        let contentWidth = scrollView.contentSize.width
        let offsetX = scrollView.contentOffset.x
        let canScroll = contentWidth > visibleWidth + 0.5
        leftFade.isHidden = !(canScroll && offsetX > 0.5)
        rightFade.isHidden = !(canScroll && offsetX + visibleWidth < contentWidth - 0.5)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        controls.frame = bounds
        let target = metrics.glyphTarget
        let padSize = metrics.arrowPadSize
        arrowPad.glyphPointSize = metrics.arrowPadGlyphPointSize
        let narrow = shouldPlaceMicInMenu(for: bounds.width)
        if narrow != micInMenu {
            micInMenu = narrow
            refreshMenu()
        }
        micButton.isHidden = !showMicButton || micInMenu

        let capY = (bounds.height - metrics.keyHeight) / 2
        var leading = gap
        for button in pinnedButtons {
            let width = max(button.intrinsicContentSize.width, target)
            button.frame = CGRect(x: leading, y: capY, width: width, height: metrics.keyHeight)
            leading += width + gap
        }

        var trailing = bounds.width
        let rightItems: [(UIView, CGFloat)] = [
            (keyboardButton, target),
            (arrowPad, padSize),
            (micButton, target),
            (menuButton, target)
        ]
        var placedRight = false
        for (view, width) in rightItems where !view.isHidden {
            if placedRight { trailing -= metrics.glyphGap }
            trailing -= width
            view.frame = CGRect(x: trailing, y: (bounds.height - width) / 2, width: width, height: width)
            placedRight = true
        }

        let scrollWidth = max(0, trailing - gap - leading)
        scrollView.frame = CGRect(x: leading, y: 0, width: scrollWidth, height: bounds.height)
        var x: CGFloat = 0
        for button in actionButtons {
            let width = max(button.intrinsicContentSize.width, target)
            button.frame = CGRect(x: x, y: capY, width: width, height: metrics.keyHeight)
            x += width + gap
        }
        scrollView.contentSize = CGSize(width: max(0, x - gap), height: bounds.height)
        layoutEdgeFades()
        updateEdgeFades()
        arrowPad.setNeedsLayout()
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

    private var applicationCursor: Bool {
        terminalView?.terminalInputStateSnapshot()?.applicationCursor ?? false
    }

    private func send(_ kind: ToolbarButtonKind) {
        guard let bytes = kind.bytes(applicationCursor: applicationCursor) else { return }
        terminalView?.send(bytes)
    }

    private func press(_ kind: ToolbarButtonKind) {
        playPressFeedback()
        if kind == .ctrl {
            controlLatch = controlLatch.next
        } else if kind == .alt {
            metaLatch = metaLatch.next
        } else {
            send(kind)
            if kind.isRepeatable { startRepeat(kind: kind) }
        }
    }

    private func beginArrow(_ kind: ToolbarButtonKind) {
        cancelRepeat()
        send(kind)
        startRepeat(kind: kind)
    }

    private func startRepeat(kind: ToolbarButtonKind) {
        cancelRepeat()
        repeatTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            while !Task.isCancelled {
                guard let self else { return }
                self.send(kind)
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

extension SimpleTerminalAccessory: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateEdgeFades()
    }
}
