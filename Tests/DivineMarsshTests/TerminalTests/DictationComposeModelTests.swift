import Testing
import Foundation
@testable import DivineMarssh

@Suite("Dictation compose model")
struct DictationComposeModelTests {
    @Test(
        "Draft keeps no line break and no control character",
        arguments: [
            ("git status", "git status"),
            ("echo héllo 日本", "echo héllo 日本"),
            ("ls\nrm -rf x", "ls rm -rf x"),
            ("ls\r\n\r\npwd", "ls pwd"),
            ("a\u{2028}b\u{2029}c\u{0085}d", "a b c d"),
            ("a\tb", "a b"),
            ("a \n b", "a  b"),
            ("\nls\n", "ls"),
            ("dd\u{1B}:q!\u{03}\u{7F}\u{00}", "dd:q!"),
        ]
    )
    func draftIsSanitized(input: String, expected: String) {
        let sanitized = DictationComposeModel.sanitized(input)
        #expect(sanitized == expected)
        #expect(!sanitized.unicodeScalars.contains { $0.properties.generalCategory == .control })
    }
}
