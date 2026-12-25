import XCTest

final class OfflineTests: XCTestCase {
    @MainActor
    func testDetectionNeedsNoManualCountAndCanStayOffline() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Offline"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["5"].exists)
        XCTAssertFalse(app.staticTexts["Hyper"].exists)
        XCTAssertTrue(app.buttons["Scan for boards"].exists)
        XCTAssertTrue(app.staticTexts["Scanning uses Bluetooth. Coastal Check connects only after you choose a board and confirm."].exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.buttons["Connect and read"].exists)
        do { try audit(app) }
        // On a slow Mac an audit can run out of time, which says nothing about the screen. A second timeout fails the test.
        catch let error as NSError where error.code == -56 { try audit(app) }
    }

    @MainActor private func audit(_ app: XCUIApplication) throws {
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .hitRegion, .textClipped])
    }
}
