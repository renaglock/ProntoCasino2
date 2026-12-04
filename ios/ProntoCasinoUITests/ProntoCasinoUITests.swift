import XCTest

final class ProntoCasinoUITests: XCTestCase {
    func testCashierLandscapeShowsQueueAndDetail() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {throw XCTSkip("Requiere iPad")}
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments += ["-apiURL", "https://localhost:18443"]
        app.launch()
        if app.buttons["login.submit"].waitForExistence(timeout: 5) {
            let email = app.textFields["login.email"]
            email.tap()
            email.typeText("cristian@uct.cl")
            let password = app.secureTextFields["login.password"]
            password.tap()
            password.typeText("Cristian2026!\n")
            app.buttons["login.submit"].tap()
        }
        let caja = app.buttons["Caja"].firstMatch
        XCTAssertTrue(caja.waitForExistence(timeout: 30), app.debugDescription)
        caja.tap()
        let open = app.buttons["Abrir comanda"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 15), app.debugDescription)
        open.tap()
        let prepare = app.buttons["Confirmar preparación"].firstMatch
        XCTAssertTrue(prepare.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(open.isHittable)
        XCTAssertGreaterThan(prepare.frame.midX, open.frame.maxX)
        XCTAssertGreaterThanOrEqual(open.frame.height, 44)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Caja en iPad horizontal"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLoginCatalogAndOrder() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(es)", "-AppleLocale", "es_CL"]
        app.launch()
        if app.buttons["login.submit"].waitForExistence(timeout: 10) {
            XCTAssertEqual(app.textFields["login.email"].value as? String,"Correo")
            app.textFields["login.email"].tap()
            app.textFields["login.email"].typeText("renato@uct.cl")
            app.secureTextFields["login.password"].tap()
            app.secureTextFields["login.password"].typeText("Renato2026!")
            app.buttons["login.submit"].tap()
        }
        XCTAssertTrue(app.tabBars.buttons["Menús"].waitForExistence(timeout: 30), app.debugDescription)
        let addButton = app.buttons["add.BEB-01"]
        for _ in 0..<8 {
            if addButton.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(addButton.isHittable)
        addButton.tap()
        app.tabBars.buttons["Carrito"].tap()
        XCTAssertTrue(app.buttons["cart.confirm"].waitForExistence(timeout: 5))
        app.buttons["cart.confirm"].tap()
        XCTAssertTrue(app.buttons["Ver comanda y QR"].waitForExistence(timeout: 30))
        app.buttons["Ver comanda y QR"].tap()
        XCTAssertTrue(app.staticTexts["Código de retiro"].waitForExistence(timeout: 20), app.debugDescription)
        let detail = XCTAttachment(screenshot: app.screenshot())
        detail.name = "Comanda y QR"
        detail.lifetime = .keepAlways
        add(detail)
        app.buttons["Cerrar"].firstMatch.tap()
        app.tabBars.buttons["Reservas"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Comanda #'")).firstMatch.waitForExistence(timeout: 10))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Pedidos del estudiante"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
