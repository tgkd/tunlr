import Testing
import Foundation
@testable import DivineMarssh

@Suite("Terminal output coalescer")
@MainActor
struct TerminalOutputCoalescerTests {
    private let window: Duration = .milliseconds(30)

    @Test
    func burstFeedsImmediatelyThenDrainsInOrder() async throws {
        var calls: [[UInt8]] = []
        let coalescer = TerminalOutputCoalescer(window: window) { calls.append($0) }

        coalescer.append([1])
        #expect(calls == [[1]])
        coalescer.append([2, 3])
        coalescer.append([4])
        #expect(calls == [[1]])

        try await Task.sleep(for: window * 2)
        #expect(calls == [[1], [2, 3, 4]])
        try await Task.sleep(for: window)
        coalescer.append([5])
        #expect(calls == [[1], [2, 3, 4], [5]])
    }

    @Test
    func finishFlushesAndDiscardDropsPendingBytes() async throws {
        var calls: [[UInt8]] = []
        let coalescer = TerminalOutputCoalescer(window: window) { calls.append($0) }

        coalescer.append([1])
        coalescer.append([2])
        coalescer.append([3])
        coalescer.finish()
        #expect(calls == [[1], [2, 3]])
        try await Task.sleep(for: window * 2)
        #expect(calls == [[1], [2, 3]])

        coalescer.append([4])
        coalescer.append([5])
        coalescer.discard()
        #expect(calls == [[1], [2, 3], [4]])
        try await Task.sleep(for: window * 2)
        #expect(calls == [[1], [2, 3], [4]])
    }
}
