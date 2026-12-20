import XCTest

final class PickerTests: XCTestCase {
    func testForeground() throws { try pick(background: false) }
    func testBackground() throws { try pick(background: true) }

    private func pick(background: Bool) throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Use a disposable simulator")
        #endif
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "com.lumosuite.aiAssistant")
        func find(_ labels: [String]) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", labels)).firstMatch
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 45))
        let browse = find(["浏览", "Browse"])
        XCTAssertTrue(browse.waitForExistence(timeout: 45))
        if background {
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
            app.activate()
            XCTAssertTrue(browse.waitForExistence(timeout: 10))
        }
        let file = find(["report-qa", "report-qa.txt"])
        if !file.exists {
            browse.tap()
            let local = find(["我的 iPhone", "我的iPhone", "On My iPhone"])
            if local.waitForExistence(timeout: 2) { local.tap() }
            let folder = find(["LabSamples"])
            if folder.waitForExistence(timeout: 2) { folder.tap() }
        }
        guard file.waitForExistence(timeout: 4) else { return XCTFail("Missing fixture") }
        let open = find(["打开", "Open"])
        file.tap()
        if open.waitForExistence(timeout: 2) { open.tap() }
        XCTAssertTrue(file.waitForNonExistence(timeout: 5))
    }
}
