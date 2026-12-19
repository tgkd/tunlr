import Foundation

enum TerminalLinkValidator {
    static let maximumLength = 2048

    static func destination(for link: String) -> URL? {
        guard !link.isEmpty, link.utf8.count <= maximumLength else { return nil }
        guard !link.unicodeScalars.contains(where: isRejected) else { return nil }
        guard let components = URLComponents(string: link),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil,
              components.password == nil,
              let url = components.url,
              url.absoluteString.utf8.count <= maximumLength,
              url.absoluteString.unicodeScalars.allSatisfy(\.isASCII)
        else { return nil }
        return url
    }

    private static func isRejected(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isWhitespace { return true }
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned:
            return true
        default:
            return false
        }
    }
}
