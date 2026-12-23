import XCTest

final class ScreenTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() { continueAfterFailure = true }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testMainFlow() {
        app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Karışık Çal"].waitForExistence(timeout: 40))
        sleep(8)
        shot("01-ana-sayfa")

        app.tabBars.buttons["Kitaplık"].tap()
        app.staticTexts["Şarkılar"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Gece Treni"].waitForExistence(timeout: 10))
        app.staticTexts["Gece Treni"].firstMatch.tap()
        sleep(2)
        shot("02-sarkilar-mini-oynatici")

        // Mini oynatıcıda sola kaydırınca sonraki şarkı
        let mini = app.descendants(matching: .any)["mini-oynatici"].firstMatch
        mini.swipeLeft()
        sleep(1)
        XCTAssertTrue(mini.label.contains("Sahil Yolu"), mini.label)
        mini.swipeRight()
        sleep(1)
        XCTAssertTrue(mini.label.contains("Gece Treni"), mini.label)
        mini.swipeLeft()
        sleep(1)
        shot("03-mini-kaydirma")

        // Mini çubuktan sarma
        let bar = app.otherElements["Şarkı konumu"].firstMatch
        XCTAssertTrue(bar.exists)
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).press(forDuration: 0.05, thenDragTo: bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        sleep(1)
        print("MGLOG mini konum", bar.value ?? "-")
        shot("04-mini-sarma")

        mini.tap()
        sleep(2)
        shot("05-oynatici")
        // Kapağa dokununca duraklat/oynat, kaydırınca sonraki
        let art = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Albüm kapağı'")).firstMatch
        art.tap()
        XCTAssertTrue(app.buttons["Oynat"].firstMatch.waitForExistence(timeout: 3), "kapak dokunma")
        art.tap()
        let before = art.label
        art.swipeLeft()
        sleep(1)
        XCTAssertNotEqual(before, art.label, "kapak kaydırma")
        app.buttons["Sıradaki şarkılar"].tap()
        sleep(1)
        shot("06-sira")
        app.buttons["Bitti"].firstMatch.tap()
        sleep(1)
        app.buttons["Kapat"].firstMatch.tap()
        sleep(1)

        app.tabBars.buttons["Ana Sayfa"].tap()
        app.buttons["Ayarlar"].firstMatch.tap()
        sleep(1)
        shot("07-ayarlar")
        app.staticTexts["Görünüm"].firstMatch.tap()
        // Tema anında değişmeli
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tema' AND label CONTAINS 'Sistem'")).firstMatch.tap()
        app.buttons["Koyu"].firstMatch.tap()
        sleep(1)
        shot("08-ayarlar-koyu")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.staticTexts["Ses"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Parça Geçişleri'")).firstMatch.tap()
        sleep(1)
        shot("09-gecisler")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ekolayzer'")).firstMatch.tap()
        sleep(1)
        shot("10-ekolayzer")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let find = app.searchFields.firstMatch
        find.tap()
        find.typeText("vokal")
        XCTAssertTrue(app.staticTexts["Vokal Kısma"].waitForExistence(timeout: 5))
        shot("10-ayar-arama")
        app.staticTexts["Vokal Kısma"].firstMatch.tap()
        sleep(1)
        shot("10-ses")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        for label in ["Cancel", "Vazgeç", "İptal", "close", "Kapat"] where app.buttons[label].exists && app.buttons[label].isHittable { app.buttons[label].firstMatch.tap(); break }
        sleep(1)
        let about = app.staticTexts["Hakkında"].firstMatch
        for _ in 0..<15 where !(about.exists && about.frame.height > 0 && about.frame.maxY < 780) { app.swipeUp(velocity: .fast) }
        about.tap()
        sleep(1)
        shot("11-hakkinda")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Bitti"].firstMatch.tap()

        app.tabBars.buttons["Ara"].tap()
        sleep(1)
        shot("12-ara")
        XCUIDevice.shared.press(.home)
        sleep(6)
        shot("13-ana-ekran-ada")
    }

    func testNewScreens() {
        app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Karışık Çal"].waitForExistence(timeout: 40))
        app.tabBars.buttons["Kitaplık"].tap()
        app.staticTexts["Klasörler"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Yol Müzikleri"].waitForExistence(timeout: 10))
        shot("30-klasorler")
        app.staticTexts["Yol Müzikleri"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Uzun Yol"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.staticTexts["Şarkılar"].firstMatch.tap()
        app.buttons["Seç"].firstMatch.tap()
        app.buttons["Tümünü Seç"].tap()
        shot("31-secim")
        app.buttons.matching(NSPredicate(format: "label ENDSWITH 'Şarkıyı Düzenle'")).firstMatch.tap()
        app.switches["Albüm"].firstMatch.switches.firstMatch.tap()
        sleep(1)
        shot("32-toplu-duzenle")
        app.buttons["İptal"].firstMatch.tap()
        app.buttons["Bitti"].firstMatch.tap()

        app.tabBars.buttons["Listeler"].tap()
        app.buttons["Yeni çalma listesi"].firstMatch.tap()
        app.buttons["Yeni Akıllı Liste"].tap()
        let name = app.textFields["Liste adı"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Unutulanlar")
        app.buttons["Kural Ekle"].tap()
        sleep(1)
        shot("33-akilli-liste")
        app.buttons["Kaydet"].tap()
        XCTAssertTrue(app.staticTexts["Unutulanlar"].waitForExistence(timeout: 5))
        shot("34-listeler")

        app.tabBars.buttons["Ana Sayfa"].tap()
        app.staticTexts["Karışık Çal"].firstMatch.tap()
        sleep(3)
        app.buttons["Ayarlar"].firstMatch.tap()
        sleep(1)
        app.staticTexts["Kitaplık ve Müzik Ekleme"].firstMatch.tap()
        let wifi = app.staticTexts["Bilgisayardan Wi-Fi ile Aktar"].firstMatch
        for _ in 0..<14 where !(wifi.exists && wifi.frame.midY < 760) { app.swipeUp(velocity: .slow) }
        wifi.tap()
        sleep(3)
        shot("35-wifi")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let about = app.staticTexts["Hakkında"].firstMatch
        for _ in 0..<15 where !(about.exists && about.frame.height > 0 && about.frame.maxY < 780) { app.swipeUp(velocity: .fast) }
        about.tap()
        sleep(1)
        shot("36-hakkinda")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Bitti"].firstMatch.tap()

        app.tabBars.buttons["Kitaplık"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.staticTexts["İstatistikler"].firstMatch.tap()
        app.staticTexts["Yıl Özeti"].firstMatch.tap()
        sleep(2)
        shot("37-yil-ozeti")
    }

    /// Görsel ayarlar açıkken oynatıcı
    func testVisuals() {
        app = XCUIApplication()
        app.launchArguments = ["-mg.artworkAnimation", "shatter", "-mg.visualizer", "spectrum", "-mg.dynamicTheme", "YES", "-mg.appearance", "light"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Karışık Çal"].waitForExistence(timeout: 40))
        app.staticTexts["Karışık Çal"].tap()
        sleep(1)
        app.descendants(matching: .any)["mini-oynatici"].firstMatch.tap()
        sleep(2)
        for i in 0..<5 {
            shot("2\(i)-parcalanma-spektrum")
            usleep(130_000)
        }
    }

    func testVersion23() {
        app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Karışık Çal"].waitForExistence(timeout: 40))
        app.staticTexts["Karışık Çal"].firstMatch.tap()
        sleep(2)
        let edit = app.buttons["Ana Sayfayı Düzenle"].firstMatch
        for _ in 0..<8 { app.swipeUp() }
        shot("40-ana-sayfa-alt")
        edit.tap()
        XCTAssertTrue(app.switches["Albümler"].waitForExistence(timeout: 5))
        shot("41-ana-sayfa-duzeni")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.descendants(matching: .any)["mini-oynatici"].firstMatch.tap()
        sleep(3)
        shot("42-dalga-form")
        app.buttons["Tam Ekran"].tap()
        sleep(3)
        shot("44-tam-ekran")
        XCTAssertTrue(app.buttons["Tam ekrandan çık"].exists || app.windows.firstMatch.exists)
        if !app.buttons["Tam ekrandan çık"].exists { app.windows.firstMatch.tap() }
        app.buttons["Tam ekrandan çık"].tap()
        sleep(2)
        shot("45-geri-donus")
        app.buttons["Kapat"].firstMatch.tap()
        sleep(1)

        app.tabBars.buttons["Ana Sayfa"].tap()
        for _ in 0..<6 where !app.buttons["Ayarlar"].isHittable { app.swipeDown() }
        app.buttons["Ayarlar"].firstMatch.tap()
        sleep(1)
        app.staticTexts["Görünüm"].firstMatch.tap()
        app.buttons["Uygulama Simgesi"].firstMatch.tap()
        sleep(1)
        shot("46-simgeler")
        app.buttons["Ateş"].tap()
        sleep(3)
        shot("47-simge-degisti")
        let ok = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons.matching(NSPredicate(format: "label IN {'OK', 'Tamam'}")).firstMatch
        if ok.exists { ok.tap() } else if app.alerts.buttons.firstMatch.exists { app.alerts.buttons.firstMatch.tap() }
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Bitti"].firstMatch.tap()

        app.tabBars.buttons["Kitaplık"].tap()
        app.staticTexts["İstatistikler"].firstMatch.tap()
        app.staticTexts["Rozetler"].firstMatch.tap()
        sleep(1)
        shot("48-rozetler")
        XCUIDevice.shared.press(.home)
        sleep(4)
        shot("49-ana-ekran-tek-ada")
    }

    /// Sıra düzenleme, vokal / müzik kısma, A–B, şarkı bitince dur ve söz kartı
    func testVersion25() {
        app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Karışık Çal"].waitForExistence(timeout: 40))
        app.tabBars.buttons["Kitaplık"].tap()
        app.staticTexts["Şarkılar"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Gece Treni"].waitForExistence(timeout: 10))
        app.staticTexts["Gece Treni"].firstMatch.tap()
        sleep(1)
        app.descendants(matching: .any)["mini-oynatici"].firstMatch.tap()
        sleep(2)
        shot("50-araclar")

        app.buttons["Şarkı sözleri"].firstMatch.tap()
        sleep(1)
        app.buttons["Söz seçenekleri"].firstMatch.tap()
        app.buttons["Söz Kartı Oluştur"].firstMatch.tap()
        sleep(2)
        shot("51-soz-karti")
        app.buttons["Kapak"].firstMatch.tap()
        app.buttons["Şehrin ışıkları geride"].firstMatch.tap()
        sleep(1)
        shot("52-soz-karti-kapak")
        XCTAssertTrue(app.buttons["Paylaş"].firstMatch.exists)
        app.buttons["Paylaş"].firstMatch.tap()
        sleep(3)
        shot("53-soz-karti-paylas")
        app.swipeDown(velocity: .fast)
        // Bu arada şarkı biter ve sözü olmayan şarkıya geçilir; kart açık kalmalı.
        sleep(25)
        XCTAssertEqual(app.state, .runningForeground, "şarkı değişince kapandı")
        if app.buttons["Paylaş"].firstMatch.exists { app.navigationBars["Söz Kartı"].buttons["Kapat"].tap() }
        sleep(1)
        app.buttons["Bitti"].firstMatch.tap()
        sleep(1)

        // Şarkının ortasında bitmesin diye baştan başlayan bir şarkıya geçilir.
        app.buttons["Sonraki şarkı"].firstMatch.tap()
        sleep(2)
        shot("53-geri")
        app.buttons["A–B tekrarı: başlangıcı işaretle"].firstMatch.tap()
        sleep(1)
        shot("54-a")
        sleep(3)
        app.buttons["A–B tekrarı: bitişi işaretle"].firstMatch.tap()
        sleep(1)
        shot("54-ab")
        app.buttons["A–B tekrarını kapat"].firstMatch.tap()
        app.buttons["Uyku zamanlayıcısı"].firstMatch.tap()
        app.buttons["Şarkı Bitince Dur"].firstMatch.tap()
        sleep(1)
        app.buttons["Uyku zamanlayıcısı"].firstMatch.tap()
        sleep(1)
        shot("55-uyku")
        app.buttons["Zamanlayıcıyı Kapat"].firstMatch.tap()

        app.buttons["Sıradaki şarkılar"].firstMatch.tap()
        sleep(1)
        app.buttons.matching(NSPredicate(format: "label IN {'Edit', 'Düzenle'}")).firstMatch.tap()
        sleep(1)
        shot("56-sira-duzenle")
        let remove = app.images["minus.circle.fill"].firstMatch.exists ? app.images["minus.circle.fill"].firstMatch
            : app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove' OR label BEGINSWITH 'Sil' OR label BEGINSWITH 'Delete' OR label BEGINSWITH 'Kaldır'")).firstMatch
        XCTAssertTrue(remove.exists, "Düzenle silme düğmelerini açmadı")
        remove.tap()
        sleep(1)
        shot("56-sira-sil")
        let confirm = app.buttons.matching(NSPredicate(format: "label IN {'Delete', 'Sil', 'Kaldır', 'Remove'}")).allElementsBoundByIndex.last { $0.isHittable && $0.frame.midX > 250 }
        if let confirm { confirm.tap() } else { app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.43)).tap() }
        sleep(1)
        shot("57-sira-silindi")
        XCTAssertFalse(confirm?.exists ?? false, "satır silinmedi")
        // Düzenleme açıkken soldaki onay düğmesinin adı da "Bitti"dir; sayfayı sağdaki kapatır.
        let bar = app.navigationBars["Sıradaki"]
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        sleep(1)
        XCTAssertFalse(bar.exists)

        // Yavaş test makinesinde şarkı ayırma bitmeden sona ermesin.
        app.buttons["Duraklat"].firstMatch.tap()
        app.buttons["Müzik kısma"].firstMatch.tap()
        sleep(1)
        shot("58-muzik-kisma")
        app.buttons["Tamamen"].firstMatch.tap()
        let note = app.staticTexts["ayirma-durumu"].firstMatch
        let shown = note.waitForExistence(timeout: 15)
        shot("59-ayriliyor")
        XCTAssertTrue(shown, "ilerleme görünmedi")
        for _ in 0..<120 where note.exists { sleep(2) }
        shot("59-ayrildi")
        XCTAssertFalse(note.exists, "ayırma bitmedi: \(note.exists ? note.label : "")")
        app.buttons["Müzik kısma"].firstMatch.tap()
        app.buttons["Kapalı"].firstMatch.tap()
    }

    /// Widget'ı ana ekrana ekler, düğmelere basar ve ekrana yansıma süresini ölçer.
    func testWidget() {
        app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Karışık Çal"].waitForExistence(timeout: 40))
        app.staticTexts["Karışık Çal"].firstMatch.tap()
        sleep(4)
        XCUIDevice.shared.press(.home)
        sleep(3)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).press(forDuration: 2.5)
        sleep(2)
        shot("60-duzenleme")
        let edit = home.buttons.matching(NSPredicate(format: "label IN {'Edit', 'Düzenle'}")).firstMatch
        if edit.waitForExistence(timeout: 5) { edit.tap(); sleep(1) }
        let add = home.buttons.matching(NSPredicate(format: "label IN {'Add Widget', 'Araç Takımı Ekle', 'Widget Ekle'}")).firstMatch
        if add.waitForExistence(timeout: 5) { add.tap() }
        sleep(4)
        shot("61-galeri")
        // Uygulama Kitaplığı'nın ekran dışındaki arama alanı değil, galerininki seçilir.
        var search: XCUIElement?
        for _ in 0..<15 where search == nil {
            search = home.searchFields.allElementsBoundByIndex.first { $0.frame.minX >= 0 && $0.frame.maxX <= home.frame.maxX && $0.frame.width > 50 }
            if search == nil { sleep(2) }
        }
        search?.tap()
        sleep(2)
        search?.typeText("MG")
        sleep(6)
        shot("62-arama")
        let result = home.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'MG Müzik'")).allElementsBoundByIndex.last { $0.isHittable && $0.frame.minY > 100 }
        result?.tap()
        sleep(3)
        shot("63-secim")
        home.swipeLeft()
        sleep(2)
        shot("64-orta-boy")
        let confirm = home.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget' OR label CONTAINS 'Ekle'")).allElementsBoundByIndex.last { $0.isHittable }
        confirm?.tap()
        sleep(3)
        XCUIDevice.shared.press(.home)
        sleep(4)
        shot("65-widget")
        let next = home.descendants(matching: .any).matching(NSPredicate(format: "label == 'Sonraki'")).firstMatch
        guard next.waitForExistence(timeout: 5) else { print("MGLOG widget bulunamadı", home.debugDescription.prefix(6000)); return XCTFail("widget eklenemedi") }
        // Bildirim gelirse widget'ı örtmesin.
        sleep(6)
        // Düğmelerin yeri baştan alınır; gerçek kullanıcı gibi hep aynı noktaya basılır.
        func spot(_ label: String) -> XCUICoordinate {
            let f = home.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch.frame
            print("MGLOG yer", label, f)
            return home.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY))
        }
        let forward = spot("Sonraki"), back = spot("Önceki"), middle = spot("Duraklat")
        func press(_ place: XCUICoordinate, _ name: String) {
            place.tap()
            let start = Date()
            var line: [String] = []
            for i in 0..<14 {
                let on = home.switches.matching(NSPredicate(format: "label == 'Sonraki' AND value == '1'")).firstMatch.exists ? "1" : "0"
                let texts = ["Gece Treni", "Sahil Yolu", "Uzun Yol", "Deneme Grubu - Yavaş Dalga"].filter { home.staticTexts[$0].exists }
                line.append("\(Int(Date().timeIntervalSince(start) * 1000)):\(on):\(texts.joined(separator: "+"))")
                if i == 0 { shot("7-\(name)") }
            }
            print("MGLOG", name, line.joined(separator: " | "))
        }
        press(forward, "sonraki1")
        press(forward, "sonraki2")
        press(forward, "sonraki3")
        press(back, "onceki1")
        press(back, "onceki2")
        press(forward, "sonraki4")
        // Art arda durdur / oynat: her basış hemen işlenmeli, hiçbiri yutulmamalı.
        middle.tap(); sleep(3)
        middle.tap(); sleep(1)
        middle.tap(); sleep(3)
        shot("79-hizli-durdu")
        XCTAssertTrue(home.switches.matching(NSPredicate(format: "label == 'Oynat'")).firstMatch.exists, "oynatın hemen ardından durdurma yutuldu")
        middle.tap(); sleep(3)
        shot("79-hizli-caliyor")
        XCTAssertTrue(home.switches.matching(NSPredicate(format: "label == 'Duraklat'")).firstMatch.exists, "oynatma yutuldu")
        press(middle, "durdur")
        sleep(40)
        middle.tap()
        sleep(6)
        shot("80-uykudan-basladi")
        app.activate()
        sleep(2)
        XCTAssertTrue(app.buttons["Duraklat"].firstMatch.exists, "uykudan sonra oynatma başlamadı")
        shot("81-uygulama-basladi")
        XCUIDevice.shared.press(.home)
        sleep(3)
        press(middle, "durdur2")
        sleep(40)
        forward.tap()
        sleep(6)
        shot("82-uykudan-sonraki")
        app.activate()
        sleep(2)
        XCTAssertTrue(app.buttons["Duraklat"].firstMatch.exists, "dururken sonraki şarkı başlamadı")
        app.buttons["Ayarlar"].firstMatch.tap()
        shot("83-uygulama-sonraki")
    }
}
