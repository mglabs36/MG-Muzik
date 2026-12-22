import SwiftUI
import PhotosUI

// MARK: - Klasörler

struct FolderView: View {
    @EnvironmentObject private var library: LibraryStore
    var path = ""

    var body: some View {
        let content = library.folder(path)
        let all = library.tracks(inFolder: path)
        List {
            if !all.isEmpty {
                Section { PlayButtons(tracks: all).listRowSeparator(.hidden) }
            }
            if !content.folders.isEmpty {
                Section {
                    ForEach(content.folders, id: \.self) { name in
                        let full = path.isEmpty ? name : path + "/" + name
                        NavigationLink { FolderView(path: full) } label: {
                            HStack {
                                Label(name, systemImage: "folder.fill")
                                Spacer()
                                Text("\(library.tracks(inFolder: full).count)").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section {
                ForEach(content.tracks) { TrackCell(track: $0, context: content.tracks) }
            } footer: {
                if path.isEmpty {
                    Text("Klasör oluşturmak için Dosyalar uygulamasında “Bu iPhone'da > MG Müzik > Music” içine klasör ekle ve şarkıları oraya taşı. Taşıdığın şarkıların favori, liste ve dinleme bilgileri korunur.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.plain)
        .refreshable { await library.scanMusicFolder() }
        .navigationTitle(path.isEmpty ? "Klasörler" : (path as NSString).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PlayButtons: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var player: AudioPlayerManager
    let tracks: [Track]

    var body: some View {
        HStack(spacing: 12) {
            button("Çal", "play.fill", false)
            button("Karıştır", "shuffle", true)
        }
    }

    private func button(_ title: String, _ icon: String, _ shuffled: Bool) -> some View {
        Button {
            Haptics.tap()
            player.playAll(tracks, shuffled: shuffled)
        } label: {
            Label(title, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(shuffled ? Theme.accent : Color.white)
                .background(shuffled ? Theme.accent.opacity(0.15) : Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.borderless)
    }
}

// MARK: - Toplu etiket düzenleme

struct BatchEditSheet: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let ids: [UUID]
    var onDone: () -> Void = {}

    @State private var useArtist = false
    @State private var useAlbum = false
    @State private var useGenre = false
    @State private var useYear = false
    @State private var artist = ""
    @State private var album = ""
    @State private var genre = ""
    @State private var year = ""
    @State private var pick: PhotosPickerItem?
    @State private var cover: Data?
    @State private var done: Int?
    @State private var message: String?

    private var change: LibraryStore.BatchChange {
        func text(_ on: Bool, _ value: String) -> String? { on ? value.trimmingCharacters(in: .whitespacesAndNewlines) : nil }
        return .init(artist: text(useArtist, artist), album: text(useAlbum, album), genre: text(useGenre, genre), year: text(useYear, year), cover: cover)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Sanatçı", $useArtist, $artist)
                    field("Albüm", $useAlbum, $album)
                    field("Tür", $useGenre, $genre)
                    field("Yıl", $useYear, $year)
                } header: { Text("\(ids.count) şarkı") } footer: {
                    Text("Yalnızca açtığın alanlar değişir; diğer bilgiler olduğu gibi kalır. Açık bırakıp boş geçersen o bilgi silinir. Değişiklikler ses dosyalarının içine yazılır.")
                }
                Section("Kapak") {
                    HStack(spacing: 14) {
                        if let cover, let image = UIImage(data: cover) {
                            Image(uiImage: image).resizable().scaledToFill().frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        PhotosPicker(selection: $pick, matching: .images) { Label(cover == nil ? "Fotoğraf Seç" : "Değiştir", systemImage: "photo") }
                    }
                    if cover != nil { Button("Kapağı Değiştirme", role: .destructive) { cover = nil; pick = nil } }
                }
            }
            .disabled(done != nil)
            .overlay {
                if let done {
                    ProgressView("\(done) / \(ids.count) yazılıyor…", value: Double(done), total: Double(max(1, ids.count)))
                        .padding(24).frame(maxWidth: 280)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .navigationTitle("Toplu Düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() }.disabled(done != nil) }
                ToolbarItem(placement: .confirmationAction) { Button("Kaydet") { Task { await save() } }.disabled(change.isEmpty || done != nil) }
            }
            .interactiveDismissDisabled(done != nil)
            .onChange(of: pick) { _, item in
                Task {
                    if let data = try? await item?.loadTransferable(type: Data.self) { cover = LibraryStore.downsizedJPEG(from: data) }
                }
            }
            .alert("Bilgi", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil; onDone(); dismiss() } })) {
                Button("Tamam", role: .cancel) {}
            } message: { Text(message ?? "") }
        }
    }

    private func field(_ title: String, _ on: Binding<Bool>, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading) {
            Toggle(title, isOn: on)
            if on.wrappedValue { TextField(title, text: text).textFieldStyle(.roundedBorder) }
        }
    }

    private func save() async {
        done = 0
        let failed = await library.batchEdit(ids, change) { done = $0 }
        done = nil
        Haptics.success()
        if failed > 0 {
            message = "\(failed) şarkının dosyasına yazılamadı; bunlar yalnızca uygulamada değişti."
        } else {
            onDone()
            dismiss()
        }
    }
}

// MARK: - Akıllı listeler

struct SmartPlaylistDetailView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var smart: SmartPlaylistStore
    @EnvironmentObject private var analysis: AnalysisStore
    let id: UUID
    @State private var editing = false

    var body: some View {
        if let list = smart.lists.first(where: { $0.id == id }) {
            let tracks = list.tracks(from: library.tracks, analysis: analysis.results)
            List {
                Section {
                    CollectionHeader(title: list.name, subtitle: "Akıllı liste • \(tracks.count) şarkı",
                                     artworkTrack: tracks.first(where: \.hasArtwork) ?? tracks.first, tracks: tracks, systemImage: "gearshape.fill")
                        .listRowSeparator(.hidden)
                }
                Section {
                    ForEach(tracks) { TrackCell(track: $0, context: tracks) }
                } footer: {
                    if tracks.isEmpty { Text("Şu an kurallara uyan şarkı yok. Uyan şarkılar kendiliğinden eklenir.").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .listStyle(.plain)
            .navigationTitle(list.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Kurallar") { editing = true } } }
            .sheet(isPresented: $editing) { SmartPlaylistEditor(list: list) }
        } else {
            EmptyStateView(systemImage: "gearshape", title: "Liste bulunamadı", message: "Bu akıllı liste silinmiş olabilir.")
        }
    }
}

struct SmartPlaylistEditor: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var smart: SmartPlaylistStore
    @EnvironmentObject private var analysis: AnalysisStore
    @Environment(\.dismiss) private var dismiss
    @State var list: SmartPlaylist

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Liste adı", text: $list.name) }
                Section {
                    if list.rules.count > 1 {
                        Picker("Eşleşme", selection: $list.matchAll) {
                            Text("Tüm kurallar").tag(true)
                            Text("Herhangi biri").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                    ForEach($list.rules) { $rule in RuleRow(rule: $rule) }
                        .onDelete { list.rules.remove(atOffsets: $0) }
                    Button { list.rules.append(SmartRule()) } label: { Label("Kural Ekle", systemImage: "plus.circle.fill") }
                } header: { Text("Kurallar") } footer: { Text("Bir kuralı silmek için sola kaydır.") }
                Section {
                    Picker("Sıralama", selection: $list.order) { ForEach(SmartPlaylist.Order.allCases) { Text($0.title).tag($0) } }
                    Picker("En fazla", selection: $list.limit) {
                        Text("Sınırsız").tag(0)
                        ForEach([10, 25, 50, 100], id: \.self) { Text("\($0) şarkı").tag($0) }
                    }
                } footer: {
                    Text("Şu an \(list.tracks(from: library.tracks, analysis: analysis.results).count) şarkı uyuyor.")
                }
            }
            .navigationTitle("Akıllı Liste")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        list.name = list.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        smart.save(list)
                        dismiss()
                    }
                    .disabled(list.name.isBlank || list.rules.isEmpty)
                }
            }
        }
    }
}

private struct RuleRow: View {
    @Binding var rule: SmartRule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Kural", selection: Binding(get: { rule.field }, set: { rule.field = $0; rule.number = $0.defaultNumber })) {
                ForEach(SmartRule.Field.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            switch rule.field.kind {
            case .flag: EmptyView()
            case .text: TextField("Metin", text: $rule.text).textFieldStyle(.roundedBorder)
            case .mood: Picker("Ruh hali", selection: $rule.mood) { ForEach(Mood.allCases) { Text($0.title).tag($0) } }
            case .number:
                HStack {
                    TextField("Sayı", value: $rule.number, format: .number.grouping(.never)).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    Stepper("Sayı", value: $rule.number, in: 0...9999).labelsHidden()
                }
            }
        }
    }
}

// MARK: - Bölümler

/// Oynatıcıda başlığın altındaki "geçerli bölüm" düğmesi.
struct ChapterButton: View {
    @ObservedObject var progress: PlaybackProgress
    let chapters: [Chapter]
    let action: () -> Void

    var body: some View {
        if let current = chapters.last(where: { $0.start <= progress.time + 0.5 }) ?? chapters.first {
            Button(action: action) {
                Label("\(current.title)  (\(current.id + 1)/\(chapters.count))", systemImage: "list.bullet.indent")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.16), in: Capsule())
            }
            .foregroundStyle(Color.primary)
            .accessibilityLabel("Bölümler, şu an \(current.title)")
        }
    }
}

struct ChaptersView: View {
    @ObservedObject var appSettings = AppSettings.shared
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let current = player.chapters.last { $0.start <= player.progress.time + 0.5 }?.id
        NavigationStack {
            ScrollViewReader { proxy in
                List(player.chapters) { chapter in
                    Button {
                        player.seek(to: chapter.start)
                        if !player.isPlaying { player.play() }
                        dismiss()
                    } label: {
                        HStack {
                            Text(chapter.title)
                                .fontWeight(chapter.id == current ? .semibold : .regular)
                                .foregroundStyle(chapter.id == current ? Theme.accent : Color.primary)
                            Spacer()
                            Text(chapter.start.clockString).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .id(chapter.id)
                }
                .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
            }
            .navigationTitle("Bölümler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Bitti") { dismiss() } } }
        }
    }
}

// MARK: - Wi-Fi aktarma

struct WiFiTransferView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var server = WiFiServer()

    var body: some View {
        List {
            switch server.state {
            case .running(let address):
                Section {
                    LabeledContent("Adres") { Text(address).font(.body.monospaced()).textSelection(.enabled) }
                    LabeledContent("Kod") { Text(server.code).font(.title2.monospaced().bold()) }
                } header: { Text("Bilgisayarında") } footer: {
                    Text("1. Bilgisayarın telefonla aynı Wi-Fi'ye bağlı olsun.\n2. Tarayıcıya yukarıdaki adresi yaz.\n3. Açılan sayfaya kodu gir ve şarkıları sürükleyip bırak.\n\nAktarma yalnızca bu ekran açıkken çalışır.")
                }
            case .failed(let text):
                Section {
                    Label(text, systemImage: "wifi.exclamationmark")
                    Button("Yeniden Dene") { server.stop(); begin() }
                }
            default:
                Section { ProgressView("Hazırlanıyor…") }
            }
            if let current = server.current { Section { HStack { ProgressView(); Text(current).lineLimit(1) } } }
            if !server.received.isEmpty {
                Section("Eklenenler (\(server.received.count))") { ForEach(Array(server.received.enumerated()), id: \.offset) { Text($1).lineLimit(1) } }
            }
        }
        .navigationTitle("Wi-Fi ile Aktar")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { begin() }
        .onDisappear { end() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { end() } else if phase == .active { begin() }
        }
    }

    private func begin() {
        UIApplication.shared.isIdleTimerDisabled = true
        server.onFile = { url in
            await library.importFiles([url])
            let problem = library.errorMessage
            library.errorMessage = nil
            return problem
        }
        server.start()
    }

    private func end() {
        UIApplication.shared.isIdleTimerDisabled = false
        server.stop()
    }
}

// MARK: - Yıl özeti

struct YearRecapView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var history: HistoryStore
    @EnvironmentObject private var analysis: AnalysisStore
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var recap: YearRecap?
    @State private var picture: Image?

