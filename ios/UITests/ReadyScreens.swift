import XCTest

extension ReviewScreens {
    @MainActor func testFirstRunAndPrivacy() { readyScreens(large: false) }
    @MainActor func testFirstRunAndPrivacyLargestText() { readyScreens(large: true) }

    /// The Garage asks before deleting routes, and leaving the question deletes nothing.
    @MainActor func testGarageAsksBeforeDeletingRoutes() {
        let app = XCUIApplication()
        app.launchArguments = ["-garage", "-skip-first-run"]
        app.launch()
        let delete = app.buttons["Delete all routes"].firstMatch
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 60))
        for _ in 0..<10 where !delete.exists || !delete.isHittable { app.swipeUp() }
        delete.tap()
        shotOfQuestion(app, "Ride stats and heart rate stay", name: "Garage-delete-routes")
        XCTAssertTrue(delete.isHittable)
    }

    /// Checks that the question is on screen, then leaves it without agreeing.
    @MainActor private func shotOfQuestion(_ app: XCUIApplication, _ detail: String, name: String) {
        let question = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", detail)).firstMatch
        let shown = question.waitForExistence(timeout: 15)
        capture(app, name)
        if !shown { add(XCTAttachment(string: app.debugDescription)) }
        XCTAssertTrue(shown, "Coastal asks first")
        // iOS 26 can show the question beside its button, with no Cancel. A tap outside leaves it.
        if app.buttons["Cancel"].exists { app.buttons["Cancel"].tap() }
        else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.12)).tap() }
        XCTAssertTrue(question.waitForNonExistence(timeout: 15))
    }

    @MainActor func readyScreens(large: Bool, small: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-first-run"]
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        func shot(_ name: String) { capture(app, "Ready-" + name + (small ? "-small" : "") + (large ? "-largest" : "")) }
        func reveal(_ button: String) -> XCUIElement {
            let target = app.buttons[button].firstMatch
            for _ in 0..<10 where !target.exists || !target.isHittable { app.swipeUp() }
            XCTAssertTrue(target.isHittable, button)
            return target
        }
        XCTAssertTrue(app.buttons["Before you ride"].waitForExistence(timeout: 60))
        shot("first-run")
        reveal("Before you ride").tap()
        XCTAssertTrue(app.buttons["Read agreements"].waitForExistence(timeout: 15))
        shot("risks")
        reveal("Read agreements").tap()
        let agree = app.buttons["I agree"]
        XCTAssertTrue(agree.waitForExistence(timeout: 15))
        XCTAssertFalse(agree.isEnabled)
        shot("documents")
        if large {
            reveal("Terms of Use").tap()
            XCTAssertTrue(app.scrollViews["legalDocument"].waitForExistence(timeout: 15))
            shot("terms")
            app.swipeUp()
            app.swipeUp()
            shot("terms-reading")
            app.navigationBars.buttons.firstMatch.tap()
        }
        reveal("termsBox").tap()
        XCTAssertFalse(agree.isEnabled)
        reveal("riskBox").tap()
        XCTAssertTrue(agree.isEnabled)
        let decline = reveal("Not now")
        shot("assent")
        decline.tap()
        XCTAssertTrue(app.buttons["Review terms"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Connect"].exists)
        XCTAssertFalse(app.tabBars.buttons["Plan"].exists)
        XCTAssertFalse(app.tabBars.buttons["Rides"].exists)
        XCTAssertFalse(app.buttons["Try the demo"].exists)
        shot("declined")
        app.tabBars.buttons["Garage"].tap()
        XCTAssertTrue(app.buttons["privacy"].waitForExistence(timeout: 15))
        reveal("privacy").tap()
        XCTAssertTrue(app.navigationBars["Legal & privacy"].waitForExistence(timeout: 15))
        shot("privacy")
        reveal("Delete all Coastal data").tap()
        shotOfQuestion(app, "Remove all Coastal data", name: "Ready-delete" + (small ? "-small" : "") + (large ? "-largest" : ""))
        let export = app.buttons["exportData"]
        for _ in 0..<10 where !export.exists || !export.isHittable { app.swipeDown() }
        XCTAssertTrue(export.isHittable)
        export.tap()
        XCTAssertTrue(app.descendants(matching: .any)["riderShare"].waitForExistence(timeout: 15)
                      || app.otherElements["ActivityListView"].exists || app.sheets.firstMatch.exists)
        shot("export")
        app.terminate()
    }
}
