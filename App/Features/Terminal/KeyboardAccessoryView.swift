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

private final class EdgeFadeViewport: UIView {
    private let fadeMask = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        layer.mask = fadeMask
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func updateFade(width: CGFloat, leading: Bool, trailing: Bool) {
        let clear = UIColor.clear.cgColor
        let opaque = UIColor.black.cgColor
        let fraction = bounds.width > 0 ? min(width / bounds.width, 0.5) : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMask.frame = bounds
        fadeMask.colors = [leading ? clear : opaque, opaque, opaque, trailing ? clear : opaque]
        fadeMask.locations = [0, fraction, 1 - fraction, 1].map { NSNumber(value: Double($0)) }
        CATransaction.commit()
    }
}

@MainActor
private final class CapsuleView: UIView {
    private let effectView: UIVisualEffectView
    private let strokeView = UIView()

    override init(frame: CGRect) {
        if #available(iOS 26.0, *) {
            effectView = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            effectView.cornerConfiguration = .capsule()
        } else {
            effectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
            effectView.clipsToBounds = true
        }
        super.init(frame: frame)
        strokeView.layer.borderWidth = 0.5
        addSubview(effectView)
        addSubview(strokeView)
        updateStrokeColor()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: CapsuleView, _) in
            view.updateStrokeColor()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        effectView.frame = bounds
        strokeView.frame = bounds
        strokeView.layer.cornerRadius = bounds.height / 2
        if #unavailable(iOS 26.0) {
            effectView.layer.cornerRadius = bounds.height / 2
        }
    }

    private func updateStrokeColor() {
        strokeView.layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
    }
}

@MainActor
private final class CapsuleBackdropView: UIView {
    private let capsules = [CapsuleView(), CapsuleView(), CapsuleView()]
    private var containerView: UIVisualEffectView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        var host: UIView = self
        if #available(iOS 26.0, *) {
            let effect = UIGlassContainerEffect()
            effect.spacing = 0
            let container = UIVisualEffectView(effect: effect)
            addSubview(container)
            containerView = container
            host = container.contentView
        }
        for capsule in capsules {
            capsule.isHidden = true
            host.addSubview(capsule)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        containerView?.frame = bounds
    }

    func place(_ frames: [CGRect]) {
        for (capsule, frame) in zip(capsules, frames) {
            capsule.isHidden = frame.isEmpty
            capsule.frame = frame
        }
    }
}

@MainActor
private final class KeyRowButton: UIButton {
    var symbolName: String? {
        didSet {
            if oldValue != symbolName { updateContent() }
        }
    }

    var latch: ModifierLatch = .off {
        didSet { updateLatch() }
    }

