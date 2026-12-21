import Foundation

enum ToolbarButtonKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case esc
    case ctrl
    case alt
    case tab
    case arrowUp
    case arrowDown
    case arrowLeft
    case arrowRight
    case enter
    case pipe
    case dash
    case tilde
    case slash
    case shiftTab

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .esc: return "Esc"
        case .ctrl: return "Ctrl"
        case .alt: return "Alt"
        case .tab: return "Tab"
        case .arrowUp: return "\u{2191}"
        case .arrowDown: return "\u{2193}"
        case .arrowLeft: return "\u{2190}"
        case .arrowRight: return "\u{2192}"
        case .enter: return "\u{23CE}"
        case .pipe: return "|"
        case .dash: return "-"
        case .tilde: return "~"
        case .slash: return "/"
        case .shiftTab: return "\u{21E7}Tab"
        }
    }

    var symbolName: String? {
        switch self {
        case .esc: return "escape"
        case .ctrl: return "control"
        case .alt: return "option"
        case .tab: return "arrow.right.to.line"
        case .shiftTab: return "arrow.left.to.line"
        case .enter: return "return"
        default: return nil
        }
    }

    var isRepeatable: Bool {
        switch self {
        case .arrowUp, .arrowDown, .arrowLeft, .arrowRight: return true
        default: return false
        }
    }

    var settingsLabel: String {
        switch self {
        case .esc: return "Esc"
        case .ctrl: return "Ctrl"
        case .alt: return "Alt (Meta)"
        case .tab: return "Tab"
        case .arrowUp: return "Arrow Up"
        case .arrowDown: return "Arrow Down"
        case .arrowLeft: return "Arrow Left"
        case .arrowRight: return "Arrow Right"
        case .enter: return "Enter"
        case .pipe: return "Pipe |"
        case .dash: return "Dash -"
        case .tilde: return "Tilde ~"
        case .slash: return "Slash /"
        case .shiftTab: return "Shift-Tab"
        }
    }

    var bytes: [UInt8]? {
        bytes(applicationCursor: false)
    }

    func bytes(applicationCursor: Bool) -> [UInt8]? {
        switch self {
        case .esc: return [0x1b]
        case .ctrl: return nil
        case .alt: return nil
        case .tab: return [0x09]
        case .arrowUp: return applicationCursor ? [0x1b, 0x4f, 0x41] : [0x1b, 0x5b, 0x41]
        case .arrowDown: return applicationCursor ? [0x1b, 0x4f, 0x42] : [0x1b, 0x5b, 0x42]
        case .arrowRight: return applicationCursor ? [0x1b, 0x4f, 0x43] : [0x1b, 0x5b, 0x43]
        case .arrowLeft: return applicationCursor ? [0x1b, 0x4f, 0x44] : [0x1b, 0x5b, 0x44]
        case .enter: return [0x0d]
        case .pipe: return [0x7c]
        case .dash: return [0x2d]
        case .tilde: return [0x7e]
        case .slash: return [0x2f]
        case .shiftTab: return [0x1b, 0x5b, 0x5a]
        }
    }

    var isModifier: Bool { self == .ctrl || self == .alt }
}
