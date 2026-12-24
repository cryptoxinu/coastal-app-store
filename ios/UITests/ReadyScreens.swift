import XCTest

extension ReviewScreens {
    @MainActor func testFirstRunAndPrivacy() { readyScreens(large: false) }
    @MainActor func testFirstRunAndPrivacyLargestText() { readyScreens(large: true) }

    @MainActor func testBoardCheck() { boardCheck(large: false) }
    @MainActor func testBoardCheckLargestText() { boardCheck(large: true) }

    /// A board from an earlier version is confirmed first, and a swapped controller doesn't decide its name.
    @MainActor func boardCheck(large: Bool, small: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-check-board", "-skip-first-run"]
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        let size = (small ? "-small" : "") + (large ? "-largest" : "")
        let connect = app.buttons["checkConnect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 60))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        capture(app, "Check-reported" + size)
        let model = app.buttons.matching(identifier: "checkModel").firstMatch
        for _ in 0..<6 where !model.isHittable || model.frame.maxY > connect.frame.minY { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(model.label.hasPrefix("Boosted Stealth"))
        model.tap()
        let mini = app.buttons["Boosted Mini X"]
        XCTAssertTrue(app.buttons["Boosted Dual"].waitForExistence(timeout: 15))
        capture(app, "Check-models" + size)
        // With the largest text the last models don't exist until the menu scrolls.
        for _ in 0..<6 where !mini.exists || !mini.isHittable { app.swipeUp(velocity: .slow) }
        mini.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Boosted Mini X. Your pick")).firstMatch.waitForExistence(timeout: 15))
        capture(app, "Check-picked" + size)
        let guide = app.buttons["How to pair"]
        for _ in 0..<6 where !guide.isHittable || guide.frame.maxY > connect.frame.minY { app.swipeUp(velocity: .slow) }
        capture(app, "Check-end" + size)
        guide.tap()
        XCTAssertTrue(app.buttons["guideConnect"].waitForExistence(timeout: 15))
        app.buttons["Close"].tap()
        XCTAssertTrue(connect.waitForExistence(timeout: 15))
        let later = app.buttons["Not now"]
        if !large { XCTAssertTrue(later.isHittable, "The way out shows without scrolling") }
        for _ in 0..<6 where !later.isHittable { app.swipeUp(velocity: .slow) }
        later.tap()
        XCTAssertTrue(app.buttons["boardTitle"].waitForExistence(timeout: 20))
        XCTAssertFalse(connect.exists)
        capture(app, "Check-later" + size)
        let again = app.buttons["Connect"].firstMatch
        for _ in 0..<6 where !again.exists || !again.isHittable { app.swipeUp(velocity: .slow) }
        again.tap()
        XCTAssertTrue(connect.waitForExistence(timeout: 15), "Connect shows the check first")
        for _ in 0..<8 where !connect.isHittable { app.swipeUp(velocity: .slow) }
        connect.tap()
        XCTAssertTrue(app.buttons["boardTitle"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.buttons["boardTitle"].label, "Boosted Mini X")
        capture(app, "Check-done" + size)
        app.terminate()
    }

    /// Legal & privacy asks before deleting routes, and leaving the question deletes nothing.
    @MainActor func testAsksBeforeDeletingRoutes() {
        let app = XCUIApplication()
        app.launchArguments = ["-garage", "-skip-first-run"]
        app.launch()
        let delete = app.buttons["Delete all routes"].firstMatch
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 60))
        let privacy = app.buttons["privacy"].firstMatch
        for _ in 0..<10 where !privacy.exists || !privacy.isHittable { app.swipeUp() }
        capture(app, "Garage-end")
        privacy.tap()
        XCTAssertTrue(app.navigationBars["Legal & privacy"].waitForExistence(timeout: 15))
        capture(app, "Privacy")
        for _ in 0..<10 where !delete.exists || !delete.isHittable { app.swipeUp() }
        delete.tap()
        shotOfQuestion(app, "Ride stats and heart rate stay", name: "Garage-delete-routes")
        XCTAssertTrue(delete.isHittable)
        let leaves = app.buttons["What leaves this iPhone"].firstMatch
        for _ in 0..<10 where !leaves.exists || !leaves.isHittable { app.swipeUp() }
        capture(app, "Privacy-end")
        leaves.tap()
        XCTAssertTrue(app.staticTexts["Your IP address"].waitForExistence(timeout: 15))
        capture(app, "Privacy-sharing")
    }

    /// Checks that the question is on screen, then leaves it without agreeing.
    @MainActor private func shotOfQuestion(_ app: XCUIApplication, _ detail: String, name: String) {
        let question = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", detail)).firstMatch
        let shown = question.waitForExistence(timeout: 15)
        capture(app, name)
        if !shown { add(XCTAttachment(string: app.debugDescription)) }
        XCTAssertTrue(shown, "Coastal asks first")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 15))
    }

    @MainActor func readyScreens(large: Bool, small: Bool = false) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-first-run"]
        // With a board from an earlier version too: declining the terms must not lead to its check.
        if !large && !small { app.launchArguments.append("-check-board") }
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
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 60))
        shot("first-run")
        reveal("Continue").tap()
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
        XCTAssertFalse(app.buttons["checkConnect"].exists)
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
        shotOfQuestion(app, "Boards, photos, settings", name: "Ready-delete" + (small ? "-small" : "") + (large ? "-largest" : ""))
        let export = app.buttons["exportData"]
        // A row under the navigation bar still counts as hittable, but the bar takes the tap.
        let bar = app.navigationBars["Legal & privacy"].frame.maxY
        for _ in 0..<10 where !export.exists || export.frame.minY < bar { app.swipeDown() }
        XCTAssertTrue(export.isHittable)
        export.tap()
        XCTAssertTrue(app.descendants(matching: .any)["riderShare"].waitForExistence(timeout: 15)
                      || app.otherElements["ActivityListView"].exists || app.sheets.firstMatch.exists)
        shot("export")
        app.terminate()
    }
}
