import XCTest

extension ReviewScreens {
    @MainActor func testFirstRunAndPrivacy() { readyScreens(large: false) }
    @MainActor func testFirstRunAndPrivacyLargestText() { readyScreens(large: true) }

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
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 60))
        shot("first-run")
        reveal("Continue").tap()
        XCTAssertTrue(app.buttons["Read terms"].waitForExistence(timeout: 15))
        shot("risks")
        reveal("Read terms").tap()
        let agree = app.buttons["Agree and continue"]
        XCTAssertTrue(agree.waitForExistence(timeout: 15))
        XCTAssertFalse(agree.isEnabled)
        shot("documents")
        reveal("termsBox").tap()
        XCTAssertFalse(agree.isEnabled)
        reveal("riskBox").tap()
        XCTAssertTrue(agree.isEnabled)
        let decline = reveal("Decline")
        shot("assent")
        decline.tap()
        XCTAssertTrue(app.buttons["Review terms"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Connect"].exists)
        shot("declined")
        app.tabBars.buttons["Garage"].tap()
        XCTAssertTrue(app.buttons["privacy"].waitForExistence(timeout: 15))
        reveal("privacy").tap()
        XCTAssertTrue(app.navigationBars["Legal & privacy"].waitForExistence(timeout: 15))
        shot("privacy")
        reveal("Delete all Coastal data").tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 15))
        shot("delete")
        app.buttons["Cancel"].tap()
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
