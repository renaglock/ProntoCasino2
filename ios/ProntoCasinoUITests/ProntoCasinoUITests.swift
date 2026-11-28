import XCTest

final class ProntoCasinoUITests: XCTestCase {
    func testLoginCatalogAndOrder() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(es)", "-AppleLocale", "es_CL"]
        app.launch()
        if app.buttons["login.submit"].waitForExistence(timeout: 10) {
            app.buttons["login.submit"].tap()
        }
        XCTAssertTrue(app.tabBars.buttons["Menú"].waitForExistence(timeout: 30), app.debugDescription)
        let addButton = app.buttons["add.BEB-01"]
        for _ in 0..<8 {
            if addButton.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(addButton.isHittable)
        addButton.tap()
        app.buttons["cart.open"].tap()
        XCTAssertTrue(app.buttons["cart.confirm"].waitForExistence(timeout: 5))
        app.buttons["cart.confirm"].tap()
        XCTAssertTrue(app.staticTexts["Código de retiro"].waitForExistence(timeout: 20), app.debugDescription)
        let detail = XCTAttachment(screenshot: app.screenshot())
        detail.name = "Comanda y QR"
        detail.lifetime = .keepAlways
        add(detail)
        app.buttons["Cerrar"].firstMatch.tap()
        app.tabBars.buttons["Pedidos"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Comanda #'")).firstMatch.waitForExistence(timeout: 10))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Pedidos del estudiante"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
