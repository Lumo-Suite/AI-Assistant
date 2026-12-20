import XCTest

final class AlertTests: XCTestCase {
    func testDenyThenGrantInSettings() throws {
        try openAfterDenial(grant: true)
    }

    func testDenyThenReturn() throws {
        try openAfterDenial(grant: false)
    }

    private func openAfterDenial(grant: Bool) throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Use a disposable simulator")
        #endif
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let permission = system.alerts.containing(
            NSPredicate(format: "label CONTAINS[c] 'notification' OR label CONTAINS '通知'")
        ).firstMatch
        let deny = permission.buttons.matching(
            NSPredicate(format: "label IN %@", ["Don’t Allow", "Don't Allow", "不允许"])
        ).firstMatch
        guard deny.waitForExistence(timeout: 45) else {
            return XCTFail("Missing permission prompt: \(system.alerts.debugDescription)")
        }
        deny.tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        guard settings.wait(for: .runningForeground, timeout: 25) else {
            return XCTFail("The app did not open notification settings")
        }
        defer { XCUIApplication(bundleIdentifier: "com.lumosuite.aiAssistant").activate() }
        if !grant { return }
        let toggle = settings.switches.matching(
            NSPredicate(format: "label IN %@", ["Allow Notifications", "允许通知"])
        ).firstMatch
        if !toggle.waitForExistence(timeout: 4) {
            let notifications = settings.buttons.matching(
                NSPredicate(format: "label IN %@", ["Notifications", "通知"])
            ).firstMatch
            for _ in 0..<4 {
                if notifications.exists && notifications.isHittable { break }
                settings.swipeUp()
            }
            guard notifications.exists && notifications.isHittable else {
                return XCTFail("Missing Notifications: \(settings.debugDescription)")
            }
            notifications.tap()
            if !toggle.waitForExistence(timeout: 2) {
                let assistant = settings.buttons.matching(
                    NSPredicate(format: "label BEGINSWITH 'AI Assistant'")
                ).firstMatch
                guard assistant.waitForExistence(timeout: 8) else {
                    return XCTFail("Missing AI Assistant: \(settings.debugDescription)")
                }
                assistant.tap()
            }
        }
        guard toggle.waitForExistence(timeout: 10) else {
            return XCTFail("Missing switch: \(settings.debugDescription)")
        }
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.tap()
        let granted = NSPredicate(format: "value == '1'")
        expectation(for: granted, evaluatedWith: toggle)
        waitForExpectations(timeout: 10)
    }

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
