import XCTest

final class UIFlow: XCTestCase {
    private func capture(_ title: String) throws {
        guard let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            XCTFail("Missing test runner documents")
            return
        }
        try XCUIScreen.main.screenshot().pngRepresentation.write(
            to: directory.appendingPathComponent(title + ".png"), options: .atomic)
    }

    @MainActor
    func testPairAndInspect() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "dev.lanp2p.ios")
        app.launch()
        let code = app.buttons["pairCode"]
        XCTAssertTrue(code.waitForExistence(timeout: 12))
        try capture("ios-welcome")
        code.tap()
        let address = app.textFields["pairAddress"]
        XCTAssertTrue(address.waitForExistence(timeout: 4))
        address.tap()
        address.typeText(TemporaryPeer.address)
        let digits = app.secureTextFields["pairDigits"]
        digits.tap()
        digits.typeText(TemporaryPeer.code)
        let submit = app.buttons["pairSubmit"]
        if !submit.isHittable { app.swipeUp() }
        XCTAssertTrue(submit.isEnabled)
        submit.tap()

        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'deviceCard.'")).firstMatch
        let deadline = Date().addingTimeInterval(20)
        repeat {
            if system.alerts.firstMatch.exists {
                let button = system.alerts.buttons.matching(NSPredicate(
                    format: "label IN %@", ["Allow", "OK", "允许", "好"])).firstMatch
                if button.exists { button.tap() }
            }
            if card.exists && card.value as? String == "在线" && !system.alerts.firstMatch.exists { break }
            Thread.sleep(forTimeInterval: 0.4)
        } while Date() < deadline
        XCTAssertTrue(card.exists)
        XCTAssertEqual(card.label, "Studio")
        XCTAssertEqual(card.value as? String, "在线")
        app.buttons["filterOnline"].tap()
        XCTAssertTrue(card.exists)
        app.buttons["filterAll"].tap()
        try capture("ios-devices")
        let details = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'deviceDetails.'")).firstMatch
        details.tap()
        let automatic = app.buttons["permissionAuto"]
        XCTAssertTrue(automatic.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["permissionTap"].isSelected)
        automatic.tap()
        XCTAssertTrue(automatic.isSelected)
        try capture("ios-details")
        app.buttons["permissionTap"].tap()
        app.buttons["detailsSave"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.buttons["sendFile"].waitForExistence(timeout: 6))
        try capture("ios-send")
    }
}
