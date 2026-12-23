import XCTest

/// Apple's accessibility audit on every main screen: each control needs a name and the right kind, so VoiceOver can use it.
/// Contrast, touch size and text size findings are attached for review, because maps and artwork trip them by design.
final class AccessibilityScreens: XCTestCase {
    private var blocking: [String] = []
    private var notes: [String] = []
    private var found: [String] = []

    @MainActor private func audit(_ app: XCUIApplication, _ screen: String) throws {
        blocking += try issues(app, screen, [.sufficientElementDescription, .trait])
        // These only feed the review. Resizing a map's text over and over can outlast even the second try.
        do { notes += try issues(app, screen, [.contrast, .hitRegion, .dynamicType, .textClipped]) }
        catch where Self.timedOut(error) { notes.append("\(screen): not reviewed, the audit timed out") }
    }

    /// Everything one audit finds. On a slow Mac an audit of a map can run out of time, which says nothing about the
    /// screen, so it gets a second try. A second timeout fails the test.
    @MainActor private func issues(_ app: XCUIApplication, _ screen: String, _ types: XCUIAccessibilityAuditType) throws -> [String] {
        do { return try audited(app, screen, types) }
        catch where Self.timedOut(error) { return try audited(app, screen, types) }
    }

    @MainActor private func audited(_ app: XCUIApplication, _ screen: String, _ types: XCUIAccessibilityAuditType) throws -> [String] {
        found = []
        try app.performAccessibilityAudit(for: types) { issue in
            let element = issue.element
            self.found.append("\(screen): \(issue.compactDescription) [\(element?.identifier ?? "") \(element?.label ?? "no element") \(element?.frame ?? .zero)]")
            return true
        }
        return found
    }

    /// A slow audit ends in one of two ways: the audit gives up, or XCTest stops waiting for it.
    private static func timedOut(_ error: Error) -> Bool {
        let error = error as NSError
        return error.code == -56 || (error.domain == "com.apple.dt.XCTest.XCTFuture" && error.code == 1000)
    }

    @MainActor private func open(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + ["-skip-first-run"]
        app.launch()
        return app
    }

    @MainActor
    func testMainScreensHaveNamesForEveryControl() throws {
        var app = open(["-uitest"])
        let demo = app.buttons["Try the demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 60))
        try audit(app, "Board, no board")
        demo.tap()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 15))
        try audit(app, "Board")
        app.tabBars.buttons["Rides"].tap()
        let ride = app.buttons.matching(identifier: "rideRow").firstMatch
        XCTAssertTrue(ride.waitForExistence(timeout: 15))
        try audit(app, "Rides")
        for _ in 0..<5 where !ride.isHittable { app.swipeUp(velocity: .slow) }
        ride.tap()
        XCTAssertTrue(app.descendants(matching: .any)["rideMap"].firstMatch.waitForExistence(timeout: 30))
        try audit(app, "Ride")
        app.tabBars.buttons["Garage"].tap()
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 15))
        try audit(app, "Garage")
        let privacy = app.buttons["privacy"]
        for _ in 0..<10 where !privacy.exists || !privacy.isHittable { app.swipeUp() }
        privacy.tap()
        XCTAssertTrue(app.navigationBars["Legal & privacy"].waitForExistence(timeout: 15))
        try audit(app, "Legal & privacy")
        app.terminate()

        app = open(["-plan", "-plan-sample", "-plan-earlier", "-plan-clock", "12:00"])
        XCTAssertTrue(app.buttons["option-skate"].waitForExistence(timeout: 60))
        try audit(app, "Plan")
        app.terminate()

        let report = XCTAttachment(string: (["Must fix"] + blocking + ["", "For review"] + notes).joined(separator: "\n"))
        report.name = "Accessibility"
        report.lifetime = .keepAlways
        add(report)
        XCTAssertTrue(blocking.isEmpty, blocking.joined(separator: "\n"))
    }
}
