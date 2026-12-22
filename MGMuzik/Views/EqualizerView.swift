import SwiftUI

/// Parametrik ekolayzer (Ayarlar içinde veya oynatıcıdan sayfa olarak açılır).
struct EqualizerContent: View {
    @EnvironmentObject private var player: AudioPlayerManager

    var body: some View { EqualizerForm(model: player.equalizer, isDolby: player.isDolby, song: player.currentTrack?.title) }
}

struct EqualizerSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            EqualizerContent()
                .navigationTitle("Ekolayzer")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Bitti") { dismiss() } } }
        }
    }
}

private struct EqualizerForm: View {
    @ObservedObject var appSettings = AppSettings.shared
    @ObservedObject var model: EqualizerModel
    let isDolby: Bool
    let song: String?

    var body: some View {
        Form {
            Section {
                Toggle("Ekolayzer", isOn: $model.isEnabled)
                EQCurve(bands: model.bands, isEnabled: model.isEnabled)
                    .frame(height: 150)
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } footer: {
                Text(isDolby ? "Çalan parça Dolby biçiminde; ekolayzer bu parçada uygulanmaz."
                     : "Yükseltilen bantlarda bozulma olmaması için genel seviye kendiliğinden dengelenir.")
            }

            if let song {
                Section {
                    Toggle("Yalnızca Bu Şarkıya Uygula", isOn: Binding(get: { model.isTrackSpecific }, set: { model.setTrackSpecific($0) }))
                } footer: {
                    Text(model.isTrackSpecific
                         ? "Bu ayar yalnızca “\(song)” çalarken kullanılır. Kapatırsan şarkının özel ayarı silinir ve genel ayara dönülür."
                         : "Açarsan “\(song)” için ayrı bir ekolayzer kaydedilir; diğer şarkılar genel ayarı kullanır.")
                }
            }

            Section("Hazır Ayarlar") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(EqualizerModel.presets) { preset in
                            let isOn = model.activePresetID == preset.id
                            Button {
                                Haptics.tap()
                                model.apply(preset)
                                model.isEnabled = true
                            } label: {
                                Text(preset.name)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(isOn ? Color.white : Theme.accent)
                                    .background(isOn ? Theme.accent : Theme.accent.opacity(0.15), in: Capsule())
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            ForEach($model.bands) { $band in
                Section { BandEditor(band: $band) { model.bands.removeAll { $0.id == band.id } } }
            }

            Section {
                Button { model.addBand() } label: { Label("Bant Ekle", systemImage: "plus.circle.fill") }
                    .disabled(model.bands.count >= EqualizerModel.maxBands)
            } footer: {
                Text("\(model.bands.count) / \(EqualizerModel.maxBands) bant")
            }
        }
    }
}

private struct BandEditor: View {
    @Binding var band: EQBand
    let onDelete: () -> Void

    var body: some View {
        HStack {
            Picker("Tür", selection: $band.kind) { ForEach(EQBand.Kind.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.menu)
                .labelsHidden()
            Spacer()
            Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Bandı sil")
        }
        row("Frekans", frequencyText) {
            // Kulak frekansı logaritmik algıladığı için kaydırıcı da öyledir.
            Slider(value: Binding(get: { log10(band.frequency) }, set: { band.frequency = (pow(10, $0)).rounded() }), in: log10(20)...log10(20000))
        }
        if band.kind.usesGain {
            row("Kazanç", String(format: "%+.1f dB", band.gain)) { Slider(value: $band.gain, in: -12...12, step: 0.5) }
        }
        if band.kind.usesQ {
            row("Genişlik (Q)", String(format: "%.2f", band.q)) {
                Slider(value: Binding(get: { log10(band.q) }, set: { band.q = (pow(10, $0) * 100).rounded() / 100 }), in: log10(0.3)...log10(10))
            }
        }
    }

    private var frequencyText: String {
        band.frequency >= 1000 ? String(format: "%.2f kHz", band.frequency / 1000) : "\(Int(band.frequency)) Hz"
    }

    private func row<S: View>(_ title: String, _ value: String, @ViewBuilder slider: () -> S) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.subheadline.weight(.medium))
                Spacer()
                Text(value).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
            slider().accessibilityLabel(title).accessibilityValue(value)
        }
    }
}

private struct EQCurve: View {
    @ObservedObject var appSettings = AppSettings.shared
    let bands: [EQBand]
    let isEnabled: Bool

    var body: some View {
        Canvas { context, size in
            func y(_ db: Double) -> CGFloat { size.height / 2 - CGFloat(max(-18, min(18, db)) / 18) * size.height / 2 }
            func x(_ f: Double) -> CGFloat { CGFloat(log10(f / 20) / 3) * size.width }
            for db in [-12.0, 0, 12] {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(db)))
                line.addLine(to: CGPoint(x: size.width, y: y(db)))
                context.stroke(line, with: .color(.secondary.opacity(db == 0 ? 0.5 : 0.2)), lineWidth: 1)
            }
            for (f, label) in [(100.0, "100"), (1000, "1k"), (10000, "10k")] {
                var line = Path()
                line.move(to: CGPoint(x: x(f), y: 0))
                line.addLine(to: CGPoint(x: x(f), y: size.height))
                context.stroke(line, with: .color(.secondary.opacity(0.2)), lineWidth: 1)
                context.draw(Text(label).font(.caption2).foregroundStyle(.secondary), at: CGPoint(x: x(f) + 4, y: size.height - 2), anchor: .bottomLeading)
            }
            var curve = Path()
            for i in 0...120 {
                let f = 20 * pow(1000, Double(i) / 120)
                let point = CGPoint(x: x(f), y: y(bands.reduce(0) { $0 + $1.response(at: f) }))
                if i == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
            }
            var area = curve
            area.addLine(to: CGPoint(x: size.width, y: y(0)))
            area.addLine(to: CGPoint(x: 0, y: y(0)))
            context.opacity = isEnabled ? 1 : 0.35
            context.fill(area, with: .color(Theme.accent.opacity(0.2)))
            context.stroke(curve, with: .color(Theme.accent), lineWidth: 2.5)
        }
        .accessibilityLabel("Ekolayzer eğrisi")
    }
}
