import SwiftUI

struct SpeechComposeBar: View {
    let model: DictationComposeModel

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button(action: model.cancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .medium))
                    .dictationTarget()
            }
            .accessibilityLabel("Discard transcript")
            .dictationGlass(in: Circle())

            HStack(alignment: .bottom, spacing: 0) {
                TextField("Transcript", text: Binding(get: { model.draft }, set: model.updateDraft), axis: .vertical)
                    .font(.system(size: 15, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .lineLimit(1...6)
                    .padding(.leading, 16)
                    .padding(.vertical, 12)

                Button(action: model.insert) {
                    Text("Insert")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 10)
                        .dictationTarget()
                }
                .disabled(model.draft.isEmpty)

                Button(action: model.run) {
                    Text("Run")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Color.accentColor, in: Capsule())
                        .padding(.trailing, 6)
                        .dictationTarget()
                }
                .disabled(model.draft.isEmpty)
            }
            .dictationGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .frame(maxWidth: 560)
    }
}

struct LevelMeter: View {
    let level: Float

    @State private var history: [Float] = Array(repeating: 0, count: 22)

    private var scale: Float {
        max(history.max() ?? 0, 0.02)
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(history.enumerated()), id: \.offset) { _, value in
                Capsule()
                    .fill(Color.primary)
                    .frame(width: 3, height: 3 + CGFloat(min(1, value / scale)) * 17)
            }
        }
        .frame(height: 20)
        .accessibilityHidden(true)
        .onChange(of: level) { _, newValue in
            history.removeFirst()
            history.append(newValue)
        }
    }
}
