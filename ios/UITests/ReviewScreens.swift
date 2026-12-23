import XCTest

/// Walks the screens the release review looks at. Set `TEST_RUNNER_COASTAL_SHOTS` to a folder to
/// save each screen as a PNG; without it the test only checks that each screen opens.
final class ReviewScreens: XCTestCase {
    private var folder: URL? {
        ProcessInfo.processInfo.environment["COASTAL_SHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    @MainActor func capture(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
    }

    @MainActor
    func testReviewScreens() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let demo = app.buttons["Try the demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 8))
        capture(app, "Board-disconnected")
        demo.tap()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 6))
        capture(app, "Board-demo")
        app.buttons["Start ride"].tap()
        XCTAssertTrue(app.buttons["Finish ride"].waitForExistence(timeout: 5))
        capture(app, "Board-recording")
        app.buttons["Finish ride"].tap()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 4))
        capture(app, "Board-after-ride")

        app.tabBars.buttons["Rides"].tap()
        XCTAssertTrue(app.staticTexts["Ride history"].firstMatch.waitForExistence(timeout: 4))
        capture(app, "Rides")
        app.swipeUp()
        capture(app, "Rides-bottom")
        app.tabBars.buttons["Garage"].tap()
        XCTAssertTrue(app.buttons["Leave demo"].waitForExistence(timeout: 4))
        capture(app, "Garage")
        app.buttons["Leave demo"].tap()

        app.terminate()
        app.launchArguments = ["-demo", "-rides"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let rows = app.buttons.matching(identifier: "rideRow")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 8))
        rows.element(boundBy: 1).tap()
        XCTAssertTrue(app.descendants(matching: .any)["rideMap"].firstMatch.waitForExistence(timeout: 8))
        capture(app, "Ride-detail")
        app.swipeUp()
        capture(app, "Ride-detail-2")
        app.swipeUp()
        capture(app, "Ride-detail-3")

        app.terminate()
        app.launchArguments = ["-garage"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let watch = app.buttons["Apple Watch"]
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 8))
        capture(app, "Garage-offline")
        for _ in 0..<5 where !watch.exists || !watch.isHittable { app.swipeUp() }
        XCTAssertTrue(watch.isHittable)
        watch.tap()
        XCTAssertTrue(app.navigationBars["Apple Watch"].waitForExistence(timeout: 4))
        capture(app, "Watch-settings")
        app.swipeUp()
        capture(app, "Watch-settings-2")
    }

    @MainActor
    func testBoardLooks() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let art = app.buttons["boardArtwork"]
        XCTAssertTrue(art.waitForExistence(timeout: 8))
        art.tap()
        let camo = app.buttons["Orange camo"]
        XCTAssertTrue(camo.waitForExistence(timeout: 5))
        capture(app, "Your-board-stock")
        camo.tap()
        XCTAssertTrue(camo.wait(for: \.isSelected, toEqual: true, timeout: 4))
        capture(app, "Your-board-camo")
        let new = app.buttons["newSetup"]
        for _ in 0..<4 where !new.isHittable { app.swipeUp() }
        new.tap()
        let name = app.textFields["Setup name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        capture(app, "New-setup")
        app.buttons["Orange"].tap()
        app.steppers.firstMatch.buttons["Increment"].tap()
        name.tap()
        name.typeText("Evening")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 5))
        capture(app, "Your-board-custom")
    }

    @MainActor
    func testCompactBoard() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-compact-board"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let start = app.buttons["Start ride"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        capture(app, "Board-compact")
        app.swipeUp()
        let mileage = app.buttons["openMileage"]
        XCTAssertTrue(mileage.isHittable)
        XCTAssertLessThanOrEqual(mileage.frame.maxY, start.frame.minY)
        capture(app, "Board-compact-controls")
    }

    @MainActor
    func testLargestBoard() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-long-board-name", "-UIPreferredContentSizeCategoryName",
                               "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 8))
        capture(app, "Board-largest-text")
        app.swipeUp()
        capture(app, "Board-largest-controls")
    }
}
