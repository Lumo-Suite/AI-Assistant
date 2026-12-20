import XCTest

final class AlertTests: XCTestCase {
    func testScheduleBeforeReboot() throws {
        let app = XCUIApplication(bundleIdentifier: "com.lumosuite.aiAssistant")
        try testAllowDailyBrief()
        XCTAssertTrue(app.staticTexts["Brief scheduled"].waitForExistence(timeout: 20), app.debugDescription)
    }

    func testTapAfterReboot() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Use a disposable simulator")
        #endif
        let app = XCUIApplication(bundleIdentifier: "com.lumosuite.aiAssistant")
        XCTAssertEqual(app.state, .notRunning)
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let brief = system.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "每日简报已就绪，打开消息中心查看")
        ).firstMatch
        guard brief.waitForExistence(timeout: 155) else {
            return XCTFail("Missing daily banner: \(system.debugDescription)")
        }
        XCTAssertEqual(app.state, .notRunning)
        brief.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        let daily = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "每日简报")
        ).firstMatch
        XCTAssertTrue(daily.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(app.staticTexts["消息中心"].exists, app.debugDescription)
    }

    func testAllowDailyBrief() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Use a disposable simulator")
        #endif
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let permission = system.alerts.containing(
            NSPredicate(format: "label CONTAINS[c] 'notification' OR label CONTAINS '通知'")
        ).firstMatch
        let allow = permission.buttons.matching(
            NSPredicate(format: "label IN %@", ["Allow", "允许"])
        ).firstMatch
        guard allow.waitForExistence(timeout: 45) else {
            return XCTFail("Missing notification prompt: \(system.alerts.debugDescription)")
        }
        allow.tap()
    }
}
