import Foundation
import UIKit

/// Ad Hoc sürümünü uygulama içinden günceller. Dosyalar GitHub'daki "adhoc" sürümünde durur.
@MainActor
final class UpdateService: ObservableObject {
    struct Release: Codable, Equatable {
        let build: Int
        let version: String
        let notes: String
    }

    /// Yalnızca Ad Hoc derlemesinde vardır; SideStore kendi güncellemesini yapar.
    static let isAvailable = Bundle.main.object(forInfoDictionaryKey: "MGAdHoc") as? String == "YES"
    nonisolated private static let base = "https://github.com/mglabs36/MG-Muzik/releases/download/adhoc/"

    @Published private(set) var available: Release?
    @Published private(set) var isBusy = false
    @Published private(set) var message: String?

    private let lastCheckKey = "mg.update.lastCheck"

    static var currentBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }

    /// Açılışta en çok altı saatte bir sessizce bakar.
    func checkIfDue() async {
        guard Self.isAvailable, Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: lastCheckKey) > 6 * 3600 else { return }
        await check(quiet: true)
    }

    func check(quiet: Bool = false) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        do {
            let request = URLRequest(url: URL(string: Self.base + "surum.json")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            available = Self.newer(try JSONDecoder().decode(Release.self, from: data), than: Self.currentBuild)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
            if available == nil { message = "Uygulaman güncel." }
        } catch {
            if !quiet { message = "Güncelleme bilgisi alınamadı. İnternet bağlantını kontrol edip yeniden dene." }
        }
    }

    func install() async {
        let opened = await UIApplication.shared.open(Self.installLink)
        message = opened ? "Çıkan soruda Yükle'ye bas ve ana ekrana dön. Uygulama orada güncellenir." : "Kurulum penceresi açılamadı."
    }

    nonisolated static func newer(_ release: Release, than build: Int) -> Release? { release.build > build ? release : nil }

    nonisolated static var installLink: URL {
        URL(string: "itms-services://?action=download-manifest&url=" + base + "manifest.plist")!
    }
}
