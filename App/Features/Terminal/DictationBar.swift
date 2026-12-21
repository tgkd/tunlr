import SwiftUI

struct DictationBar: View {
    let model: DictationComposeModel

    private var rowHeight: CGFloat {
        ToolbarMetrics.metrics(isPad: UIDevice.current.userInterfaceIdiom == .pad).rowHeight
    }

    var body: some View {
        content
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: rowHeight)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .capture(.recording):
            pill {
                cancelButton("Cancel dictation")
                LevelMeter(level: model.level)
                RecordingTimer()
                Button(action: model.stopRecording) {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 30))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .red)
                        .dictationTarget()
                }
                .accessibilityLabel("Stop dictation")
            }
        case .capture(.transcribing):
            pill {
                cancelButton("Cancel dictation")
                progress("Transcribing…")
            }
        case .review:
            SpeechComposeBar(model: model)
        case .message(let message):
            pill {
                cancelButton("Dismiss")
                if message.showsProgress {
                    progress(message.text)
                } else {
                    Text(message.text)
                        .font(.subheadline)
                        .lineLimit(2)
                        .padding(.trailing, message.action == nil ? 16 : 0)
                }
                if let action = message.action {
                    Button(action: model.performMessageAction) {
                        Text(action == .retry ? "Try Again" : "Open Settings")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .dictationTarget()
                    }
                    .layoutPriority(1)
                }
            }
        }
    }

    private func pill(@ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 4, content: content)
            .dictationGlass(in: Capsule())
            .frame(maxWidth: 420)
    }

    private func progress(_ title: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                if model.isFirstTranscription {
                    Text("The first dictation can take some time")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .padding(.trailing, 18)
        .accessibilityElement(children: .combine)
    }

    private func cancelButton(_ label: LocalizedStringKey) -> some View {
        Button(action: model.cancel) {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .dictationTarget()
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

private struct RecordingTimer: View {
    @State private var started = Date()

    var body: some View {
        Text(started, style: .timer)
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
            .padding(.leading, 8)
    }
}

extension View {
    func dictationTarget() -> some View {
        frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    func dictationGlass(in shape: some Shape) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}
