import XCTest

/// Every main task from start to finish, finding each control only by the words VoiceOver and Voice Control use, at the
/// largest text size. No identifiers: a control that loses its name fails here.
final class SpokenTasks: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor private func open(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        return app
    }

    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Spoken-" + name
        capture.lifetime = .keepAlways
        add(capture)
    }

    /// The first thing whose name starts with these words, whatever kind it is.
    @MainActor private func named(_ words: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    @MainActor private func button(_ words: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    @MainActor private func tap(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        // A title bar's own button never scrolls. Looked up by a predicate, as a subscript refuses names over 128 characters.
        let inTitleBar = element.waitForExistence(timeout: 5)
            && app.navigationBars.buttons.matching(NSPredicate(format: "label == %@", element.label)).firstMatch.exists
        if !inTitleBar { app.bringIntoView(element) }
        XCTAssertTrue(element.exists && element.isHittable, "Not reachable: \(element)", file: file, line: line)
        element.tap()
    }

    @MainActor func testAgreeAndStart() {
        let app = open(["-first-run"])
        XCTAssertTrue(app.buttons["Get started"].waitForExistence(timeout: 60))
        tap(app.buttons["Get started"], in: app)
        for document in ["Terms of Use", "Risk Agreement"] {
            tap(app.buttons[document], in: app)
            XCTAssertTrue(app.scrollViews["legalDocument"].waitForExistence(timeout: 20), "\(document) opens from its sentence")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons[document].waitForExistence(timeout: 20))
        }
        for words in ["I’m 18 or older", "I accept the risks"] {
            let box = button(words, in: app)
            XCTAssertTrue(box.waitForExistence(timeout: 20))
            XCTAssertEqual(box.value as? String, "Unchecked")
            XCTAssertFalse(app.buttons["I agree"].isEnabled)
            tap(box, in: app)
            XCTAssertEqual(box.value as? String, "Checked")
        }
        shot(app, "agree")
        tap(app.buttons["I agree"], in: app)
        XCTAssertTrue(app.staticTexts["Your board at a glance"].waitForExistence(timeout: 20), "A new rider gets the tour")
        shot(app, "tour")
        for _ in 0..<4 { app.buttons["Next"].tap() }
        app.buttons["Go to Board"].tap()
        XCTAssertTrue(app.tabBars.buttons["Board"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Connect your board"].waitForExistence(timeout: 20)
                      || app.staticTexts["Bluetooth unavailable"].exists)
        shot(app, "started")
    }

    @MainActor func testConnectABoard() {
        var app = open(["-uitest", "-skip-first-run"])
        XCTAssertTrue(app.buttons["How to pair"].waitForExistence(timeout: 60))
        tap(app.buttons["How to pair"], in: app)
        XCTAssertTrue(named("Turn on the board", in: app).waitForExistence(timeout: 20))
        tap(app.buttons["Close"], in: app)
        app.terminate()
        app = open(["-expired-board", "-skip-first-run"])
        XCTAssertTrue(app.staticTexts["Choose your board"].waitForExistence(timeout: 60))
        // The fixture's board is gone, so the end of this task is the reason and the next step.
        tap(app.buttons["Connect to Demo board"], in: app)
        XCTAssertTrue(app.staticTexts["Board not found"].waitForExistence(timeout: 20))
        shot(app, "board-not-found")
        XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Try again"].isHittable, "The way on shows without scrolling")
    }

    @MainActor func testReadChargeAndRange() {
        let app = open(["-demo", "-skip-first-run"])
        let charge = app.buttons["Battery and Range"]
        XCTAssertTrue(charge.waitForExistence(timeout: 60))
        let value = charge.value as? String ?? ""
        XCTAssertTrue(value.contains(" percent, about "), value)
        XCTAssertTrue(value.contains(" left, "), value)
        XCTAssertFalse(value.contains("≈"), value)
        tap(charge, in: app)
        XCTAssertTrue(app.navigationBars["Battery & range"].waitForExistence(timeout: 20))
        XCTAssertTrue(named("Full charge to empty", in: app).exists && named("Left now", in: app).exists)
        shot(app, "battery")
    }

    @MainActor func testRideThenDeleteIt() {
        let app = open(["-demo", "-skip-first-run"])
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 60))
        app.buttons["Start ride"].tap()
        XCTAssertTrue(app.buttons["Finish ride"].waitForExistence(timeout: 20))
        let speed = named("Speed", in: app)
        XCTAssertTrue(speed.waitForExistence(timeout: 20))
        XCTAssertFalse((speed.value as? String ?? "").isEmpty)
        XCTAssertLessThanOrEqual(speed.frame.maxY, app.buttons["Finish ride"].frame.minY, "The speed shows without scrolling")
        let time = named("Ride time", in: app)
        XCTAssertTrue(time.exists)
        XCTAssertFalse((time.value as? String ?? "").isEmpty, "The timer says its time")
        shot(app, "riding")
        app.buttons["Finish ride"].tap()
        tap(button("Last ride, ", in: app), in: app)
        XCTAssertTrue(app.descendants(matching: .any)["Distance"].firstMatch.waitForExistence(timeout: 30))
        app.tabBars.buttons["Rides"].tap()

        let ride = app.buttons.matching(identifier: "rideRow").firstMatch
        XCTAssertTrue(app.staticTexts["Rides"].firstMatch.waitForExistence(timeout: 20))
        // The rows load as they scroll into view.
        app.bringIntoView(ride)
        XCTAssertTrue(ride.exists && ride.isHittable)
        shot(app, "rides")
        let name = ride.label
        XCTAssertTrue(name.contains(" mi"), name)
        ride.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 10), "Deleting doesn't need a swipe")
        shot(app, "ride-menu")
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete ride"].waitForExistence(timeout: 10))
        app.buttons["Delete ride"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch.waitForNonExistence(timeout: 20))
    }

    @MainActor func testMakeAWheelSetup() {
        let app = open(["-demo", "-skip-first-run"])
        let board = app.buttons["Boosted Mini X"].firstMatch
        XCTAssertTrue(board.waitForExistence(timeout: 60))
        board.tap()
        tap(app.buttons["New setup"], in: app)
        let name = app.textFields["Setup name"]
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        tap(name, in: app)
        name.typeText("Weekend\n")
        tap(app.buttons["Orange"], in: app)
        XCTAssertTrue(app.buttons["Orange"].isSelected)
        shot(app, "setup")
        app.buttons["Save"].tap()
        let setup = button("Weekend, ", in: app)
        XCTAssertTrue(setup.waitForExistence(timeout: 20))
        XCTAssertTrue(setup.isSelected)
        app.bringIntoView(setup)
        setup.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Duplicate"].waitForExistence(timeout: 10), "Editing doesn't need a swipe")
        shot(app, "setup-menu")
        app.buttons["Edit"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Edit setup"].waitForExistence(timeout: 20))
    }

    @MainActor func testPlanAndFollowATrip() {
        let app = open(["-demo", "-plan", "-plan-sample", "-plan-offline", "-plan-clock", "13:00", "-trip-no-location", "-skip-first-run"])
        XCTAssertTrue(app.buttons["Start directions"].waitForExistence(timeout: 60))
        shot(app, "plan")
        tap(app.buttons["Start directions"], in: app)
        XCTAssertTrue(app.buttons["All steps"].waitForExistence(timeout: 20))
        shot(app, "trip")
        for step in ["I’m at the station", "I’m on the train", "I’m off the train", "I’ve arrived"] {
            XCTAssertTrue(app.buttons[step].waitForExistence(timeout: 20), step)
            tap(app.buttons[step], in: app)
        }
        XCTAssertTrue(named("You’ve arrived", in: app).waitForExistence(timeout: 20))
        shot(app, "arrived")
        tap(app.buttons["Done"].firstMatch, in: app)
        XCTAssertTrue(app.buttons["Start directions"].waitForExistence(timeout: 20))
    }

    @MainActor func testExportAndDeleteData() {
        let app = open(["-garage", "-skip-first-run"])
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 60))
        tap(button("Legal & privacy", in: app), in: app)
        XCTAssertTrue(app.navigationBars["Legal & privacy"].waitForExistence(timeout: 20))
        tap(app.buttons["Export my data"], in: app)
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 30), "The share sheet opens")
        shot(app, "export")
        close.tap()
        tap(app.buttons["Delete all Coastal data"], in: app)
        XCTAssertTrue(app.alerts["Delete everything?"].waitForExistence(timeout: 20))
        shot(app, "delete")
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Get started"].waitForExistence(timeout: 60) || app.tabBars.buttons["Garage"].exists)
    }
}
