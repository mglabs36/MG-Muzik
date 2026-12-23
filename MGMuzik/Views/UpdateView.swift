import SwiftUI

struct UpdateView: View {
    @EnvironmentObject private var updater: UpdateService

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
                Text("Şarkıların, listelerin ve ayarların güncellemede korunur.\nSürüm \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
            }
            .disabled(updater.isBusy)
        }
        .navigationTitle("Güncelleme")
        .navigationBarTitleDisplayMode(.inline)
        .task { if updater.available == nil { await updater.check() } }
    }
}
