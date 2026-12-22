import SwiftUI

struct UpdateView: View {
    @EnvironmentObject private var updater: UpdateService
    @State private var token = ""

    var body: some View {
        Form {
            if updater.hasToken {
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
                    Button("GitHub Anahtarını Sil", role: .destructive) { updater.setToken("") }
                }
            } else {
                Section {
                    Text("İmzalı sürümü yalnızca sen görebildiğin için uygulamanın GitHub hesabından okuyabilmesi gerekiyor. Bunu bir kez yaparsın.")
                    Link(destination: UpdateService.tokenPage) { Label("GitHub'da Anahtar Oluştur", systemImage: "key.fill") }
                } footer: {
                    Text("""
                    1. Repository access: “Only select repositories” seç, yalnızca MG-Muzik'i işaretle.
                    2. Permissions: Contents → “Read and write”. Başka izin verme.
                    3. Generate token'a bas, çıkan anahtarı kopyala ve aşağıya yapıştır.
                    """)
                }
                Section {
                    SecureField("GitHub anahtarı", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Kaydet ve Denetle") {
                        updater.setToken(token)
                        token = ""
                        Task { await updater.check() }
                    }
                    .disabled(token.isBlank)
                } footer: {
                    Text("Anahtar yalnızca bu iPhone'un Anahtar Zinciri'nde saklanır. Kimseyle paylaşma.")
                }
            }
        }
        .navigationTitle("Güncelleme")
        .navigationBarTitleDisplayMode(.inline)
    }
}
