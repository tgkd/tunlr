import Foundation

@MainActor
final class TerminalOutputCoalescer {
    nonisolated static let defaultWindow: Duration = .milliseconds(8)

    private let window: Duration
    private let sink: @MainActor ([UInt8]) -> Void

    init(
        window: Duration = TerminalOutputCoalescer.defaultWindow,
        sink: @escaping @MainActor ([UInt8]) -> Void
    ) {
        self.window = window
        self.sink = sink
    }

    func append(_ bytes: [UInt8]) {
        sink(bytes)
    }

    func finish() {}

    func discard() {}
}
