import SwiftUI

struct SpeechComposeBar: View {
    let model: DictationComposeModel
    let metrics: ToolbarMetrics

    var body: some View {
        VStack(spacing: 10) {
            TextField("Transcript", text: Binding(get: { model.draft }, set: model.updateDraft), axis: .vertical)
                .font(.system(size: 15, design: .monospaced))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .lineLimit(1...4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.primary.opacity(0.25), lineWidth: 1)
                )

            HStack(spacing: 8) {
                Button(action: model.cancel) {
                    Image(systemName: "xmark")
                        .frame(width: metrics.glyphTarget, height: metrics.glyphTarget)
                }
                .accessibilityLabel("Discard transcript")
                .voiceBarButton()
                .buttonBorderShape(.circle)

                Spacer(minLength: 8)

                Button(action: model.insert) {
                    Text("Insert").frame(minWidth: metrics.glyphTarget)
                }
                .voiceBarButton()
                .disabled(model.draft.isEmpty)
                Button(action: model.run) {
                    Text("Run").frame(minWidth: metrics.glyphTarget)
                }
                .voiceBarProminentButton(tint: .green)
                .disabled(model.draft.isEmpty)
            }
            .lineLimit(1)
        }
        .padding(12)
        .frame(minHeight: metrics.rowHeight)
        .voiceBarGlass(in: RoundedRectangle(cornerRadius: 22))
    }
}

struct LevelMeter: View {
    let level: Float

    @State private var history: [Float] = Array(repeating: 0, count: 22)

    private var scale: Float {
        max(history.max() ?? 0, 0.02)
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(history.enumerated()), id: \.offset) { _, value in
                Capsule()
                    .fill(Color.primary)
                    .frame(width: 3, height: 3 + CGFloat(min(1, value / scale)) * 19)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
        .frame(height: 22)
        .clipped()
        .onChange(of: level) { _, newValue in
            history.removeFirst()
            history.append(newValue)
        }
    }
}

private extension View {
    @ViewBuilder
    func voiceBarGlass(in shape: some Shape) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }

    @ViewBuilder
    func voiceBarButton() -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    func voiceBarProminentButton(tint: Color) -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glassProminent).tint(tint)
        } else {
            buttonStyle(.borderedProminent).tint(tint)
        }
    }
}
