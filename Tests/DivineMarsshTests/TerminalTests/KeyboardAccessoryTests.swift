import Testing
import Foundation
@testable import DivineMarssh

@Suite("Ctrl Modifier Tests")
struct CtrlModifierTests {

    @Test("Ctrl+a produces 0x01")
    func ctrlA() {
        #expect(KeyMapping.applyCtrl(to: 0x61) == 0x01)
    }

    @Test("Ctrl+z produces 0x1a")
    func ctrlZ() {
        #expect(KeyMapping.applyCtrl(to: 0x7a) == 0x1a)
    }

    @Test("Ctrl+c produces 0x03")
    func ctrlC() {
        #expect(KeyMapping.applyCtrl(to: 0x63) == 0x03)
    }

    @Test("Ctrl+uppercase C produces 0x03")
    func ctrlUpperC() {
        #expect(KeyMapping.applyCtrl(to: 0x43) == 0x03)
    }

    @Test("Ctrl+[ produces ESC (0x1b)")
    func ctrlBracket() {
        #expect(KeyMapping.applyCtrl(to: 0x5b) == 0x1b)
    }

    @Test("Ctrl+@ produces NUL (0x00)")
    func ctrlAt() {
        #expect(KeyMapping.applyCtrl(to: 0x40) == 0x00)
    }

    @Test("Ctrl+\\ produces 0x1c")
    func ctrlBackslash() {
        #expect(KeyMapping.applyCtrl(to: 0x5c) == 0x1c)
    }

    @Test("Ctrl+] produces 0x1d")
    func ctrlRightBracket() {
        #expect(KeyMapping.applyCtrl(to: 0x5d) == 0x1d)
    }

    @Test("Ctrl+^ produces 0x1e")
    func ctrlCaret() {
        #expect(KeyMapping.applyCtrl(to: 0x5e) == 0x1e)
    }

    @Test("Ctrl+_ produces 0x1f")
    func ctrlUnderscore() {
        #expect(KeyMapping.applyCtrl(to: 0x5f) == 0x1f)
    }

    @Test("Ctrl with non-mappable character returns unchanged")
    func ctrlNonMappable() {
        #expect(KeyMapping.applyCtrl(to: 0x31) == 0x31) // '1'
        #expect(KeyMapping.applyCtrl(to: 0x20) == 0x20) // space
    }

    @Test("All lowercase letters produce correct control codes")
    func allLowercaseLetters() {
        for i: UInt8 in 0x61...0x7a {
            let expected = i - 0x60
            #expect(KeyMapping.applyCtrl(to: i) == expected)
        }
    }
}

@Suite("Hardware Key Mapping Tests")
struct HardwareKeyMappingTests {

    @Test("Cmd+key sends Meta (ESC prefix)")
    func cmdAsMeta() {
        let result = KeyMapping.hardwareKeyBytes(
            keyCode: .keyboardA,
            modifierFlags: .command,
            characters: "a"
        )
        #expect(result == [0x1b] + Array("a".utf8))
    }

    @Test("Cmd+c sends ESC c")
    func cmdC() {
        let result = KeyMapping.hardwareKeyBytes(
            keyCode: .keyboardC,
            modifierFlags: .command,
            characters: "c"
        )
        #expect(result == [0x1b, 0x63])
    }

    @Test("No modifier returns nil (pass to SwiftTerm)")
    func noModifier() {
        let result = KeyMapping.hardwareKeyBytes(
            keyCode: .keyboardA,
            modifierFlags: [],
            characters: "a"
        )
        #expect(result == nil)
    }

    @Test("Alt-only returns nil (SwiftTerm handles Option)")
    func altOnly() {
        let result = KeyMapping.hardwareKeyBytes(
            keyCode: .keyboardA,
            modifierFlags: .alternate,
            characters: "a"
        )
        #expect(result == nil)
    }

    @Test("Ctrl-only returns nil (SwiftTerm handles Ctrl)")
    func ctrlOnly() {
        let result = KeyMapping.hardwareKeyBytes(
            keyCode: .keyboardA,
            modifierFlags: .control,
            characters: "a"
        )
        #expect(result == nil)
    }

    @Test("Cmd with nil characters returns nil")
    func cmdNilCharacters() {
        let result = KeyMapping.hardwareKeyBytes(
            keyCode: .keyboardA,
            modifierFlags: .command,
            characters: nil
        )
        #expect(result == nil)
    }

    @Test("Cmd with empty characters returns nil")
    func cmdEmptyCharacters() {
        let result = KeyMapping.hardwareKeyBytes(
            keyCode: .keyboardA,
            modifierFlags: .command,
            characters: ""
        )
        #expect(result == nil)
    }
}

@Suite("Toolbar Arrow Modes")
struct ToolbarArrowModeTests {

    @Test("Normal cursor arrows use CSI A-D")
    func normalCursorArrows() {
        #expect(ToolbarButtonKind.arrowUp.bytes(applicationCursor: false) == [0x1b, 0x5b, 0x41])
        #expect(ToolbarButtonKind.arrowDown.bytes(applicationCursor: false) == [0x1b, 0x5b, 0x42])
        #expect(ToolbarButtonKind.arrowRight.bytes(applicationCursor: false) == [0x1b, 0x5b, 0x43])
        #expect(ToolbarButtonKind.arrowLeft.bytes(applicationCursor: false) == [0x1b, 0x5b, 0x44])
        #expect(ToolbarButtonKind.arrowUp.bytes == [0x1b, 0x5b, 0x41])
    }

    @Test("Application cursor arrows use SS3 A-D")
    func applicationCursorArrows() {
        #expect(ToolbarButtonKind.arrowUp.bytes(applicationCursor: true) == [0x1b, 0x4f, 0x41])
        #expect(ToolbarButtonKind.arrowDown.bytes(applicationCursor: true) == [0x1b, 0x4f, 0x42])
        #expect(ToolbarButtonKind.arrowRight.bytes(applicationCursor: true) == [0x1b, 0x4f, 0x43])
        #expect(ToolbarButtonKind.arrowLeft.bytes(applicationCursor: true) == [0x1b, 0x4f, 0x44])
    }

    @Test("Shift-Tab sends CSI Z in both cursor modes")
    func shiftTab() {
        #expect(ToolbarButtonKind.shiftTab.bytes(applicationCursor: false) == [0x1b, 0x5b, 0x5a])
        #expect(ToolbarButtonKind.shiftTab.bytes(applicationCursor: true) == [0x1b, 0x5b, 0x5a])
    }

    @Test("Existing raw values and saved order are preserved")
    func rawValuesAndOrder() {
        let existing = ["esc", "ctrl", "alt", "tab", "arrowUp", "arrowDown", "arrowLeft", "arrowRight", "enter", "pipe", "dash", "tilde", "slash"]
        #expect(Array(ToolbarButtonKind.allCases.map(\.rawValue).prefix(existing.count)) == existing)
        #expect(ToolbarButtonKind.allCases.last == .shiftTab)
    }
}

@Suite("Modifier Latch Modes")
struct ModifierLatchModeTests {

    @Test("Latch cycles off, one-shot, locked, off")
    func cycles() {
        #expect(ModifierLatch.off.next == .oneShot)
        #expect(ModifierLatch.oneShot.next == .locked)
        #expect(ModifierLatch.locked.next == .off)
    }

    @Test("Only off is inactive")
    func activeStates() {
        #expect(!ModifierLatch.off.isActive)
        #expect(ModifierLatch.oneShot.isActive)
        #expect(ModifierLatch.locked.isActive)
    }
}
