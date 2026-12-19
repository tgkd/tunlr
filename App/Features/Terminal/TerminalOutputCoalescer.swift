import Foundation

@MainActor
final class TerminalOutputCoalescer {
    nonisolated static let defaultWindow: Duration = .milliseconds(8)

    private let clock = ContinuousClock()
    private var deadline = ContinuousClock.now
    private var pending: [UInt8] = []
    private var drainTask: Task<Void, Never>?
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
        guard !bytes.isEmpty else { return }
        let now = clock.now
        if drainTask == nil, pending.isEmpty, now >= deadline {
            deadline = now + window
            sink(bytes)
            return
        }

        pending.append(contentsOf: bytes)
        guard drainTask == nil else { return }
        drainTask = Task { [weak self, clock, deadline] in
            try? await clock.sleep(until: deadline)
            guard !Task.isCancelled else { return }
            self?.drain()
        }
    }

    func finish() {
        drainTask?.cancel()
        drain()
    }

    func discard() {
        drainTask?.cancel()
        drainTask = nil
        MemoryHygiene.zeroOut(&pending)
        deadline = clock.now
    }

    private func drain() {
        drainTask = nil
        guard !pending.isEmpty else { return }
        var bytes = pending
        pending = []
        deadline = clock.now + window
        sink(bytes)
        MemoryHygiene.zeroOut(&bytes)
    }

    deinit {
        drainTask?.cancel()
        MemoryHygiene.zeroOut(&pending)
    }
}
