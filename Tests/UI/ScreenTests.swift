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
        let mini = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Gece Treni' AND label CONTAINS 'Bilinmeyen'")).allElementsBoundByIndex.last!
        mini.swipeLeft()
        sleep(1)
        shot("03-mini-kaydirma")
        let next = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sahil Yolu'")).allElementsBoundByIndex.last!
        XCTAssertTrue(next.exists)

        // Mini çubuktan sarma
        let bar = app.otherElements["Şarkı konumu"].firstMatch
        XCTAssertTrue(bar.exists)
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).press(forDuration: 0.05, thenDragTo: bar.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        sleep(1)
        print("MGLOG mini konum", bar.value ?? "-")
        shot("04-mini-sarma")

        app.buttons["Sonraki şarkı"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: -4, dy: 0.5)).tap()
        sleep(2)
        shot("05-oynatici")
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
        sleep(2)
        shot("13-ana-ekran-ada")
    }

    /// Görsel ayarlar açıkken oynatıcı
    func testVisuals() {
        app = XCUIApplication()
        app.launchArguments = ["-mg.artworkAnimation", "shatter", "-mg.visualizer", "spectrum", "-mg.dynamicTheme", "YES", "-mg.appearance", "light"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Karışık Çal"].waitForExistence(timeout: 40))
        app.staticTexts["Karışık Çal"].tap()
        sleep(1)
        app.buttons["Sonraki şarkı"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: -4, dy: 0.5)).tap()
        sleep(2)
        shot("20-parcalanma-spektrum")
        sleep(1)
        shot("21-parcalanma-spektrum")
    }
}
