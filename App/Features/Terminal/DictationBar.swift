import SwiftUI

struct DictationBar: View {
    let model: DictationComposeModel

    private var metrics: ToolbarMetrics {
        .metrics(isPad: UIDevice.current.userInterfaceIdiom == .pad)
    }

    var body: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .capture(let capture):
            row {
                CaptureStatus(capture: capture, level: model.level)
                cancelButton("Cancel dictation")
                if capture == .recording {
                    Button(action: model.stopRecording) {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: metrics.glyphPointSize * 1.8))
                            .foregroundStyle(.red)
                            .frame(width: metrics.glyphTarget, height: metrics.glyphTarget)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Stop dictation")
                }
            }
        case .review:
            SpeechComposeBar(model: model, metrics: metrics)
        case .message(let message):
            row {
                if message.showsProgress { ProgressView() }
                Text(message.text)
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let action = message.action {
                    Button(action: model.performMessageAction) {
                        Text(action == .retry ? "Try Again" : "Open Settings")
                            .font(.subheadline.bold())
                            .foregroundStyle(Color.accentColor)
                            .frame(minWidth: metrics.glyphTarget, minHeight: metrics.glyphTarget)
                            .contentShape(Rectangle())
                    }
                    .layoutPriority(1)
                }
                cancelButton("Dismiss")
            }
        }
    }

    private func row(@ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8, content: content)
            .lineLimit(1)
            .buttonStyle(.plain)
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(maxWidth: .infinity)
            .frame(height: metrics.rowHeight)
    }

    private func cancelButton(_ label: LocalizedStringKey) -> some View {
        Button(action: model.cancel) {
            Image(systemName: "xmark")
                .font(.system(size: metrics.glyphPointSize))
                .frame(width: metrics.glyphTarget, height: metrics.glyphTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(label))
    }

    @MainActor
    static func makeHostingController(model: DictationComposeModel) -> UIHostingController<DictationBar> {
        let controller = UIHostingController(rootView: DictationBar(model: model))
        controller.safeAreaRegions = []
        controller.sizingOptions = .intrinsicContentSize
        controller.view.backgroundColor = .clear
        return controller
    }
}

private struct CaptureStatus: View {
    let capture: DictationCapture
    let level: Float
    @State private var started = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(capture == .recording ? "Dictating…" : "Transcribing…")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(started, style: .timer)
                .font(.system(size: 17, design: .monospaced))
        }
        .fixedSize(horizontal: true, vertical: false)
        if capture == .recording {
            LevelMeter(level: level)
        } else {
            Spacer(minLength: 0)
            ProgressView()
        }
    }
}
