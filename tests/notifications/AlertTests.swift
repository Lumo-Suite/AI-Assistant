import XCTest

final class AlertTests: XCTestCase {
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
