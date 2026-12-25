import XCTest

final class StampUITests: XCTestCase {
    func testSend() {
        continueAfterFailure = true
        let app = XCUIApplication(), home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launchArguments = ["-planner.walkthroughDone", "YES", "-planner.lastSeenBuild", ProcessInfo.processInfo.environment["BUILD"] ?? ""]
        app.launch()
        func clearAlerts() { for name in ["Allow While Using App", "Allow", "OK", "Continue"] { let b = home.buttons[name]; if b.exists { b.tap(); sleep(1) } } }
        for _ in 0..<8 { sleep(1); clearAlerts() }
        let gear = app.buttons["Settings"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 20)); gear.tap(); sleep(2); clearAlerts()
        let up = app.buttons["Upload your silhouette"].firstMatch
        for _ in 0..<14 where !(up.exists && up.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(up.isHittable, "no upload button"); sleep(2)
        up.tap(); sleep(6)
        print("PICKER", app.images.allElementsBoundByIndex.prefix(12).map(\.label))
        let mine = app.images.matching(NSPredicate(format: "label CONTAINS %@", ProcessInfo.processInfo.environment["DAY"] ?? "December")).firstMatch
        if mine.waitForExistence(timeout: 10) { mine.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: 0.42)).tap() }
        for name in ["Add", "Done"] { let b = app.buttons[name].firstMatch; if app.buttons["Upload your silhouette"].exists == false, b.exists, b.isHittable { b.tap() } }
        let sent = app.staticTexts["On the logs on your Apple TV."]
        let ok = sent.waitForExistence(timeout: 25)
        print("TEXTS", app.staticTexts.allElementsBoundByIndex.suffix(30).map(\.label))
        XCTAssertTrue(ok, "not sent"); sleep(5)
        if ProcessInfo.processInfo.environment["OFF"] == "1" { app.buttons["Take it off the logs"].firstMatch.tap(); XCTAssertTrue(app.staticTexts["Off the logs."].waitForExistence(timeout: 20)); sleep(3) }
    }
}
