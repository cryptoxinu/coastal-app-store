import XCTest

/// The App Store pictures, from the demo board and public landmarks. Runs only in store-shots.yml: it needs Apple Maps, and it
/// checks nothing the other tests don't. Set `TEST_RUNNER_COASTAL_STORE` to run it.
final class StoreShots: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["COASTAL_STORE"] != nil, "Only for App Store pictures")
    }

    @MainActor private func open(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + ["-demo", "-skip-first-run"]
        app.launch()
        return app
    }

    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
    }

    /// Map tiles and routes come from the network and say nothing when they are drawn.
    private func settle(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    @MainActor private func scroll(_ app: XCUIApplication, to element: XCUIElement) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
    }

    @MainActor
    func testBoardAndRide() {
        let app = open([])
        let art = app.buttons["boardArtwork"]
        XCTAssertTrue(art.waitForExistence(timeout: 60))
        art.tap()
        // The rider's own name for the board, so no maker's name leads the picture.
        let name = app.textFields["Name"]
        scroll(app, to: name)
        name.tap()
        if let old = name.value as? String { name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        name.typeText("City board\n")
        app.navigationBars["Your board"].buttons.firstMatch.tap()
        let start = app.buttons["Start ride"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        settle(2)
        shot(app, "1-board")
        start.tap()
        XCTAssertTrue(app.staticTexts["liveMode"].firstMatch.waitForExistence(timeout: 15))
        // Long enough for the ride to have a distance worth showing.
        settle(45)
        shot(app, "2-ride")
        app.buttons["Finish ride"].tap()
    }

    @MainActor
    func testTrip() {
        // The sample clock is told in New York time: 9:41 in the morning in California.
        let app = open(["-plan", "-plan-typed", "-plan-store", "-plan-clock", "12:41", "-trip-replay"])
        for (field, text) in [("planTo", "Dolores"), ("planFrom", "Lake Merritt")] {
            let box = app.textFields[field]
            XCTAssertTrue(box.waitForExistence(timeout: 60))
            box.tap()
            box.typeText(text)
            let place = app.buttons["samplePlace"]
            XCTAssertTrue(place.waitForExistence(timeout: 20))
            place.tap()
            XCTAssertTrue(place.waitForNonExistence(timeout: 5))
        }
        let start = app.buttons["startTrip"]
        XCTAssertTrue(start.waitForExistence(timeout: 60))
        settle(8)
        shot(app, "3-plan")
        start.tap()
        XCTAssertTrue(app.descendants(matching: .any)["turnBanner"].firstMatch.waitForExistence(timeout: 60), "Apple Maps gave no street route")
        settle(20)
        shot(app, "4-follow")
        app.buttons["tripNext"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["tripBoarding"].firstMatch.waitForExistence(timeout: 20), "One tap moves to the station")
        settle(4)
        shot(app, "extra-train")
    }

    @MainActor
    func testFinishedRide() {
        let app = open(["-rides"])
        let row = app.buttons.matching(identifier: "rideRow").element(boundBy: 1)
        XCTAssertTrue(row.waitForExistence(timeout: 60))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["rideMap"].firstMatch.waitForExistence(timeout: 60))
        settle(8)
        shot(app, "5-ride-map")
        app.buttons["Energy"].firstMatch.tap()
        settle(3)
        shot(app, "extra-ride-energy")
    }

    @MainActor
    func testSetup() {
        let app = open([])
        let art = app.buttons["boardArtwork"]
        XCTAssertTrue(art.waitForExistence(timeout: 60))
        art.tap()
        let camo = app.buttons["Orange camo"]
        XCTAssertTrue(camo.waitForExistence(timeout: 15))
        camo.tap()
        for (name, color, taps) in [("Smooth paths", "Teal", 0), ("Rough streets", "Ivory", 5)] {
            let new = app.buttons["newSetup"]
            app.bringIntoView(new)
            new.tap()
            let field = app.textFields["Setup name"]
            XCTAssertTrue(field.waitForExistence(timeout: 15))
            app.buttons[color].tap()
            for _ in 0..<taps { app.steppers.firstMatch.buttons["Increment"].tap() }
            field.tap()
            field.typeText(name)
            app.buttons["Save"].tap()
            XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 15))
        }
        settle(2)
        shot(app, "6-setup")
    }
}
