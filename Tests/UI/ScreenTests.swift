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
        // Tema anında değişmeli
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Tema' AND label CONTAINS 'Sistem'")).firstMatch.tap()
        app.buttons["Koyu"].firstMatch.tap()
        sleep(1)
        shot("08-ayarlar-koyu")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Parça Geçişleri'")).firstMatch.tap()
        sleep(1)
        shot("09-gecisler")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ekolayzer'")).firstMatch.tap()
        sleep(1)
        shot("10-ekolayzer")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        for _ in 0..<7 { app.swipeUp(velocity: .fast) }
        app.staticTexts["Hakkında"].firstMatch.tap()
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
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.2)
        sleep(1)
        shot("14-ada-genis")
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
        let wifi = app.staticTexts["Bilgisayardan Wi-Fi ile Aktar"].firstMatch
        for _ in 0..<14 where !(wifi.exists && wifi.frame.midY < 760) { app.swipeUp(velocity: .slow) }
        wifi.tap()
        sleep(3)
        shot("35-wifi")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        for _ in 0..<8 { app.swipeUp(velocity: .fast) }
        app.staticTexts["Hakkında"].firstMatch.tap()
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
}
