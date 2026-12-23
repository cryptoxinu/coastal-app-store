import XCTest

/// The navigator chooser at Start and the follow screen, from fixtures: offline sample plans, a fake location
/// stream that skates the sample route, and silent speech. Nothing here needs a board or real GPS.
final class RouteFollowUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
    }

    private func label(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @MainActor
    func testStartAsksWhoNavigatesWithCoastalFirst() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "13:00", "-plan-battery", "100", "-trip-no-location"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let start = app.buttons["startTrip"]
        XCTAssertTrue(start.waitForExistence(timeout: 60))
        start.tap()

        let coast = app.buttons["followInCoastal"]
        XCTAssertTrue(coast.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Navigate with"].exists)
        XCTAssertTrue(coast.isSelected, "Follow in Coastal is the default")
        XCTAssertTrue(label(app, "Keeps this exact route.").exists)
        XCTAssertTrue(app.buttons["openInMaps"].exists)
        XCTAssertTrue(app.buttons["openInMaps"].label.contains("Open in Maps"))

        // Dismissed without a pick: no trip.
        let grabber = app.buttons["Sheet Grabber"]
        grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
        XCTAssertTrue(coast.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tripNext"].exists)

        start.tap()
        XCTAssertTrue(coast.waitForExistence(timeout: 20))
        coast.tap()
        XCTAssertTrue(app.buttons["tripNext"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["openInMaps"].exists, "One tap to hand the leg to Maps")
    }

    /// A real Plan trip: the skate card's one-tap start asks who navigates, then Coastal follows the turns of the route
    /// the plan picked, with no second route request. The fake stream skates that route.
    @MainActor
    func testAPlanTripFollowsThePickedRouteWithItsTurns() {
        let app = XCUIApplication()
        // The unknown pack arrives below reserve even from full. Use a known XR for the followable route.
        app.launchArguments = ["-plan", "-plan-sample", "-plan-xr", "-plan-clock", "12:00", "-plan-battery", "100", "-trip-replay"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["startTrip"].waitForExistence(timeout: 60))
        let details = app.buttons["Show details"]
        if details.waitForExistence(timeout: 5) { details.tap() }
        let skate = app.buttons["quick-skate"]
        for _ in 0..<6 where !(skate.exists && skate.isHittable) { app.swipeUp() }
        XCTAssertTrue(skate.label.hasPrefix("Start trip, Skating "), skate.label)
        skate.tap()
        let coast = app.buttons["followInCoastal"]
        XCTAssertTrue(coast.waitForExistence(timeout: 20))
        XCTAssertTrue(label(app, "Keeps this exact route.").exists)
        XCTAssertFalse(label(app, "No street directions").exists)
        XCTAssertTrue(label(app, "stops on your route").exists, "Maps gets stops from the plan's route")
        shot(app, "Navigator chooser")
        coast.tap()

        // The banner can appear before the replay's first fix. Wait for the turn in the same snapshot.
        let firstTurn = NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "turnBanner", "onto S 5th St")
        XCTAssertTrue(app.descendants(matching: .any).matching(firstTurn).firstMatch.waitForExistence(timeout: 40))
        XCTAssertFalse(label(app, "Street directions unavailable").exists)
        XCTAssertTrue(app.descendants(matching: .any)["Map of your route"].firstMatch.exists)
        shot(app, "Plan trip follow screen")
    }

    /// Too little battery rules the skate out. Its one-tap action opens Maps, so it never starts a ride.
    @MainActor
    func testARuledOutSkateOpensMapsRatherThanStartingARide() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "5"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["startTrip"].waitForExistence(timeout: 60) || app.buttons["openMaps"].exists)
        let details = app.buttons["Show details"]
        if details.waitForExistence(timeout: 5) { details.tap() }
        let skate = app.buttons["quick-skate"]
        for _ in 0..<6 where !(skate.exists && skate.isHittable) { app.swipeUp() }
        XCTAssertTrue(skate.label.hasPrefix("Open Apple Maps, cycling "), skate.label)
        XCTAssertFalse((skate.value as? String ?? "").isEmpty, "VoiceOver hears why it's ruled out")
    }

    @MainActor
    func testFollowScreenShowsTheNextTurnOnTheAcceptedRoute() {
        let app = XCUIApplication()
        app.launchArguments = ["-trip-sample", "-trip-replay"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let banner = app.descendants(matching: .any)["turnBanner"].firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 60))
        let turn = NSPredicate(format: "label CONTAINS %@", "Turn left onto Kent Ave")
        expectation(for: turn, evaluatedWith: banner)
        waitForExpectations(timeout: 15)
        XCTAssertTrue(app.descendants(matching: .any)["Map of your route"].firstMatch.exists)

        let mute = app.buttons["muteTurns"]
        XCTAssertEqual(mute.label, "Mute turns")
        mute.tap()
        XCTAssertEqual(mute.label, "Unmute turns")
        mute.tap()
        XCTAssertEqual(mute.label, "Mute turns")

        app.buttons["Turns"].tap()
        XCTAssertTrue(label(app, "Turn left onto Grand St").waitForExistence(timeout: 20))
        app.swipeDown(velocity: .fast)
        shot(app, "Follow screen")
    }

    /// Release20-Screens M6: the round buttons never cover MapKit's Legal link or Maps logo.
    @MainActor
    func testTheButtonsLeaveTheMapsLegalLinkUncovered() {
        let app = XCUIApplication()
        app.launchArguments = ["-trip-sample", "-trip-replay"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let mute = app.buttons["muteTurns"]
        XCTAssertTrue(mute.waitForExistence(timeout: 60))
        let legal = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Legal")).firstMatch
        XCTAssertTrue(legal.waitForExistence(timeout: 20), "MapKit shows its Legal link")
        for button in [mute, app.buttons["Turns"]] {
            XCTAssertFalse(button.frame.intersects(legal.frame), "\(button.label) covers Legal: \(button.frame) vs \(legal.frame)")
        }
        XCTAssertGreaterThan(mute.frame.minY, legal.frame.maxY, "MapKit moves its logo and link above the buttons")
    }

    /// Release20-Screens C1: with the map and turn banner up, the current step's buttons are on screen and work.
    @MainActor
    func testTheStepButtonsAreReachableWhileTheBannerShows() {
        let app = XCUIApplication()
        app.launchArguments = ["-trip-sample", "-trip-replay", "-trip-ride-fails"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let banner = app.descendants(matching: .any)["turnBanner"].firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 60))
        let skate = app.buttons["Start skating"]
        XCTAssertTrue(skate.waitForExistence(timeout: 20))
        XCTAssertTrue(skate.isHittable, "Start skating is on screen, not under the map")
        let next = app.buttons["tripNext"]
        XCTAssertTrue(next.isHittable)
        XCTAssertTrue(banner.exists)
        shot(app, "Follow screen with its step")
        skate.tap()
        XCTAssertTrue(next.isHittable)
        next.tap()
        XCTAssertTrue(label(app, "You’ve arrived").waitForExistence(timeout: 20), "The step button works")
    }

    /// S22: carrying on past the turn leaves the route, and Coastal finds a new one on its own. Nothing to tap.
    @MainActor
    func testOffRouteReroutesOnItsOwn() {
        let app = XCUIApplication()
        app.launchArguments = ["-trip-sample", "-trip-replay", "-trip-off-route"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        // Off route lasts as long as the reroute takes, half a second here, so the test waits for its result.
        XCTAssertTrue(label(app, "New route").waitForExistence(timeout: 90), "Rerouted without a tap")
        XCTAssertFalse(app.buttons["useNewRoute"].exists)
        XCTAssertFalse(app.buttons["keepRoute"].exists)
        shot(app, "Rerouted")
    }
}
