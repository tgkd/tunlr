import Testing
import Foundation
@testable import DivineMarssh

@Suite("Terminal link validator")
struct TerminalLinkValidatorTests {
    @Test(
        "Web links are accepted",
        arguments: [
            "https://example.com",
            "http://example.com:8080/path?q=1#frag",
            "HTTPS://example.com/a%20b",
            "https://192.168.1.10/status",
        ]
    )
    func acceptsWebLink(link: String) {
        let destination = TerminalLinkValidator.destination(for: link)
        #expect(destination?.absoluteString.lowercased() == link.lowercased())
    }

    @Test(
        "Other targets are rejected",
        arguments: [
            "",
            "example.com",
            "www.example.com/path",
            "src/main.swift:12",
            "/etc/passwd",
            "file:///etc/passwd",
            "javascript:alert(1)",
            "tel:+123456789",
            "ssh://host",
            "tunlr://open",
            "https://",
            "https:///path",
            "https://user@example.com",
            "https://github.com:pass@evil.example",
            "https://example.com/a b",
            " https://example.com",
            "https://example.com\n",
            "https://exam\u{202E}ple.com",
            "https://example.com/\u{1B}[0m",
            "https://example.com/" + String(repeating: "a", count: 2048),
        ]
    )
    func rejectsOtherTarget(link: String) {
        #expect(TerminalLinkValidator.destination(for: link) == nil)
    }

    @Test("A host outside ASCII never reaches the confirmation as Unicode")
    func internationalHostIsEncodedOrRejected() {
        let spoofedHost = "\u{0430}pple.com"
        let destination = TerminalLinkValidator.destination(for: "https://\(spoofedHost)/login")
        #expect(destination?.absoluteString.unicodeScalars.allSatisfy(\.isASCII) ?? true)
        #expect(destination?.host() != spoofedHost)
    }
}
