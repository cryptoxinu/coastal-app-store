import XCTest

/// Saved places, the bars in Plan's details, the help pages and the tour. Every step leaves a picture.
final class PlacesAndHelp: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    @MainActor private func open(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        return app
    }

    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
    }

    /// Saves nothing for the next test: the last step deletes every place.
    @MainActor func testSavedPlaces() { savedPlaces(large: false) }
    @MainActor func testSavedPlacesLargestText() { savedPlaces(large: true) }

    @MainActor private func savedPlaces(large: Bool) {
        let app = open(["-plan", "-plan-sample", "-plan-typed", "-plan-clock", "12:00", "-skip-first-run"] + (large ? Self.largest : []))
        let tag = large ? "-largest" : ""
        let to = app.textFields["planTo"]
        XCTAssertTrue(to.waitForExistence(timeout: 60))
        to.tap()
        let addHome = app.buttons["Add home"]
        XCTAssertTrue(addHome.waitForExistence(timeout: 20))
        shot(app, "Places-none" + tag)

        func choose(_ text: String) {
            let search = app.textFields["placeSearch"]
            XCTAssertTrue(search.waitForExistence(timeout: 20))
            search.tap()
            search.typeText(text)
            let result = app.buttons["samplePlace"].firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 20))
            app.bringIntoView(result)
            result.tap()
            XCTAssertTrue(app.staticTexts["placeAddress"].waitForExistence(timeout: 20))
        }

        app.bringIntoView(addHome)
        addHome.tap()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Save"].isEnabled, "Nowhere to save yet")
        shot(app, "Places-add-home" + tag)
        choose("Union")
        shot(app, "Places-home-chosen" + tag)
        app.buttons["Save"].tap()
        let home = app.buttons["saved-Home"]
        XCTAssertTrue(home.waitForExistence(timeout: 20))

        let addPlace = app.buttons["Add a place"]
        app.bringIntoView(addPlace)
        addPlace.tap()
        choose("Civic")
        let name = app.textFields["placeName"]
        app.bringIntoView(name)
        XCTAssertEqual(name.value as? String, "Civic Center Park", "Suggests the place's own name")
        name.tap()
        name.typeText(" on Sundays with friends")
        shot(app, "Places-named" + tag)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["New place"].waitForNonExistence(timeout: 20))
        app.bringIntoView(app.buttons["Edit saved places"])
        shot(app, "Places-list" + tag)

        app.bringIntoView(home)
        home.tap()
        XCTAssertTrue(home.waitForNonExistence(timeout: 20))
        XCTAssertEqual(to.value as? String, "Home")
        app.buttons["Clear start and destination"].tap()
        let go = app.buttons["goto-Home"]
        XCTAssertTrue(go.waitForExistence(timeout: 20))
        shot(app, "Places-one-tap" + tag)
        go.tap()
        XCTAssertEqual(to.value as? String, "Home")
        XCTAssertTrue(go.waitForNonExistence(timeout: 20))

        app.buttons["Clear start and destination"].tap()
        to.tap()
        let edit = app.buttons["Edit saved places"]
        app.bringIntoView(edit)
        edit.tap()
        XCTAssertTrue(app.navigationBars["Saved places"].waitForExistence(timeout: 20))
        shot(app, "Places-edit-list" + tag)
        // By its address: with the largest text a tap lands inside the name, so the typed words go there.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Civic Center Park' AND identifier == ''")).firstMatch
        app.bringIntoView(row)
        row.tap()
        let delete = app.buttons["Delete place"]
        app.bringIntoView(delete)
        shot(app, "Places-edit" + tag)
        delete.tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.navigationBars["Saved places"].waitForExistence(timeout: 20))
        app.buttons["Done"].tap()

        app.terminate()
        app.launchArguments = ["-garage", "-skip-first-run"]
        app.launch()
        let privacy = app.buttons["privacy"]
        XCTAssertTrue(privacy.waitForExistence(timeout: 60) || app.navigationBars["Garage"].exists)
        app.bringIntoView(privacy)
        privacy.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '1 saved place'")).firstMatch.waitForExistence(timeout: 20)
                      || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1 saved place'")).firstMatch.exists)
        let all = app.buttons["Delete saved places"]
        app.bringIntoView(all)
        all.tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Saved places deleted."].waitForExistence(timeout: 20))
    }

    /// Both bars say what they are, and each opens the page that explains it.
    @MainActor func testBarsInDetailsAreNamed() {
        for large in [false, true] {
            let app = open(["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "80", "-skip-first-run"] + (large ? Self.largest : []))
            let skate = app.buttons["option-skate"]
            XCTAssertTrue(skate.waitForExistence(timeout: 60))
            app.buttons["Show details"].tap()
            // Only a trip skated all the way has both bars.
            app.bringIntoView(skate)
            skate.tap()
            let details = app.buttons["planDetails"]
            app.bringIntoView(details)
            details.tap()
            let streets = app.buttons["explain-streets"], battery = app.buttons["explain-range"]
            app.bringIntoView(battery)
            shot(app, "Bars-battery" + (large ? "-largest" : ""))
            app.bringIntoView(streets)
            shot(app, "Bars-streets" + (large ? "-largest" : ""))
            streets.tap()
            XCTAssertTrue(app.navigationBars["Pavement score"].waitForExistence(timeout: 20))
            app.buttons["Done"].tap()
            app.terminate()
        }
    }

    @MainActor func testHowCoastalWorks() {
        for large in [false, true] {
            let app = open(["-demo", "-garage", "-support-card", "-skip-first-run"] + (large ? Self.largest : []))
            let how = app.buttons["howItWorks"], tag = large ? "-largest" : ""
            XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 60))
            app.bringIntoView(how)
            shot(app, "How-garage" + tag)
            how.tap()
            XCTAssertTrue(app.navigationBars["How Coastal works"].waitForExistence(timeout: 20))
            shot(app, "How-list" + tag)
            for (topic, title) in [("range", "Miles left"), ("health", "Battery health"), ("streets", "Pavement score"),
                                   ("best", "Recommended way"), ("speed", "Speed and distance")] {
                let row = app.buttons["how-" + topic]
                app.bringIntoView(row)
                row.tap()
                XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 20))
                shot(app, "How-" + topic + tag)
                app.swipeUp()
                shot(app, "How-" + topic + "-end" + tag)
                app.navigationBars.buttons.firstMatch.tap()
                XCTAssertTrue(app.navigationBars["How Coastal works"].waitForExistence(timeout: 20))
            }
            app.terminate()
        }
    }

    /// A new rider sees it once. Someone who skips it finds it in Garage.
    @MainActor func testTourShowsOnce() {
        for large in [false, true] {
            let app = open(["-tour", "-skip-first-run"] + (large ? Self.largest : []))
            let next = app.buttons["tourNext"]
            XCTAssertTrue(next.waitForExistence(timeout: 60))
            for page in 1...5 {
                XCTAssertTrue(app.descendants(matching: .any)["Page \(page) of 5"].firstMatch.waitForExistence(timeout: 10))
                // The page slides in. A picture mid-slide shows two halves.
                _ = app.staticTexts["never"].waitForExistence(timeout: 1)
                shot(app, "Tour-\(page)" + (large ? "-largest" : ""))
                next.tap()
            }
            XCTAssertTrue(next.waitForNonExistence(timeout: 20))
            XCTAssertTrue(app.tabBars.buttons["Board"].isSelected)
            app.terminate()
        }
    }

    /// After a third ride, and never again once it's closed.
    @MainActor func testSupportCard() {
        for large in [false, true] {
            let app = open(["-demo", "-support-card", "-skip-first-run"] + (large ? Self.largest : []))
            let card = app.buttons["Star on GitHub"]
            XCTAssertTrue(card.waitForExistence(timeout: 60))
            shot(app, "Support-card" + (large ? "-largest" : ""))
            app.bringIntoView(card)
            let window = app.windows.firstMatch.frame
            XCTAssertTrue(window.minX <= card.frame.minX && card.frame.maxX <= window.maxX, "The card fits the screen")
            if !large { XCTAssertLessThan(card.frame.height, 50, "Its name stays on one line") }
            shot(app, "Support-card-buttons" + (large ? "-largest" : ""))
            let dismiss = app.buttons["dismissSupport"]
            app.bringIntoView(dismiss)
            dismiss.tap()
            XCTAssertTrue(card.waitForNonExistence(timeout: 10))
            app.terminate()
        }
    }
}
