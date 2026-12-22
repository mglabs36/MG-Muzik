import Foundation
import Network

/// Aynı Wi-Fi'deki bilgisayarın tarayıcısından şarkı alan küçük sunucu.
/// Yalnızca aktarma ekranı açıkken çalışır; her dosya için telefonda görünen kod istenir.
@MainActor
final class WiFiServer: ObservableObject {
    enum State: Equatable { case stopped, starting, running(String), failed(String) }

    @Published private(set) var state: State = .stopped
    @Published private(set) var code = ""
    @Published private(set) var received: [String] = []
    @Published private(set) var current: String?

    /// Gelen dosyayı kitaplığa ekler; hata varsa metnini döndürür.
    var onFile: (URL) async -> String? = { _ in nil }

    private var listener: NWListener?
    private var wrongCodes = 0
    nonisolated static let queue = DispatchQueue(label: "mg.wifi")
    nonisolated static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("wifi", isDirectory: true) }

    func start(port: UInt16 = 8080) {
        guard listener == nil else { return }
        state = .starting
        wrongCodes = 0
        received = []
        code = String(format: "%06d", Int.random(in: 0...999_999))
        try? FileManager.default.removeItem(at: Self.folder)
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        open(NWEndpoint.Port(rawValue: port) ?? .any, retry: true)
    }

    private func open(_ port: NWEndpoint.Port, retry: Bool) {
        guard let made = try? NWListener(using: .tcp, on: port) else { state = .failed("Sunucu başlatılamadı."); return }
        listener = made
        made.stateUpdateHandler = { [weak self, weak made] new in
            DispatchQueue.main.async { if let self, let made, self.listener === made { self.changed(new, made, retry) } }
        }
        made.newConnectionHandler = { [weak self] connection in
            let session = WiFiSession(connection) { [weak self] request in await self?.answer(request) ?? .init(503, "") }
            session.start()
        }
        made.start(queue: Self.queue)
    }

    private func changed(_ new: NWListener.State, _ server: NWListener, _ retry: Bool) {
        switch new {
        case .ready:
            guard let address = Self.address() else {
                stop()
                state = .failed("Wi-Fi bağlantısı bulunamadı. Telefonu ve bilgisayarı aynı Wi-Fi ağına bağla.")
                return
            }
            state = .running("http://\(address):\(server.port?.rawValue ?? 0)")
        case .failed:
            server.cancel()
            listener = nil
            // 8080 doluysa boş bir kapı seçilir.
            if retry { open(.any, retry: false) } else { state = .failed("Sunucu başlatılamadı.") }
        default: break
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        current = nil
        state = .stopped
        try? FileManager.default.removeItem(at: Self.folder)
    }

    var port: UInt16? { listener?.port?.rawValue }

    private func answer(_ request: WiFiSession.Request) async -> WiFiSession.Reply {
        guard listener != nil else { return .init(503, "Aktarma kapandı.") }
        if request.method == "GET", request.path == "/" { return .init(200, WiFiPage.html, type: "text/html; charset=utf-8") }
        guard request.code == code else {
            if !request.code.isEmpty { wrongCodes += 1 }
            if wrongCodes >= 10 {
                stop()
                state = .failed("Çok fazla yanlış kod denendi, aktarma kapatıldı.")
            }
            return .init(403, "Kod yanlış.")
        }
        switch (request.method, request.path) {
        case ("GET", "/kod"): return .init(200, "ok")
        case ("PUT", "/dosya"):
            guard let name = Self.safeName(request.name) else { return .init(415, "Bu dosya türü desteklenmiyor.") }
            guard let file = request.body else {
                current = name
                return .init(100, "")
            }
            let target = file.deletingLastPathComponent().appendingPathComponent(name)
            defer { current = nil; try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            do { try FileManager.default.moveItem(at: file, to: target) } catch { return .init(500, "Dosya kaydedilemedi.") }
            if let problem = await onFile(target) { return .init(422, problem) }
            received.insert(name, at: 0)
            return .init(200, "Eklendi")
        default: return .init(404, "Bulunamadı.")
        }
    }

    /// Yol ayırıcıları atılır; yalnızca ses ve .lrc dosyaları kabul edilir.
    nonisolated static func safeName(_ raw: String) -> String? {
        let last = raw.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        let name = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).trimmingCharacters(in: .whitespaces)
        let ext = (name as NSString).pathExtension.lowercased()
        guard !name.hasPrefix("."), name.utf8.count <= 240, ext == "lrc" || Storage.audioExtensions.contains(ext) else { return nil }
        return name
    }

    /// Telefonun Wi-Fi (en0) IPv4 adresi.
    nonisolated static func address() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var found: [String: String] = [:]
        var item = list
        while let entry = item?.pointee {
            item = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                found[String(cString: entry.ifa_name)] = String(cString: host)
            }
        }
        // bridge100: telefon kişisel erişim noktasıyken
        return found["en0"] ?? found["en1"] ?? found["bridge100"]
    }
}