    var body: some View {
        ScrollView {
            if let recap {
                if recap.seconds < 60 {
                    EmptyStateView(systemImage: "calendar", title: "\(String(year)) için kayıt yok", message: "Şarkı dinledikçe yıl özetin burada oluşur.")
                } else {
                    VStack(spacing: 20) {
                        RecapCard(recap: recap)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        if let picture {
                            ShareLink(item: picture, preview: SharePreview("MG Müzik \(String(recap.year)) Özeti", image: picture)) {
                                Label("Görsel Olarak Paylaş", systemImage: "square.and.arrow.up").font(.headline)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        if let first = recap.firstDate {
                            Text("Dinleme geçmişi \(first.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "tr")))) tarihinden itibaren tutuluyor.")
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                    }
                    .padding()
                }
            }
        }
        .navigationTitle("Yıl Özeti")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            let years = YearRecap.years(history.entries)
            if years.count > 1 {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Picker("Yıl", selection: $year) { ForEach(years, id: \.self) { Text(String($0)).tag($0) } }
                }
            }
        }
        .task(id: year) {
            let made = YearRecap(year: year, entries: history.entries, tracks: library.tracks, analysis: analysis.results)
            recap = made
            let renderer = ImageRenderer(content: RecapCard(recap: made).frame(width: 390))
            renderer.scale = 3
            picture = renderer.uiImage.map { Image(uiImage: $0) }
        }
    }
}

struct RecapCard: View {
    let recap: YearRecap

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 2) {
                Text("MG Müzik").font(.subheadline.weight(.semibold)).opacity(0.8)
                Text("\(String(recap.year)) Özetin").font(.largeTitle.bold())
            }
            HStack(alignment: .top) {
                number("\(Int(recap.seconds / 60))", "dakika")
                number("\(recap.plays)", "çalma")
                number("\(recap.longestStreak)", "gün üst üste")
            }
            list("En Çok Dinlediğin Şarkılar", recap.songs)
            if !recap.artists.isEmpty { list("En Çok Dinlediğin Sanatçılar", recap.artists) }
            let facts = self.facts
            if !facts.isEmpty { Text(facts).font(.subheadline).opacity(0.9) }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(red: 0.36, green: 0.18, blue: 0.86), Color(red: 0.62, green: 0.13, blue: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, .dark)
    }

    private var facts: String {
        var out: [String] = []
        if let genre = recap.genre { out.append("En sevdiğin tür \(genre).") }
        if let mood = recap.mood { out.append("Yılın ruh hali: \(mood.title.lowercased(with: Locale(identifier: "tr"))).") }
        if let month = recap.topMonth {
            let names = ["Ocak", "Şubat", "Mart", "Nisan", "Mayıs", "Haziran", "Temmuz", "Ağustos", "Eylül", "Ekim", "Kasım", "Aralık"]
            out.append("En çok müzik dinlediğin ay \(names[month - 1]).")
        }
        if let hour = recap.topHour { out.append("En sevdiğin saat aralığı \(String(format: "%02d:00–%02d:00", hour, (hour + 1) % 24)).") }
        return out.joined(separator: " ")
    }

    private func number(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.title.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).opacity(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func list(_ title: String, _ items: [YearRecap.Item]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ForEach(Array(items.enumerated()), id: \.element.id) { n, item in
                HStack(spacing: 12) {
                    Text("\(n + 1)").font(.headline).monospacedDigit().frame(width: 18)
                    ArtworkView(track: item.track, cornerRadius: 8).frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(item.detail).font(.caption).opacity(0.8).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text("\(max(1, Int(item.seconds / 60))) dk").font(.caption).monospacedDigit().opacity(0.8)
                }
            }
        }
    }
}

// MARK: - Liste kapağı

enum PlaylistCovers {
    private static let cache = NSCache<NSString, UIImage>()

    static func image(_ playlist: Playlist) -> UIImage? {
        guard let stamp = playlist.coverStamp else { return nil }
        let key = "\(playlist.id)\(stamp)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let image = UIImage(contentsOfFile: playlist.coverURL.path) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}
