import XCTest
final class Live: XCTestCase {
    private let small = false
    private let swipeRun = ""

    @MainActor
    private func swipedRecipient(in app: XCUIApplication, devices: XCUIElementQuery) throws -> XCUIElement {
        let count = app.descendants(matching: .any)["share.onlineCount"]
        let row = app.descendants(matching: .any)["share.devices"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        let until = Date().addingTimeInterval(18)
        while Date() < until && (!count.exists || count.label != "5 台在线") {
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertEqual(count.label, "5 台在线")
        let viewport = row.frame.intersection(app.frame)
        XCTAssertGreaterThanOrEqual(viewport.height, 84)
        XCTAssertLessThan(viewport.height, 170)
        // Off-screen buttons may still be present in the accessibility tree.
        func visible() -> [XCUIElement] {
            devices.allElementsBoundByIndex.filter {
                let f = $0.frame
                return !f.isEmpty && viewport.contains(CGPoint(x: f.midX, y: f.midY)) && $0.isHittable
            }
        }
        let before = visible()
        let first = try XCTUnwrap(before.first)
        let ids = Set(before.map(\.identifier))
        XCTAssertLessThan(ids.count, 5, "Run on a portrait iPhone")
        XCTAssertTrue(before.allSatisfy { abs($0.frame.minY - first.frame.minY) < 3 })
        capture("before-swipe")
        row.swipeLeft()
        let after = visible()
        let recipient = try XCTUnwrap(after.first { !ids.contains($0.identifier) })
        XCTAssertTrue(after.allSatisfy { abs($0.frame.minY - recipient.frame.minY) < 3 })
        XCTAssertTrue(recipient.label.hasPrefix("发送给"))
        XCTAssertFalse(app.buttons["发送"].exists)
        capture("after-swipe")
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let destination = String(recipient.label.dropFirst("发送给".count))
        try Data(destination.utf8).write(to: dir.appendingPathComponent(swipeRun + ".target"), options: .atomic)
        // Let the host check all five receivers for unsolicited offers first.
        let ack = dir.appendingPathComponent(swipeRun + ".ready")
        let deadline = Date().addingTimeInterval(15)
        while !FileManager.default.fileExists(atPath: ack.path), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: ack.path))
        XCTAssertTrue(recipient.isHittable)
        return recipient
    }

    func capture(_ title:String) {
        let shot = XCUIScreen.main.screenshot()
        try? shot.pngRepresentation.write(to: FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("live-"+title+".png"))
        let a = XCTAttachment(screenshot:shot)
        a.name = title
        a.lifetime = .keepAlways
        add(a)
    }
    @MainActor
    func testRealShare() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier:"dev.lanp2p.ios.fixture")
        let host = XCUIApplication(bundleIdentifier: "dev.lanp2p.ios")
        if small {
            if host.state != .notRunning { host.terminate() }
            XCTAssertTrue(host.wait(for: .notRunning, timeout: 8))
            app.launchArguments = ["--small-document"]
        }
        app.launch()
        XCTAssertTrue(app.buttons["fixture.start"].waitForExistence(timeout:12))
        app.buttons["fixture.start"].tap()
        Thread.sleep(forTimeInterval:3)
        capture("origin")
        func find(_ name: String) -> XCUIElement {
            app.descendants(matching:.any).matching(NSPredicate(format:"label == %@", name)).firstMatch
        }
        let target = find("局域互传")
        if !target.exists || !target.isHittable {
            for _ in 0..<3 {
                let more = app.descendants(matching:.any).matching(NSPredicate(format:"label IN %@",["More","更多"])).firstMatch
                if more.exists && more.isHittable { more.tap(); break }
                let finger = app.coordinate(withNormalizedOffset:CGVector(dx:0.85,dy:0.585))
                finger.press(forDuration:0.08,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.15,dy:0.585)))
                if target.exists && target.isHittable { break }
            }
        }
        capture("chooser")
        XCTAssertTrue(target.waitForExistence(timeout:5))
        target.tap()
        Thread.sleep(forTimeInterval:3)
        let devices = app.descendants(matching:.any).matching(NSPredicate(format:"identifier BEGINSWITH 'share.device.'"))
        XCTAssertTrue(devices.firstMatch.waitForExistence(timeout:8))
        XCTAssertFalse(app.buttons["发送"].exists)
        XCTAssertFalse(app.buttons["确认发送"].exists)
        let recipient = try swipeRun.isEmpty ? devices.firstMatch : swipedRecipient(in: app, devices: devices)
        XCTAssertTrue(recipient.waitForExistence(timeout:8))
        XCTAssertTrue(recipient.isHittable)
        let close = app.buttons["share.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(recipient.frame.height, 84)
        XCTAssertGreaterThanOrEqual(recipient.frame.minY - close.frame.maxY, 36)
        capture("actual")
        if small { XCTAssertEqual(host.state, .notRunning) }
        recipient.tap()
        Thread.sleep(forTimeInterval:0.7)
        XCTAssertFalse(app.buttons["确认发送"].exists)
        capture("waiting")
        let start = app.buttons["fixture.start"]
        let until = Date().addingTimeInterval(25)
        while Date() < until && (!start.exists || !start.isHittable || recipient.exists) {
            if small { XCTAssertEqual(host.state, .notRunning) }
            Thread.sleep(forTimeInterval:0.3)
        }
        capture("result")
        XCTAssertFalse(recipient.exists)
        XCTAssertTrue(start.isHittable)
        if small {
            XCTAssertEqual(host.state, .notRunning)
            XCTAssertEqual(app.state, .runningForeground)
            return
        }
        let dir = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        XCUIDevice.shared.press(.home)
        try Data("ok".utf8).write(to:dir.appendingPathComponent("dismissed"))
        Thread.sleep(forTimeInterval:8)
    }
}
