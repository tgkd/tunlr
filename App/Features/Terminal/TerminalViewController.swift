import SwiftUI
import UIKit
import SwiftTerm

@MainActor
final class TerminalViewController: UIViewController {
    private(set) var terminalView: TerminalView!
    private(set) var dataSource: SSHTerminalDataSource

    var onTitleChange: ((String) -> Void)?
    var onSizeChange: ((Int, Int) -> Void)?
    var onTerminalEvent: ((TerminalEvent) -> Void)?
    var onFontSizeCommit: ((CGFloat) -> Void)?
    var voiceInputEnabled: Bool = false {
        didSet {
            toolbarAccessory?.showMicButton = voiceInputEnabled
        }
    }

    private let dictation: DictationComposeModel
    private var dictationPhase: DictationPhase = .idle
    private var dictationHost: UIHostingController<DictationBar>?
    private var currentAppearance: TerminalAppearance?
    private var toolbarAccessory: SimpleTerminalAccessory?
    private var pinchZoom: TerminalPinchZoom?
    private let jumpToBottomButton = JumpToBottomButton()
    private var toolbarMetrics: ToolbarMetrics {
        ToolbarMetrics.metrics(isPad: traitCollection.userInterfaceIdiom == .pad)
    }
    private var isKeyboardDocked: Bool {
        view.keyboardLayoutGuide.layoutFrame.height > view.safeAreaInsets.bottom + 1
    }

    init(dataSource: SSHTerminalDataSource, dictation: DictationComposeModel) {
        self.dataSource = dataSource
        self.dictation = dictation
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        terminalView = TerminalView(frame: .zero, font: nil)
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        terminalView.contentInsetAdjustmentBehavior = .never
        terminalView.inputAccessoryView = nil
        view.addSubview(terminalView)

        jumpToBottomButton.translatesAutoresizingMaskIntoConstraints = false
        jumpToBottomButton.onTap = { [weak self] in
            self?.terminalView.scroll(toPosition: 1)
        }
        view.addSubview(jumpToBottomButton)

        let rowHeight = toolbarMetrics.rowHeight
        let accessory = SimpleTerminalAccessory(
            frame: CGRect(x: 0, y: 0, width: view.frame.width, height: rowHeight),
            terminalView: terminalView
        )
        accessory.translatesAutoresizingMaskIntoConstraints = false
        accessory.onMicrophoneTapped = { [weak self] in
            self?.dictation.micTapped()
        }
        view.addSubview(accessory)
        toolbarAccessory = accessory

        let host = DictationBar.makeHostingController(model: dictation)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.isHidden = true
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        dictationHost = host

        let hPadding: CGFloat = 12
        NSLayoutConstraint.activate([
            terminalView.topAnchor.constraint(equalTo: view.topAnchor),
            terminalView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: hPadding),
            terminalView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -hPadding),
            terminalView.bottomAnchor.constraint(equalTo: accessory.topAnchor),

            accessory.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            accessory.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            accessory.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            accessory.heightAnchor.constraint(equalToConstant: rowHeight),

            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            host.view.topAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.topAnchor),

            jumpToBottomButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -hPadding),
            jumpToBottomButton.bottomAnchor.constraint(equalTo: accessory.topAnchor, constant: -8),
        ])

        pinchZoom = TerminalPinchZoom(terminalView: terminalView, previewContainer: view) { [weak self] size in
            self?.onFontSizeCommit?(size)
        }

        dataSource.attachTerminalView(terminalView)
        dataSource.delegate = self
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        notifyTerminalSize()
    }

    func setDictationPhase(_ phase: DictationPhase) {
        guard phase != dictationPhase else { return }
        let previous = dictationPhase
        dictationPhase = phase

        let isCovered = phase != .idle
        dictationHost?.view.isHidden = !isCovered
        toolbarAccessory?.isHidden = isCovered

        if previous == .review, phase != .review, isKeyboardDocked, !terminalView.isFirstResponder {
            _ = terminalView.becomeFirstResponder()
        }
    }

    func applyAppearance(_ appearance: TerminalAppearance) {
        dataSource.allowRemoteClipboardWrite = appearance.allowRemoteClipboardWrite
        guard appearance != currentAppearance else { return }
        currentAppearance = appearance

        let font = appearance.fontName.uiFont(size: appearance.fontSize)
        terminalView.font = font

        let theme = TerminalThemeCatalog.theme(for: appearance.themeName)
        terminalView.nativeBackgroundColor = theme.backgroundColor.uiColor
        terminalView.nativeForegroundColor = theme.foregroundColor.uiColor
        terminalView.caretColor = theme.cursorColor.uiColor
        terminalView.caretTextColor = theme.backgroundColor.uiColor
        view.backgroundColor = theme.backgroundColor.uiColor

        let ansiColors = theme.ansiColors.map { $0.swiftTermColor }
        terminalView.installColors(ansiColors)

        let swiftTermCursorStyle: SwiftTerm.CursorStyle = {
            switch (appearance.cursorStyle, appearance.cursorBlink) {
            case (.block, true): return .blinkBlock
            case (.block, false): return .steadyBlock
            case (.underline, true): return .blinkUnderline
            case (.underline, false): return .steadyUnderline
            case (.bar, true): return .blinkBar
            case (.bar, false): return .steadyBar
            }
        }()
        terminalView.setCursorStyle(swiftTermCursorStyle)
        terminalView.changeScrollback(appearance.scrollbackSize.rawValue)

        terminalView.selectedTextBackgroundColor = theme.isDark
            ? UIColor(white: 0.3, alpha: 0.6)
            : UIColor(white: 0.7, alpha: 0.6)

        // Metal renderer is opt-in (Beta). Known issue: at larger font sizes the
        // Metal path renders one extra partial row past the visible viewport so
        // the bottom row appears clipped under the keyboard accessory toolbar.
        // CoreGraphics path is unaffected. Source: SwiftTerm
        // MetalTerminalRenderer.swift `visibleRowRange` computes `lastRow` as
        // `Int(floor((offsetY + viewHeight - 1) / cellHeight))`
        // (any row touching the viewport) instead of `Int(viewHeight/cellHeight)`
        // (only fully-fitting rows). Still reproduces on 1.20.0 (5d14406);
        // revisit when SwiftTerm is bumped or file an upstream PR.
        let wantsMetal = appearance.useMetalRenderer
        let hadMetal = terminalView.isUsingMetalRenderer
        if wantsMetal != hadMetal {
            try? terminalView.setUseMetal(wantsMetal)
        }
        if wantsMetal {
            let mode: MetalBufferingMode = appearance.metalBufferingMode == .perFrame
                ? .perFrameAggregated : .perRowPersistent
            terminalView.metalBufferingMode = mode
        }

        if let accessory = toolbarAccessory {
            let txtColor: UIColor = theme.isDark ? .white : .black
            accessory.updateColors(textColor: txtColor)
            accessory.panels = Self.buildPanels(from: appearance)
        }
    }

    func feedData(_ data: ArraySlice<UInt8>) {
        terminalView?.feed(byteArray: data)
    }

    func terminalSize() -> (cols: Int, rows: Int)? {
        guard let terminalView, terminalView.bounds.width > 0 else { return nil }
        let dimensions = terminalView.terminalDimensions
        let cols = dimensions.cols
        let rows = dimensions.rows
        guard cols > 0, rows > 0 else { return nil }
        return (cols: cols, rows: rows)
    }

    private func notifyTerminalSize() {
        guard let size = terminalSize() else { return }
        onSizeChange?(size.cols, size.rows)
    }

    func sendText(_ text: String) {
        terminalView?.send(Array(text.utf8))
    }

    func setMicActive(_ active: Bool) {
        toolbarAccessory?.isMicActive = active
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for press in presses {
            guard let key = press.key else { continue }
            if let mapped = KeyMapping.hardwareKeyBytes(
                keyCode: key.keyCode,
                modifierFlags: key.modifierFlags,
                characters: key.charactersIgnoringModifiers
            ) {
                terminalView?.send(mapped)
                return
            }
        }
        super.pressesBegan(presses, with: event)
    }

    static func buildPanels(from appearance: TerminalAppearance) -> [ToolbarPanel] {
        var panels: [ToolbarPanel] = []

        let customItems = appearance.toolbarButtons.map { ToolbarPanel.ToolbarItem.toolbarButton($0) }
        panels.append(ToolbarPanel(id: "custom", title: "Keys", icon: "keyboard", items: customItems))

        if !appearance.favoriteShortcuts.isEmpty {
            let favItems = appearance.favoriteShortcuts.map { ToolbarPanel.ToolbarItem.shortcut($0) }
            panels.append(ToolbarPanel(id: "favorites", title: "Favs", icon: "star", items: favItems))
        }

        for packID in appearance.enabledShortcutPacks where packID != .favorites {
            let shortcuts = appearance.shortcuts(for: packID)
            let items = shortcuts.map { ToolbarPanel.ToolbarItem.shortcut($0) }
            panels.append(ToolbarPanel(id: packID.rawValue, title: packID.displayName, icon: packID.icon, items: items))
        }

        return panels
    }
}

extension TerminalViewController: SSHTerminalDataSourceDelegate {
    func dataSource(_ dataSource: SSHTerminalDataSource, didUpdateTitle title: String) {
        onTitleChange?(title)
    }

    func dataSource(_ dataSource: SSHTerminalDataSource, didUpdateScrollPosition position: Double) {
        jumpToBottomButton.setShown(terminalView.canScroll && position < 1, animated: true)
    }

    func dataSource(_ dataSource: SSHTerminalDataSource, didRequestOpenLink link: String) {
        TerminalLinkOpener.open(link, from: self)
    }

    func dataSource(_ dataSource: SSHTerminalDataSource, didEmitEvent event: TerminalEvent) {
        onTerminalEvent?(event)
    }
}
