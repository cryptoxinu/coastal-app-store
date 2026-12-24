import XCTest

/// Apple's accessibility audit on every main screen: each control needs a name and the right kind, so VoiceOver can use it.
/// Contrast, touch size and text size findings are attached for review, because maps and artwork trip them by design.
///
/// The findings were read one by one on December 24, 2026 (iPhone 17, iOS 26.5):
/// - True, fixed: Plan's trip time and arrival charge kept one size, so their captions outgrew them.
/// - Not true, contrast: the colors named measure 4.8:1 to 19:1 (`Colors.swift`). Most are rows caught passing behind
///   the tab bar. New setup's Save is off until the setup has a name, and turned-off controls are exempt.
/// - True, left as it is: the 18 pt station dots on Plan's map. A tap shows a name the steps below already give, and
///   stations sit closer together than 44 pt, so bigger targets would cover each other.
/// - Not ours, touch size: Apple's "Legal" link on the map.
/// - Not true, text size: the bar buttons (Done, Cancel, Save, End, Leave demo) are the system's, which shows them large
///   on touch and hold. The other texts named use the system's text styles and grow.
/// - Not true, clipped text: the texts named have no line limit and wrap. The From and To fields are one line and scroll.
/// - Not known: a ride's map runs the review audit out of time. Its names and traits are still checked.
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

        report()
    }

    /// The other screens a main task passes through.
    @MainActor
    func testTaskScreensHaveNamesForEveryControl() throws {
        var app = XCUIApplication()
        app.launchArguments = ["-first-run"]
        app.launch()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 60))
        try audit(app, "Welcome")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.buttons["Read agreements"].waitForExistence(timeout: 15))
        try audit(app, "Before you ride")
        app.buttons["Read agreements"].tap()
        XCTAssertTrue(app.buttons["I agree"].waitForExistence(timeout: 15))
        try audit(app, "Terms & safety")
        app.terminate()

        app = open(["-expired-board"])
        XCTAssertTrue(app.buttons["Connect to Demo board"].waitForExistence(timeout: 60))
        try audit(app, "Choose your board")
        app.terminate()

        app = open(["-demo"])
        XCTAssertTrue(app.buttons["Battery and Range"].waitForExistence(timeout: 60))
        app.buttons["Battery and Range"].tap()
        XCTAssertTrue(app.navigationBars["Battery & range"].waitForExistence(timeout: 15))
        try audit(app, "Battery & range")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["rideMode"].tap()
        XCTAssertTrue(app.navigationBars["Ride mode"].waitForExistence(timeout: 15))
        try audit(app, "Ride mode")
        app.buttons["Done"].tap()
        app.buttons["beamsSettings"].tap()
        XCTAssertTrue(app.navigationBars["Beams"].waitForExistence(timeout: 15))
        try audit(app, "Beams")
        app.buttons["Done"].tap()
        app.buttons["boardTitle"].tap()
        XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 15))
        try audit(app, "Your board")
        let new = app.buttons["New setup"]
        for _ in 0..<10 where !new.exists || !new.isHittable { app.swipeUp(velocity: .slow) }
        new.tap()
        XCTAssertTrue(app.textFields["Setup name"].waitForExistence(timeout: 15))
        try audit(app, "New setup")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 15))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 15))
        app.buttons["Start ride"].tap()
        XCTAssertTrue(app.buttons["Finish ride"].waitForExistence(timeout: 15))
        try audit(app, "Riding")
        app.terminate()

        app = open(["-plan", "-plan-sample", "-plan-offline", "-plan-clock", "13:00", "-trip-no-location"])
        XCTAssertTrue(app.buttons["Start trip"].waitForExistence(timeout: 60))
        app.buttons["Start trip"].tap()
        XCTAssertTrue(app.buttons["followInCoastal"].waitForExistence(timeout: 20))
        try audit(app, "Navigate with")
        app.buttons["followInCoastal"].tap()
        XCTAssertTrue(app.buttons["tripNext"].waitForExistence(timeout: 20))
        try audit(app, "Trip")
        app.terminate()
        report()
    }

    @MainActor private func report() {
        let report = XCTAttachment(string: (["Must fix"] + blocking + ["", "For review"] + notes).joined(separator: "\n"))
        report.name = "Accessibility"
        report.lifetime = .keepAlways
        add(report)
        XCTAssertTrue(blocking.isEmpty, blocking.joined(separator: "\n"))
    }
}
