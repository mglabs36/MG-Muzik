import SwiftUI

struct UpdateView: View {
    @EnvironmentObject private var updater: UpdateService
    @State private var report = PressLog.report()
    @State private var events = PressLog.events(24)

    var body: some View {
        Form {
            Section {
                if let release = updater.available {
                    LabeledContent("Yeni sürüm", value: release.version)
                    if !release.notes.isEmpty { Text(release.notes).font(.footnote).foregroundStyle(.secondary) }
                    Button { Task { await updater.install() } } label: { Label("Güncelle", systemImage: "arrow.down.app.fill") }
                } else {
                    Button { Task { await updater.check() } } label: { Label("Güncellemeleri Denetle", systemImage: "arrow.triangle.2.circlepath") }
                }
                if updater.isBusy { ProgressView().frame(maxWidth: .infinity) }
                if let message = updater.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("Şarkıların, listelerin ve ayarların güncellemede korunur.")
            }
            .disabled(updater.isBusy)
            Section {
                if let report {
                    LabeledContent("Basıldı", value: report.date.formatted(date: .omitted, time: .standard) + " (\(report.route))")
                    ForEach(report.steps, id: \.step) { item in
                        LabeledContent(item.step.title, value: item.ms.map { "\($0) ms" } ?? "—")
                    }
                } else {
                    Text("Bu sürümden sonra widget'a henüz basılmadı.")
                }
                if !events.isEmpty {
                    DisclosureGroup("Son olaylar") {
                        ForEach(events, id: \.self) { Text($0).font(.caption2.monospaced()) }
                    }
                }
                Button("Yenile") { report = PressLog.report(); events = PressLog.events(24) }
            } header: {
                Text("Widget Süreleri")
            } footer: {
                Text("Müzik çalarken widget'tan sonraki şarkıya geç, sonra buraya bak. Süreler hiç değişmiyorsa widget eski uygulamaya aittir.\nSürüm \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
            }
        }
        .navigationTitle("Güncelleme")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { report = PressLog.report(); events = PressLog.events(24) }
        .task { if updater.available == nil { await updater.check() } }
    }
}