/// Tek bir HTTP bağlantısı. Dosya belleğe alınmadan doğrudan diske yazılır.
final class WiFiSession: @unchecked Sendable {
    struct Request: Sendable {
        var method = "", path = "", code = "", name = ""
        var body: URL?
    }

    struct Reply: Sendable {
        var status: Int, text: String, type: String
        init(_ status: Int, _ text: String, type: String = "text/plain; charset=utf-8") {
            self.status = status; self.text = text; self.type = type
        }
    }

    private let connection: NWConnection
    private let answer: @Sendable (Request) async -> Reply
    private var head = Data()
    private var request = Request()
    private var left = 0
    private var handle: FileHandle?
    private var file: URL?
    private var timer: DispatchWorkItem?

    init(_ connection: NWConnection, answer: @escaping @Sendable (Request) async -> Reply) {
        self.connection = connection
        self.answer = answer
    }

    func start() {
        connection.stateUpdateHandler = { state in
            if case .failed = state { self.close() }
        }
        connection.start(queue: WiFiServer.queue)
        readHead()
    }

    private func arm() {
        timer?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.close() }
        timer = item
        WiFiServer.queue.asyncAfter(deadline: .now() + 60, execute: item)
    }

    private func readHead() {
        arm()
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
            if let data { self.head.append(data) }
            if let end = self.head.range(of: Data("\r\n\r\n".utf8)) {
                let rest = self.head[end.upperBound...]
                self.parse(String(decoding: self.head[..<end.lowerBound], as: UTF8.self), rest: Data(rest))
            } else if done || error != nil || self.head.count > 32768 {
                self.close()
            } else {
                self.readHead()
            }
        }
    }

    private func parse(_ text: String, rest: Data) {
        let lines = text.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3 else { return close() }
        request.method = String(first[0])
        request.path = String(first[1].prefix { $0 != "?" })
        var length = 0
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch line[..<colon].lowercased() {
            case "content-length": length = Int(value) ?? -1
            case "x-kod": request.code = value
            case "x-ad": request.name = value.removingPercentEncoding ?? ""
            default: break
            }
        }
        let started = request
        Task {
            let reply = await self.answer(started)
            WiFiServer.queue.async {
                // 100: kod ve ad uygun, gövde okunabilir.
                guard reply.status == 100 else { return self.send(reply) }
                guard length > 0, length < 4 << 30 else { return self.send(Reply(400, "Dosya boş veya çok büyük.")) }
                let folder = WiFiServer.folder.appendingPathComponent(UUID().uuidString)
                let file = folder.appendingPathComponent("gelen.bin")
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                guard FileManager.default.createFile(atPath: file.path, contents: nil), let handle = try? FileHandle(forWritingTo: file) else {
                    return self.send(Reply(500, "Telefonda yer açılamadı."))
                }
                self.file = file
                self.handle = handle
                self.left = length
                self.take(rest)
            }
        }
    }

    private func take(_ data: Data) {
        let part = data.prefix(left)
        do { try handle?.write(contentsOf: part) } catch { return send(Reply(507, "Telefonda yeterli yer yok.")) }
        left -= part.count
        if left > 0 {
            arm()
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, done, error in
                if let data, !data.isEmpty { self.take(data) } else if done || error != nil { self.close() } else { self.take(Data()) }
            }
            return
        }
        try? handle?.close()
        handle = nil
        timer?.cancel()
        request.body = file
        let finished = request
        Task {
            let reply = await self.answer(finished)
            WiFiServer.queue.async { self.send(reply) }
        }
    }

    private func send(_ reply: Reply) {
        let body = Data(reply.text.utf8)
        var data = Data("HTTP/1.1 \(reply.status) \(reply.status == 200 ? "OK" : "Error")\r\nContent-Type: \(reply.type)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n".utf8)
        data.append(body)
        arm()
        connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            WiFiServer.queue.asyncAfter(deadline: .now() + 1) { self.close() }
        })
    }

    private func close() {
        timer?.cancel()
        timer = nil
        try? handle?.close()
        handle = nil
        if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        file = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
    }
}

