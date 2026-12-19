import Testing
import Foundation
@testable import DivineMarssh

@Suite("Dictation compose model")
struct DictationComposeModelTests {
    @Test("Cancelled starts and transcripts cannot affect the next operation")
    @MainActor
    func cancelledOperationsStayCancelled() async throws {
        let recorder = SuspendedRecorder()
        let model = DictationComposeModel(recorder: recorder, send: { _ in })
        var steps = recorder.steps.stream.makeAsyncIterator()

        model.micTapped()
        let first = await steps.next()
        model.cancel()
        model.micTapped()
        try #require(first).resume()
        let second = await steps.next()
        #expect(model.phase == .message(.init(text: "Preparing…", showsProgress: true)))
        #expect(!recorder.recording)
        try #require(second).resume()
        await model.command?.value
        #expect(model.phase == .capture(.recording))
        #expect(recorder.recording)

        model.stopRecording()
        let transcript = await steps.next()
        #expect(model.phase == .capture(.transcribing))
        model.cancel()
        try #require(transcript).resume()
        await model.command?.value
        #expect(model.phase == .idle)
        #expect(model.draft.isEmpty)
        #expect(!recorder.recording)
    }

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

@MainActor
private final class SuspendedRecorder: DictationRecorder {
    let steps = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
    private(set) var recording = false

    nonisolated var currentLevel: Float { 0 }
    nonisolated func checkMicrophonePermission() -> WhisperService.MicPermission { .granted }
    nonisolated func isModelCached(for size: WhisperModelSize?) -> Bool { true }
    func requestMicrophonePermission() async -> Bool { true }
    func ensureModelReady() async throws {}

    private func suspend() async {
        await withCheckedContinuation { _ = steps.continuation.yield($0) }
    }

    func startRecording() async throws {
        await suspend()
        recording = true
    }

    func stopAndTranscribe() async -> WhisperTranscriptionResult {
        recording = false
        await suspend()
        return .transcription("late transcript")
    }

    func cancel() async {
        recording = false
    }
}
