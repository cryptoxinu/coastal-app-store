import XCTest

extension ReviewScreens {
    @MainActor
    func testPlanScreens() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-typed", "-plan-clock", "12:00"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let from = app.textFields["planFrom"], to = app.textFields["planTo"]
        XCTAssertTrue(from.waitForExistence(timeout: 60))
        XCTAssertTrue(to.exists)
        XCTAssertFalse(app.buttons["Street colors"].exists)
        capture(app, "Plan-empty-without-permission")

        func type(_ field: XCUIElement, _ text: String) {
            field.tap()
            field.typeText(text)
            let result = app.buttons["samplePlace"]
            XCTAssertTrue(result.waitForExistence(timeout: 20))
            result.tap()
            XCTAssertTrue(result.waitForNonExistence(timeout: 5))
        }

        type(to, "Civic")
        type(from, "Union")
        let skate = app.buttons["option-skate"]
        XCTAssertTrue(skate.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["option-walk"].exists)
        XCTAssertTrue(app.buttons["option-apple"].exists)
        XCTAssertFalse(app.buttons["Street colors"].exists)
        capture(app, "Plan-Denver-both-typed")
        app.buttons["Swap places"].tap()
        XCTAssertEqual(from.value as? String, "Civic Center Park")
        XCTAssertEqual(to.value as? String, "Union Station")
        app.buttons["Clear start and destination"].tap()
        from.tap()
        XCTAssertTrue(app.buttons["Choose on map"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["My location"].exists)
        let clear = app.buttons["Clear recent places"]
        XCTAssertTrue(clear.waitForExistence(timeout: 20))
        clear.tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout: 5))
        app.buttons["Choose on map"].tap()
        let use = app.buttons["Use this point"]
        XCTAssertTrue(use.waitForExistence(timeout: 20))
        use.tap()
        XCTAssertTrue(app.buttons["Clear start and destination"].waitForExistence(timeout: 20))

        app.terminate()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-earlier", "-plan-clock", "12:00"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.staticTexts["Using your earlier location"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["Retry"].exists)
        XCTAssertTrue(skate.exists)
        capture(app, "Plan-earlier-location")

        for large in [false, true] {
            app.terminate()
            app.launchArguments = ["-plan", "-plan-sample", "-plan-berlin", "-plan-clock", large ? "06:00" : "18:00"]
            if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
            app.launchArguments.append("-skip-first-run")
            app.launch()
            XCTAssertTrue(skate.waitForExistence(timeout: 60))
            capture(app, large ? "Plan-largest-text" : "Plan-Berlin")
            XCTAssertTrue(app.buttons["option-apple"].exists)
            XCTAssertTrue(app.buttons["option-walk"].exists)
            app.buttons["Show details"].tap()
            let details = app.buttons["planDetails"]
            for _ in 0..<12 where !(details.exists && details.isHittable) { app.swipeUp() }
            details.tap()
            let flat = app.descendants(matching: .any)["flatRange"].firstMatch
            for _ in 0..<6 where !flat.exists { app.swipeUp() }
            XCTAssertTrue(flat.exists)
            // The sample clock is in the timetable zone. Berlin gets midday and midnight in every season.
            let conditions = app.descendants(matching: .any)["planConditions"].firstMatch
            if large { XCTAssertFalse(conditions.exists) }
            else { XCTAssertEqual(conditions.label, "Dark, use Beams") }
            XCTAssertFalse(app.descendants(matching: .any)["scheduleWarning"].firstMatch.exists)
            XCTAssertFalse(app.buttons["Street colors"].exists)
            capture(app, large ? "Plan-details-largest-text" : "Plan-Berlin-details")
        }
    }

    /// Leave at and Arrive by, from the button above the ways, and back to now from the button that replaces Start.
    @MainActor
    func testPlanForLater() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "80", "-skip-first-run"]
        app.launch()
        let when = app.buttons["planWhen"], start = app.buttons["startTrip"]
        XCTAssertTrue(when.waitForExistence(timeout: 60))
        XCTAssertTrue(start.exists)
        when.tap()
        XCTAssertTrue(app.buttons["Arrive by"].waitForExistence(timeout: 20))
        capture(app, "Plan-when")
        app.buttons["Arrive by"].tap()
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 20))
        capture(app, "Plan-when-arrive")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["leaveNow"].waitForExistence(timeout: 60), "Directions wait until it is time")
        XCTAssertFalse(start.exists)
        XCTAssertTrue(when.label.hasPrefix("Arrive by "), when.label)
        capture(app, "Plan-arrive-by")
        app.buttons["leaveNow"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 60))
        XCTAssertTrue(when.label.hasPrefix("Leave now"), when.label)
    }
}
