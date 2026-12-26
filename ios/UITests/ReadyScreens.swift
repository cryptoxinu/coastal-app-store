import XCTest

extension ReviewScreens {
    @MainActor func testFirstRunAndPrivacy() { readyScreens(large: false) }
    @MainActor func testFirstRunAndPrivacyLargestText() { readyScreens(large: true) }

    /// A rider who agreed and opens the terms again can only read them and leave. Nothing there records a decline.
    @MainActor func testReadingTheTermsAgainCannotDecline() {
        let app = XCUIApplication()
        app.launchArguments = ["-first-run"]
        app.launch()
        XCTAssertTrue(app.buttons["Get started"].waitForExistence(timeout: 60))
        app.buttons["Get started"].tap()
        XCTAssertTrue(app.buttons["Not now"].waitForExistence(timeout: 15), "A first-time rider can still say no")
        for box in ["termsBox", "riskBox"] { app.buttons[box].tap() }
        app.buttons["I agree"].tap()
        XCTAssertTrue(app.buttons["Skip"].waitForExistence(timeout: 20), "A new rider gets the tour")
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["Skip"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Plan"].waitForExistence(timeout: 20))
        app.tabBars.buttons["Garage"].tap()
        let review = app.buttons["Documents & agreement"]
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 20))
        for _ in 0..<6 where !review.exists || !review.isHittable { app.swipeUp() }
        XCTAssertFalse(app.buttons["Review terms"].exists, "That question is only for a rider who hasn't agreed")
        // Garage may keep the documents in Legal & privacy instead, where nothing can be declined either.
        if review.exists {
            review.tap()
            XCTAssertTrue(app.staticTexts["Terms & safety"].waitForExistence(timeout: 15))
            capture(app, "Ready-reading-again")
            for name in ["Not now", "I agree", "termsBox", "riskBox"] { XCTAssertFalse(app.buttons[name].exists, name) }
            app.buttons["Done"].tap()
            XCTAssertTrue(app.staticTexts["Terms & safety"].waitForNonExistence(timeout: 15))
        }
        XCTAssertTrue(app.tabBars.buttons["Plan"].exists, "The agreement still stands")
    }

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
        // The open menu can list the same row twice while it scrolls. The one to tap is the one that can be tapped.
        var mini: XCUIElement? {
            app.buttons.matching(NSPredicate(format: "label == %@", "Boosted Mini X")).allElementsBoundByIndex.first { $0.isHittable }
        }
        let change = app.alerts["Change to Boosted Mini X?"]
        func pick() {
            model.tap()
            XCTAssertTrue(app.buttons["Boosted Dual"].waitForExistence(timeout: 15))
            capture(app, "Check-models" + size)
            // With the largest text the last models don't exist until the menu scrolls.
            for _ in 0..<6 where mini == nil { app.swipeUp(velocity: .slow) }
            XCTAssertNotNil(mini, "The last model can be reached")
            mini?.tap()
            XCTAssertTrue(change.waitForExistence(timeout: 15), "The rider is told what changes first")
        }
        pick()
        capture(app, "Check-change" + size)
        change.buttons["Cancel"].tap()
        XCTAssertTrue(change.waitForNonExistence(timeout: 15))
        XCTAssertTrue(model.label.hasPrefix("Boosted Stealth"), "Cancel changes nothing")
        pick()
        change.buttons["Change model"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Boosted Mini X. Your pick")).firstMatch.waitForExistence(timeout: 15))
        capture(app, "Check-picked" + size)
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
            // What scrolls under the pinned buttons still counts as hittable, but they take the tap.
            let pinned = app.buttons["I agree"]
            func covered() -> Bool {
                ["Terms of Use", "Risk Agreement", "riskBox"].contains(button) && pinned.exists && target.frame.midY > pinned.frame.minY
            }
            for _ in 0..<16 where !target.exists || !target.isHittable || covered() { if covered() { app.scrollPage() } else { app.swipeUp() } }
            XCTAssertTrue(target.isHittable, button)
            XCTAssertFalse(covered(), button)
            return target
        }
        XCTAssertTrue(app.buttons["Get started"].waitForExistence(timeout: 60))
        shot("first-run")
        reveal("Get started").tap()
        let agree = app.buttons["I agree"]
        XCTAssertTrue(agree.waitForExistence(timeout: 15))
        XCTAssertFalse(agree.isEnabled)
        shot("documents")
        if !large {
            // Everything the rider agrees to shows at once, on the smallest phone too.
            for button in ["termsBox", "riskBox", "I agree", "Not now", "Privacy", "Health data", "Data sources"] {
                XCTAssertTrue(app.buttons[button].isHittable, button)
            }
            XCTAssertLessThanOrEqual(app.buttons["riskBox"].frame.maxY, agree.frame.minY, "The buttons cover no terms")
        }
        for document in ["Terms of Use", "Risk Agreement"] {
            reveal(document).tap()
            XCTAssertTrue(app.scrollViews["legalDocument"].waitForExistence(timeout: 15), document)
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons[document].waitForExistence(timeout: 15))
        }
        for box in ["termsBox", "riskBox"] {
            XCTAssertEqual(app.buttons[box].value as? String, "Unchecked", "Reading a document agrees to nothing")
        }
        if large {
            for _ in 0..<10 where !app.buttons["Terms of Use"].isHittable { app.swipeDown() }
            app.buttons["Terms of Use"].tap()
            XCTAssertTrue(app.scrollViews["legalDocument"].waitForExistence(timeout: 15))
            shot("terms")
            app.swipeUp()
            app.swipeUp()
            shot("terms-reading")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["termsBox"].waitForExistence(timeout: 15))
        }
        for _ in 0..<10 where !app.buttons["termsBox"].isHittable { app.swipeDown() }
        app.buttons["termsBox"].tap()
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
        // On the smallest phone with the largest text the row doesn't exist until the list scrolls.
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 15))
        let privacy = app.buttons["privacy"]
        app.bringIntoView(privacy)
        privacy.tap()
        XCTAssertTrue(app.navigationBars["Legal & privacy"].waitForExistence(timeout: 15))
        shot("privacy")
        // A swipe goes past it on the smallest phone.
        let everything = app.buttons["Delete all Coastal data"].firstMatch
        app.bringIntoView(everything)
        everything.tap()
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
