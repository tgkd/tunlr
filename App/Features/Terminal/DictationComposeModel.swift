import Foundation
import Observation
import UIKit

protocol DictationRecorder: Sendable {
    var currentLevel: Float { get }
    func checkMicrophonePermission() -> WhisperService.MicPermission
    func requestMicrophonePermission() async -> Bool
    func isModelCached(for size: WhisperModelSize?) -> Bool
    func ensureModelReady() async throws
    func startRecording() async throws
    func stopAndTranscribe() async -> WhisperTranscriptionResult
    func cancel() async
}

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
    private(set) var isFirstTranscription = true

    @ObservationIgnored private let send: @MainActor (Data) async -> Void

    private let recorder: any DictationRecorder
    @ObservationIgnored private var operation = 0
    @ObservationIgnored private(set) var command: Task<Void, Never>?
    @ObservationIgnored private var meter: Task<Void, Never>?

    init(recorder: any DictationRecorder = WhisperService(), send: @escaping @MainActor (Data) async -> Void) {
        self.recorder = recorder
        self.send = send
    }

    func prewarm() async {
        try? await recorder.ensureModelReady()
    }

    private func enqueue(_ work: @escaping @MainActor (Int) async -> Void) {
        operation += 1
        command = Task { [command, operation] in
            await command?.value
            await work(operation)
        }
    }

    func micTapped() {
        switch phase {
        case .idle: start()
        case .capture(.recording): stopRecording()
        default: break
        }
    }

    private func start() {
        let permission = recorder.checkMicrophonePermission()
        let denied = DictationPhase.message(.init(text: "Microphone access needed", action: .openSettings))
        switch permission {
        case .denied:
            operation += 1
            phase = denied
            return
        case .granted: showProgress()
        case .undetermined: break
        }
        enqueue { [self] id in
            guard operation == id else { return }
            if permission == .undetermined {
                let granted = await recorder.requestMicrophonePermission()
                guard operation == id else { return }
                guard granted else {
                    phase = denied
                    return
                }
                showProgress()
            }
            do {
                try await recorder.startRecording()
                guard operation == id else {
                    await recorder.cancel()
                    return
                }
                phase = .capture(.recording)
                meter = Task { [weak self] in
                    while let self, self.operation == id {
                        self.level = self.recorder.currentLevel
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                }
            } catch {
                guard operation == id else { return }
                phase = .message(.init(text: error.localizedDescription))
            }
        }
    }

    private func showProgress() {
        let text = recorder.isModelCached(for: nil) ? "Preparing…" : "Downloading model…"
        phase = .message(.init(text: text, showsProgress: true))
    }

    private func stopMeter() {
        meter?.cancel()
        meter = nil
        level = 0
    }

    func stopRecording() {
        guard phase == .capture(.recording) else { return }
        stopMeter()
        phase = .capture(.transcribing)
        enqueue { [self] id in
            guard operation == id else { return }
            let result = await recorder.stopAndTranscribe()
            isFirstTranscription = false
            guard operation == id else { return }
            switch result {
            case .transcription(let text):
                updateDraft(text)
                if !draft.isEmpty {
                    phase = .review
                    return
                }
            case .noSpeech: break
            case .error(let message):
                phase = .message(.init(text: message))
                return
            }
            phase = .message(.init(text: "No speech detected", action: .retry))
        }
    }

    func cancel() {
        guard phase != .idle else { return }
        if case .capture = phase {
            enqueue { [recorder] _ in await recorder.cancel() }
        } else {
            operation += 1
        }
        stopMeter()
        updateDraft("")
        phase = .idle
    }

    func updateDraft(_ text: String) {
        draft = Self.sanitized(text)
    }

    func insert() {
        submit(run: false)
    }

    func run() {
        submit(run: true)
    }

    private func submit(run: Bool) {
        guard phase == .review, !draft.isEmpty else { return }
        let text = draft
        operation += 1
        phase = .idle
        updateDraft("")
        Task { [send] in
            await send(Data(text.utf8))
            if run { await send(Data([0x0d])) }
        }
    }

    func performMessageAction() {
        guard case .message(let message) = phase else { return }
        switch message.action {
        case .retry: start()
        case .openSettings:
            cancel()
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        case nil: break
        }
    }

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
