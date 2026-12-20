import SwiftUI

/// Ekolayzer ayarları (Ayarlar içinde veya oynatıcıdan sayfa olarak açılır).
struct EqualizerContent: View {
    @EnvironmentObject private var player: AudioPlayerManager

    var body: some View {
        EqualizerForm(model: player.equalizer)
    }
}

private struct EqualizerForm: View {
    @ObservedObject var model: EqualizerModel

    var body: some View {
        Form {
            Section {
                Toggle("Ekolayzer", isOn: $model.isEnabled)
            } footer: {
                Text("Değişiklikler çalan şarkıya anında uygulanır. Yükseltilen bantlarda bozulmayı önlemek için ses seviyesi otomatik dengelenir.")
            }

            Section("Hazır Ayarlar") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(EQ.presets) { preset in
                            Button {
                                Haptics.tap()
                                model.apply(preset)
                                model.isEnabled = true
                            } label: {
                                Text(preset.name)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(model.activePresetID == preset.id ? Color.white : Theme.accent)
                                    .background(
                                        model.activePresetID == preset.id ? Theme.accent : Theme.accent.opacity(0.15),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Bantlar") {
                ForEach(0..<EQ.frequencies.count, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(EQ.labels[index])
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(gainText(model.gains[index]))
                                .font(.subheadline)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(model.gains[index]) },
                                set: { model.gains[index] = Float($0) }
                            ),
                            in: -12...12,
                            step: 0.5
                        )
                    }
                    .padding(.vertical, 2)
                    .disabled(!model.isEnabled)
                }

                Button("Sıfırla", role: .destructive) {
                    model.reset()
                }
            }
        }
    }

    private func gainText(_ gain: Float) -> String {
        let value = Double(gain)
        return String(format: "%+.1f dB", value)
    }
}

struct EqualizerSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            EqualizerContent()
                .navigationTitle("Ekolayzer")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Bitti") { dismiss() }
                    }
                }
        }
        .presentationDetents([.large])
    }
}
