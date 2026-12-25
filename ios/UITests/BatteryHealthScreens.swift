import XCTest

/// Battery health in each state a rider can meet, held still for its picture.
extension ReviewScreens {
    @MainActor func testBatteryHealth() {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        let states: [(sample: String, name: String, extra: [String])] = [
            ("worn", "Health-trend", []),
            ("worn", "Health-trend-largest", largest + ["-long-board-name"]),
            ("worn", "Health-weight", ["-health-weight", "95"]),
            ("worn", "Health-weight-largest", largest + ["-health-weight", "95"]),
            ("few", "Health-few-rides", []),
            ("none", "Health-no-rides", []),
            ("none", "Health-no-rides-largest", largest)
        ]
        let app = XCUIApplication()
        // One missing element must not cost the pictures of every state after it.
        continueAfterFailure = true
        for state in states {
            app.terminate()
            app.launchArguments = ["-demo", "-garage", "-health-sample", state.sample, "-skip-first-run"] + state.extra
            app.launch()
            XCTAssertTrue(app.buttons["yourBoard"].waitForExistence(timeout: 60), state.name)
            app.buttons["yourBoard"].tap()
            let battery = app.buttons["Battery & range"]
            XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 15), state.name)
            // A list makes its rows as they scroll near, so one below the screen doesn't exist yet.
            for _ in 0..<8 where !battery.exists || !battery.isHittable { app.swipeUp() }
            battery.tap()
            let health = app.buttons["batteryHealth"].firstMatch
            XCTAssertTrue(app.navigationBars["Battery & range"].waitForExistence(timeout: 15), state.name)
            for _ in 0..<8 where !health.exists || !health.isHittable { app.swipeUp() }
            capture(app, state.name + "-row")
            health.tap()
            XCTAssertTrue(app.navigationBars["Battery health"].waitForExistence(timeout: 15), state.name)
            let figure = app.staticTexts["batteryHealthFigure"].firstMatch
            if state.sample == "none" {
                XCTAssertTrue(app.staticTexts["batteryHealthNeeds"].firstMatch.waitForExistence(timeout: 15), state.name)
                XCTAssertFalse(figure.exists, "No number before there are enough rides")
            } else {
                XCTAssertTrue(figure.waitForExistence(timeout: 15), state.name)
            }
            capture(app, state.name)
            if state.sample == "worn" {
                let step = app.buttons["healthStep-battery"].firstMatch
                for _ in 0..<8 where !step.exists || !step.isHittable { app.swipeUp() }
                step.tap()
                let words = app.staticTexts["Any range the rest can’t explain counts as battery wear."].firstMatch
                for _ in 0..<3 where !words.waitForExistence(timeout: 5) { app.swipeUp() }
                XCTAssertTrue(words.exists, state.name)
                capture(app, state.name + "-step")
            }
            // The weight row is last on the page.
            app.swipeUp()
            app.swipeUp()
            capture(app, state.name + "-bottom")
        }
    }
}
