import Foundation
import Security
import UIKit

/// Ad Hoc sürümünü uygulama içinden günceller.
/// İmzalı dosya yalnızca repo sahibinin görebildiği GitHub taslağında durduğundan kullanıcının kendi erişim anahtarı gerekir;
/// anahtar bu cihazın Anahtar Zinciri'nde saklanır, yedeklere girmez.
@MainActor
final class UpdateService: ObservableObject {
    struct Release: Equatable {
        let id: Int
        let build: Int
        let version: String
        let notes: String
        let ipa: URL
        let upload: String
        let manifests: [URL]
    }

    enum Problem: LocalizedError {
        case token, access, notFound, network, server(Int)

        var errorDescription: String? {
            switch self {
            case .token: return "GitHub anahtarı geçersiz veya süresi dolmuş. Yenisini ekle."
            case .access: return "Anahtarın bu işe izni yok. Contents izni “Read and write” olmalı."
            case .notFound: return "Güncelleme bulunamadı. Anahtarda MG-Muzik reposu seçili olmalı."
            case .network: return "İnternete bağlanılamadı."
            case .server(let code): return "GitHub yanıt vermedi (\(code)). Biraz sonra yeniden dene."
            }
        }
    }

    /// Yalnızca Ad Hoc derlemesinde vardır; SideStore kendi güncellemesini yapar.
    static let isAvailable = Bundle.main.object(forInfoDictionaryKey: "MGAdHoc") as? String == "YES"
    static let tokenPage = URL(string: "https://github.com/settings/personal-access-tokens/new?name=MG%20Muzik%20guncelleme&contents=write")!
    private static let base = "https://api.github.com/repos/mglabs36/MG-Muzik/releases"

    @Published private(set) var available: Release?
    @Published private(set) var isBusy = false
    @Published private(set) var message: String?
    @Published private(set) var hasToken = TokenBox.read() != nil

    private let session = URLSession(configuration: .ephemeral)
    private let lastCheckKey = "mg.update.lastCheck"

    static var currentBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }

    func setToken(_ text: String) {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        TokenBox.write(token.isEmpty ? nil : token)
        hasToken = TokenBox.read() != nil
        available = nil
        message = nil
    }

    /// Açılışta en çok altı saatte bir sessizce bakar.
    func checkIfDue() async {
        guard Self.isAvailable, hasToken, Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: lastCheckKey) > 6 * 3600 else { return }
        await check(quiet: true)
    }

    func check(quiet: Bool = false) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        do {
            available = try await newest()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastCheckKey)
            if available == nil { message = "Uygulaman güncel." }
        } catch {
            if !quiet { message = error.localizedDescription }
        }
    }

    func install() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        do {
            guard let release = try await newest() else { available = nil; message = "Uygulaman güncel."; return }
            for old in release.manifests { _ = try await send(request(old, method: "DELETE")) }
            // Bağlantılar birkaç dakika geçerli olduğundan her kurulumda yeniden üretilir.
            let data = try Self.manifest(ipa: try await signedLink(release.ipa), version: release.version)
            guard let target = URL(string: release.upload.components(separatedBy: "{")[0] + "?name=manifest.plist") else { throw Problem.notFound }
            var upload = request(target, method: "POST")
            upload.setValue("text/xml", forHTTPHeaderField: "Content-Type")
            upload.httpBody = data
            let asset = try JSONDecoder().decode(Asset.self, from: try await send(upload))
            let link = Self.installLink(try await signedLink(asset.url))
            let opened = await UIApplication.shared.open(link)
            message = opened ? "Çıkan soruda Yükle'ye bas ve ana ekrana dön. Uygulama orada güncellenir." : "Kurulum penceresi açılamadı."
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: GitHub

    private struct Asset: Decodable { let url: URL; let name: String }
    private struct Entry: Decodable {
        let id: Int
        let tag_name: String
        let name: String?
        let body: String?
        let draft: Bool
        let upload_url: String
        let assets: [Asset]
    }

    private func newest() async throws -> Release? {
        let list = try JSONDecoder().decode([Entry].self, from: try await send(request(URL(string: Self.base + "?per_page=50")!)))
        guard list.contains(where: { $0.draft }) else { throw Problem.access }
        return Self.pick(list.compactMap(Self.release), above: Self.currentBuild)
    }

    private static func release(_ entry: Entry) -> Release? {
        guard entry.draft, entry.tag_name.hasPrefix("adhoc-"), let build = Int(entry.tag_name.dropFirst(6)),
              let ipa = entry.assets.first(where: { $0.name.hasSuffix(".ipa") }) else { return nil }
        return Release(id: entry.id, build: build, version: entry.name?.split(separator: " ").last.map(String.init) ?? "\(build)",
                       notes: entry.body ?? "", ipa: ipa.url, upload: entry.upload_url,
                       manifests: entry.assets.filter { $0.name.hasSuffix(".plist") }.map(\.url))
    }

    nonisolated static func pick(_ releases: [Release], above build: Int) -> Release? {
        releases.filter { $0.build > build }.max { $0.build < $1.build }
    }

    private func request(_ url: URL, method: String = "GET", accept: String = "application/vnd.github+json") -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        r.httpMethod = method
        r.setValue(accept, forHTTPHeaderField: "Accept")
        r.setValue("Bearer " + (TokenBox.read() ?? ""), forHTTPHeaderField: "Authorization")
        return r
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await perform(request)
        switch response.statusCode {
        case 200..<300: return data
        case 401: throw Problem.token
        case 403: throw Problem.access
        case 404: throw Problem.notFound
        default: throw Problem.server(response.statusCode)
        }
    }

    private func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            // Yönlendirme izlenmez: anahtar başka sunucuya gitmez ve geçici adres buradan okunur.
            let (data, response) = try await session.data(for: request, delegate: NoRedirect())
            guard let http = response as? HTTPURLResponse else { throw Problem.network }
            return (data, http)
        } catch let problem as Problem { throw problem } catch { throw Problem.network }
    }

    private func signedLink(_ asset: URL) async throws -> URL {
        let (_, response) = try await perform(request(asset, accept: "application/octet-stream"))
        if response.statusCode == 401 { throw Problem.token }
        guard let text = response.value(forHTTPHeaderField: "Location"), let url = URL(string: text) else { throw Problem.server(response.statusCode) }
        return url
    }

    nonisolated static func manifest(ipa: URL, version: String) throws -> Data {
        let item: [String: Any] = [
            "assets": [["kind": "software-package", "url": ipa.absoluteString]],
            "metadata": ["bundle-identifier": Bundle.main.bundleIdentifier ?? "com.mgmuzik.app", "bundle-version": version,
                         "kind": "software", "title": "MG Müzik"]
        ]
        return try PropertyListSerialization.data(fromPropertyList: ["items": [item]], format: .xml, options: 0)
    }

    nonisolated static func installLink(_ manifest: URL) -> URL {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = manifest.absoluteString.addingPercentEncoding(withAllowedCharacters: safe) ?? ""
        return URL(string: "itms-services://?action=download-manifest&url=" + encoded)!
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Anahtar Zinciri: yalnızca bu cihazda, kilit açıkken okunur.
private enum TokenBox {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.mgmuzik.update", kSecAttrAccount as String: "github"]
    }

    static func read() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ token: String?) {
        SecItemDelete(query as CFDictionary)
        guard let token else { return }
        var q = query
        q[kSecValueData as String] = Data(token.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
