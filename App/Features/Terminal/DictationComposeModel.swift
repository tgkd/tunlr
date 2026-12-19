import Foundation
import Observation

enum DictationCapture: Equatable, Sendable {
    case recording
    case transcribing
}

struct DictationMessage: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case retry
        case openSettings
    }

    var text: String
    var showsProgress: Bool = false
    var action: Action?
}

enum DictationPhase: Equatable, Sendable {
    case idle
    case capture(DictationCapture)
    case review
    case message(DictationMessage)
}

@MainActor
@Observable
final class DictationComposeModel {
    private(set) var phase: DictationPhase = .idle
    private(set) var draft = ""
    private(set) var level: Float = 0

    @ObservationIgnored private let send: @MainActor (Data) async -> Void

    init(send: @escaping @MainActor (Data) async -> Void) {
        self.send = send
    }

    func prewarm() async {}

    func micTapped() {}

    func stopRecording() {}

    func cancel() {}

    func updateDraft(_ text: String) {
        draft = Self.sanitized(text)
    }

    func insert() {}

    func run() {}

    func performMessageAction() {}

    nonisolated static func sanitized(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        var needsSpace = false
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator:
                if scalar.properties.isWhitespace {
                    needsSpace = true
                }
            default:
                if needsSpace, let last = scalars.last, last != " ", scalar != " " {
                    scalars.append(" ")
                }
                needsSpace = false
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }
}