enum WiFiPage {
    static let html = """
    <!DOCTYPE html><html lang="tr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>MG Müzik - Şarkı Aktar</title>
    <style>:root{color-scheme:light dark}body{font:16px/1.5 system-ui,sans-serif;max-width:620px;margin:0 auto;padding:32px 20px}h1{font-size:24px;margin:0 0 4px}p{margin:0 0 20px;opacity:.75}
    input[type=text]{font:600 22px ui-monospace,monospace;letter-spacing:.2em;width:9em;padding:10px 14px;border:1px solid #8886;border-radius:10px;background:transparent;color:inherit}
    #alan{margin:20px 0;padding:44px 20px;border:2px dashed #7d4dfa;border-radius:16px;text-align:center;cursor:pointer}#alan.on{background:#7d4dfa22}#alan[aria-disabled=true]{opacity:.4;pointer-events:none}
    li{display:flex;gap:12px;justify-content:space-between;padding:8px 0;border-bottom:1px solid #8883}ul{list-style:none;padding:0}li span:first-child{overflow-wrap:anywhere}li span:last-child{white-space:nowrap;font-variant-numeric:tabular-nums}.ok{color:#1a9c4b}.no{color:#d33}</style></head>
    <body><h1>MG Müzik'e şarkı aktar</h1><p>Telefondaki 6 haneli kodu yaz, sonra dosyaları bırak. Aktarma bitene kadar telefondaki ekranı kapatma.</p>
    <label>Kod<br><input id="kod" type="text" inputmode="numeric" maxlength="6" autocomplete="off" autofocus></label> <span id="durum" role="status"></span>
    <div id="alan" role="button" tabindex="0" aria-disabled="true">Şarkıları buraya bırak veya seçmek için tıkla<br><small>MP3, M4A, FLAC, WAV... ve .lrc söz dosyaları</small></div>
    <input id="sec" type="file" multiple hidden><ul id="liste"></ul>
    <script>
    const kod=document.getElementById('kod'),alan=document.getElementById('alan'),sec=document.getElementById('sec'),liste=document.getElementById('liste'),durum=document.getElementById('durum');
    let sira=[],calisiyor=false;
    kod.oninput=async()=>{alan.setAttribute('aria-disabled','true');durum.textContent='';if(!/^[0-9]{6}$/.test(kod.value))return;
      try{const r=await fetch('/kod',{headers:{'X-Kod':kod.value}});if(r.ok){alan.setAttribute('aria-disabled','false');durum.textContent='Hazır';durum.className='ok'}else{durum.textContent='Kod yanlış';durum.className='no'}}
      catch(e){durum.textContent='Telefona ulaşılamıyor';durum.className='no'}};
    alan.onclick=()=>sec.click();alan.onkeydown=e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();sec.click()}};
    sec.onchange=()=>{ekle(sec.files);sec.value=''};
    ['dragover','dragenter'].forEach(n=>alan.addEventListener(n,e=>{e.preventDefault();alan.classList.add('on')}));
    ['dragleave','drop'].forEach(n=>alan.addEventListener(n,e=>{e.preventDefault();alan.classList.remove('on')}));
    alan.addEventListener('drop',e=>ekle(e.dataTransfer.files));
    function ekle(files){for(const f of files){const li=document.createElement('li'),a=document.createElement('span'),b=document.createElement('span');a.textContent=f.name;b.textContent='Bekliyor';li.append(a,b);liste.append(li);sira.push([f,b])}basla()}
    async function basla(){if(calisiyor)return;calisiyor=true;while(sira.length){const [f,b]=sira.shift();await gonder(f,b)}calisiyor=false}
    function gonder(f,b){return new Promise(bitti=>{const x=new XMLHttpRequest();x.open('PUT','/dosya');x.setRequestHeader('X-Kod',kod.value);x.setRequestHeader('X-Ad',encodeURIComponent(f.name));
      x.upload.onprogress=e=>{if(e.lengthComputable)b.textContent='%'+Math.round(e.loaded/e.total*100)};
      x.onload=()=>{b.textContent=x.status===200?'Eklendi':(x.responseText||'Eklenemedi');b.className=x.status===200?'ok':'no';bitti()};
      x.onerror=()=>{b.textContent='Gönderilemedi';b.className='no';bitti()};x.send(f)})}
    </script></body></html>
    """
}