    override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted else { return }
            let alpha: CGFloat = isHighlighted ? 1 : 0
            UIView.animate(
                withDuration: isHighlighted ? 0 : 0.18,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.pressView.alpha = alpha
            }
        }
    }

    private let title: String?
    private var metrics: ToolbarMetrics = .phone
    private var textColor: UIColor = .label
    private let latchView = UIView()
    private let pressView = UIView()
    private let lockMark = UIImageView()

    init(title: String? = nil, symbolName: String? = nil) {
        self.title = title
        self.symbolName = symbolName
        super.init(frame: .zero)
        pressView.backgroundColor = .label.withAlphaComponent(0.16)
        pressView.alpha = 0
        latchView.isHidden = true
        lockMark.isHidden = true
        lockMark.backgroundColor = .white
        lockMark.contentMode = .center
        lockMark.image = UIImage(
            systemName: "lock.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .bold)
        )
        for view in [latchView, pressView, lockMark] {
            view.isUserInteractionEnabled = false
            addSubview(view)
        }
        updateContent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    var slotWidth: CGFloat {
        max(ceil(intrinsicContentSize.width), metrics.slotSize)
    }

    func apply(metrics: ToolbarMetrics, textColor: UIColor) {
        self.metrics = metrics
        self.textColor = textColor
        updateContent()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        restoreSubviewOrder()
        let naturalWidth = min(bounds.width, slotWidth)
        let inset = bounds.insetBy(dx: (bounds.width - naturalWidth) / 2 + 4, dy: 4)
        pressView.frame = inset
        pressView.layer.cornerRadius = inset.height / 2
        let side = min(inset.width, inset.height)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        latchView.frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        latchView.layer.cornerRadius = side / 2
        let markSize: CGFloat = 14
        let markOffset = side * 0.3
        lockMark.frame = CGRect(
            x: center.x + markOffset - markSize / 2,
            y: center.y - markOffset - markSize / 2,
            width: markSize,
            height: markSize
        )
        lockMark.layer.cornerRadius = markSize / 2
    }

    private func restoreSubviewOrder() {
        let current = subviews
        if current.first !== latchView || current[1] !== pressView {
            sendSubviewToBack(pressView)
            sendSubviewToBack(latchView)
        }
        if current.last !== lockMark { bringSubviewToFront(lockMark) }
    }

    private func updateContent() {
        var content = UIButton.Configuration.plain()
        content.baseForegroundColor = latch == .locked ? .white : textColor
        content.background.backgroundColor = .clear
        if let symbolName {
            content.image = UIImage(systemName: symbolName)
            content.contentInsets = .zero
            content.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
                pointSize: metrics.glyphPointSize,
                weight: .regular
            )
        } else if let title {
            var attributes = AttributeContainer()
            attributes.font = .systemFont(ofSize: metrics.keyFontSize, weight: .regular)
            content.attributedTitle = AttributedString(title, attributes: attributes)
            content.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 9, bottom: 0, trailing: 9)
        }
        configuration = content
    }

    private func updateLatch() {
        latchView.isHidden = !latch.isActive
        latchView.backgroundColor = latch == .locked ? .tintColor : .tintColor.withAlphaComponent(0.45)
        lockMark.isHidden = latch != .locked
        accessibilityTraits = latch.isActive ? [.button, .selected] : .button
        accessibilityValue = switch latch {
        case .off: "Off"
        case .oneShot: "One-shot"
        case .locked: "Locked"
        }
        updateContent()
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

    private let disc = UIView()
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
        disc.backgroundColor = .systemGray4
        disc.clipsToBounds = true
        disc.isUserInteractionEnabled = false
        addSubview(disc)
        isAccessibilityElement = false
        isMultipleTouchEnabled = false
        disc.layer.addSublayer(sector)

        for kind in arrowOrder {
            let imageView = UIImageView()
            imageView.contentMode = .center
            imageView.isUserInteractionEnabled = false
            imageView.clipsToBounds = true
            disc.addSubview(imageView)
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
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: ArrowPadView, _) in
            view.updateAppearance()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        disc.bounds = CGRect(origin: .zero, size: bounds.size)
        disc.center = CGPoint(x: bounds.midX, y: bounds.midY)
        disc.layer.cornerRadius = side / 2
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
        guard trackingTouch != nil || activeDirection != nil || !disc.transform.isIdentity else { return }
        trackingTouch = nil
        activeDirection = nil
        disc.layer.removeAllAnimations()
        disc.transform = .identity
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sector.fillColor = UIColor.systemBlue.resolvedColor(with: traitCollection).withAlphaComponent(0.7).cgColor
        sector.path = path.cgPath
        CATransaction.commit()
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

    private var pressedScale: CGFloat {
        let side = min(bounds.width, bounds.height)
        guard side > 0, let container = superview else { return 1 }
        return max(1, min(1.28, container.bounds.height / side))
    }

    private func setPressed(_ pressed: Bool) {
        let scale = pressed ? pressedScale : 1
        UIView.animate(
            withDuration: 0.12,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.disc.transform = CGAffineTransform(scaleX: scale, y: scale)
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
            updateMicPlacement(micInMenu: keyRowLayout().micInMenu)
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
    private let backdrop = CapsuleBackdropView()
    private let viewport = EdgeFadeViewport()
    private let scrollView = KeyScrollView()
    private let arrowPad = ArrowPadView(frame: .zero)
    private let menuButton = KeyRowButton(symbolName: "square.grid.2x2")
    private let micButton = KeyRowButton(symbolName: "mic")
    private let keyboardButton = KeyRowButton(symbolName: "keyboard")
    private var pinnedButtons: [KeyRowButton] = []
    private var actionButtons: [KeyRowButton] = []
    private var ctrlButton: KeyRowButton?
    private var altButton: KeyRowButton?
    private var repeatTask: Task<Void, Never>?
    private var currentAppearance: TerminalAppearance?
    private var micInMenu = false
    private var appliedMetrics: ToolbarMetrics?

    var controlLatch: ModifierLatch = .off {
        didSet {
            ctrlButton?.latch = controlLatch
            terminalView?.controlModifier = controlLatch.isActive
            if controlLatch.isActive, metaLatch.isActive { metaLatch = .off }
        }
    }

    var metaLatch: ModifierLatch = .off {
        didSet {
            altButton?.latch = metaLatch
            terminalView?.metaModifier = metaLatch.isActive
            if metaLatch.isActive, controlLatch.isActive { controlLatch = .off }
        }
    }

    var enableInputClicksWhenVisible: Bool { true }

    private var textColor: UIColor = .label
    private var isPadIdiom: Bool { traitCollection.userInterfaceIdiom == .pad }
    private var metrics: ToolbarMetrics {
        ToolbarMetrics.metrics(isPad: isPadIdiom && bounds.width >= 440)
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: ToolbarMetrics.metrics(isPad: isPadIdiom).rowHeight)
    }

    init(frame: CGRect, terminalView: TerminalView) {
        self.terminalView = terminalView
        super.init(frame: frame, inputViewStyle: .default)
        addSubview(controls)
        controls.addSubview(backdrop)
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delaysContentTouches = false
        scrollView.delegate = self
        viewport.addSubview(scrollView)
        controls.addSubview(viewport)

        arrowPad.onDirectionChanged = { [weak self] kind in self?.beginArrow(kind) }
        arrowPad.onTrackingEnded = { [weak self] in self?.cancelRepeat() }
        arrowPad.onFeedback = { [weak self] in self?.playPressFeedback() }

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
        controls.addSubview(arrowPad)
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
        for button in pinnedButtons + actionButtons { button.removeFromSuperview() }
        pinnedButtons.removeAll()
        actionButtons.removeAll()
        ctrlButton = nil
        altButton = nil

        for kind in appearance.toolbarButtons {
            let button = KeyRowButton(title: kind.displayTitle, symbolName: kind.symbolName)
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
                controls.insertSubview(button, aboveSubview: viewport)
            } else {
                actionButtons.append(button)
                scrollView.addSubview(button)
            }
        }
        for shortcut in appearance.favoriteShortcuts {
            let title = shortcut.shortcutDisplay.isEmpty ? shortcut.label : shortcut.shortcutDisplay
            let button = KeyRowButton(title: title)
            button.accessibilityLabel = shortcut.label
            button.addAction(shortcutAction(shortcut), for: .touchUpInside)
            actionButtons.append(button)
            scrollView.addSubview(button)
        }

        if ctrlButton == nil { controlLatch = .off }
        if altButton == nil { metaLatch = .off }
        ctrlButton?.latch = controlLatch
        altButton?.latch = metaLatch
        applyButtonStyle()
        currentAppearance = appearance
        updateMicPlacement(micInMenu: keyRowLayout().micInMenu)
        refreshMenu()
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

    private func applyButtonStyle() {
        let metrics = metrics
        appliedMetrics = metrics
        arrowPad.glyphPointSize = metrics.arrowPadGlyphPointSize
        for button in [menuButton, micButton, keyboardButton] + pinnedButtons + actionButtons {
            button.apply(metrics: metrics, textColor: textColor)
        }
    }

    private func updateKeyboardButton() {
        keyboardButton.symbolName = isKeyboardDocked ? "keyboard.chevron.compact.down" : "keyboard"
        keyboardButton.accessibilityLabel = isKeyboardDocked ? "Hide keyboard" : "Show keyboard"
    }

    private struct KeyRowLayout {
        let micInMenu: Bool
        let leading: CGRect
        let middle: CGRect
        let trailing: CGRect
        let viewport: CGRect
        let pinnedWidths: [CGFloat]
        let actionWidths: [CGFloat]
    }

    private func spreadWidths(_ natural: [CGFloat], over space: CGFloat) -> [CGFloat] {
        let cap = metrics.slotSize * 1.5
        var widths = natural
        var spare = space - natural.reduce(0, +)
        guard metrics == .phone, spare > 0 else { return natural }
        for (position, index) in natural.indices.sorted(by: { natural[$0] > natural[$1] }).enumerated() {
            let share = spare / CGFloat(natural.count - position)
            let growth = min(share, max(0, cap - natural[index]))
            widths[index] += growth
            spare -= growth
        }
        return widths
    }

    private func keyRowLayout() -> KeyRowLayout {
        let slot = metrics.slotSize
        let gap = ToolbarMetrics.capsuleGap
        let minX = safeAreaInsets.left + ToolbarMetrics.sideMargin
        let maxX = max(minX, bounds.width - safeAreaInsets.right - ToolbarMetrics.sideMargin)
        let y = (bounds.height - slot) / 2
        let naturalPinned = pinnedButtons.map(\.slotWidth)
        let naturalActions = actionButtons.map(\.slotWidth)

        let trailing = CGRect(x: maxX - slot * 2, y: y, width: slot * 2, height: slot)
        func middleSpace(leadingSlots: CGFloat) -> CGFloat {
            max(0, trailing.minX - gap - (minX + slot * leadingSlots + gap))
        }

        let scrollSpaceWithMic = middleSpace(leadingSlots: 2) - naturalPinned.reduce(0, +)
        let micInMenu = showMicButton && bounds.width > 0
            && scrollSpaceWithMic < min(naturalActions.reduce(0, +), metrics.minimumScrollWidth)
        let leadingSlots: CGFloat = showMicButton && !micInMenu ? 2 : 1

        let leading = CGRect(x: minX, y: y, width: slot * leadingSlots, height: slot)
        let space = middleSpace(leadingSlots: leadingSlots)
        let widths = spreadWidths(naturalPinned + naturalActions, over: space)
        let pinnedWidths = Array(widths.prefix(naturalPinned.count))
        let actionWidths = Array(widths.dropFirst(naturalPinned.count))
        let pinnedWidth = pinnedWidths.reduce(0, +)
        let middleWidth = min(widths.reduce(0, +), space)
        let middle = CGRect(
            x: leading.maxX + gap + (space - middleWidth) / 2,
            y: y,
            width: middleWidth,
            height: slot
        )
        let viewport = CGRect(
            x: middle.minX + pinnedWidth,
            y: y,
            width: max(0, middle.width - pinnedWidth),
            height: slot
        )
        return KeyRowLayout(
            micInMenu: micInMenu,
            leading: leading,
            middle: middle,
            trailing: trailing,
            viewport: viewport,
            pinnedWidths: pinnedWidths,
            actionWidths: actionWidths
        )
    }

    private func updateMicPlacement(micInMenu: Bool) {
        self.micInMenu = micInMenu
        micButton.isHidden = !showMicButton || micInMenu
    }

    @discardableResult
    private func placeInRow(_ views: [(view: UIView, width: CGFloat)], origin: CGPoint) -> CGFloat {
        var x = origin.x
        for item in views {
            item.view.frame = CGRect(x: x, y: origin.y, width: item.width, height: metrics.slotSize)
            x += item.width
        }
        return x
    }

    private func updateEdgeFades() {
        let visibleWidth = scrollView.bounds.width
        let contentWidth = scrollView.contentSize.width
        let offsetX = scrollView.contentOffset.x
        let canScroll = contentWidth > visibleWidth + 0.5
        viewport.updateFade(
            width: metrics.edgeFadeWidth,
            leading: canScroll && offsetX > 0.5,
            trailing: canScroll && offsetX + visibleWidth < contentWidth - 0.5
        )
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        controls.frame = bounds
        backdrop.frame = bounds
        if appliedMetrics != metrics {
            arrowPad.cancelInteraction()
            applyButtonStyle()
        }

        let layout = keyRowLayout()
        if layout.micInMenu != micInMenu {
            updateMicPlacement(micInMenu: layout.micInMenu)
            refreshMenu()
        }
        backdrop.place([menuButton.isHidden ? .zero : layout.leading, layout.middle, layout.trailing])

        let slot = metrics.slotSize
        placeInRow([(menuButton, slot), (micButton, slot)], origin: layout.leading.origin)
        placeInRow(Array(zip(pinnedButtons, layout.pinnedWidths)), origin: layout.middle.origin)
        placeInRow([(arrowPad, slot), (keyboardButton, slot)], origin: layout.trailing.origin)

        viewport.frame = layout.viewport
        scrollView.frame = viewport.bounds
        let contentWidth = placeInRow(Array(zip(actionButtons, layout.actionWidths)), origin: .zero)
        scrollView.contentSize = CGSize(width: contentWidth, height: slot)
        updateEdgeFades()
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
