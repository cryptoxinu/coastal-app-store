import XCTest

final class CoastalUITests: XCTestCase {
    @MainActor
    func testDemoRecordAndRestore() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let demo = app.buttons["Try the demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 60))
        demo.tap()
        app.buttons["Start ride"].tap()
        app.buttons["Finish ride"].tap()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 20))
        // The result shows on Board, and opens the ride in one tap.
        let card = app.buttons["finishedRide"]
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        XCTAssertTrue(card.label.contains("% used"), card.label)
        card.tap()
        XCTAssertTrue(app.navigationBars["Ride"].waitForExistence(timeout: 20))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["dismissFinishedRide"].tap()
        XCTAssertFalse(card.waitForExistence(timeout: 1))
        app.tabBars.buttons["Rides"].tap()
        XCTAssertTrue(app.staticTexts["Ride history"].firstMatch.waitForExistence(timeout: 20))
        // One Export menu with both formats. Nothing is prepared before the rider picks one.
        let export = app.buttons["exportRides"]
        // On a slow machine one swipe can move the list only a little.
        for _ in 0..<6 where !export.exists || !export.isHittable { app.swipeUp() }
        XCTAssertTrue(export.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Prepare JSON export"].exists)
        export.tap()
        XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["JSON"].exists)
        app.buttons["JSON"].tap()
        // The share sheet opens over the tab bar. This half-height one has no Close button, so it is dragged away.
        XCTAssertTrue(app.buttons["CSV"].waitForNonExistence(timeout: 20), "The menu closes first")
        let garage = app.tabBars.buttons["Garage"]
        let covered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == false"), object: garage)
        XCTAssertEqual(XCTWaiter.wait(for: [covered], timeout: 60), .completed, "The share sheet opens")
        for _ in 0..<5 where !garage.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
            let clear = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: garage)
            _ = XCTWaiter.wait(for: [clear], timeout: 8)
        }
        garage.tap()
        XCTAssertTrue(app.buttons["Leave demo"].waitForExistence(timeout: 20))
        app.buttons["Leave demo"].tap()
        XCTAssertTrue(app.navigationBars["Garage"].exists)
        app.tabBars.buttons["Board"].tap()
        XCTAssertTrue(demo.waitForExistence(timeout: 20))
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 where !element.exists || !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    /// A full swipe can skip a row in the short list below the pinned preview.
    @MainActor
    private func revealRow(_ row: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.76))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for _ in 0..<8 where !row.exists || !row.isHittable {
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTAssertTrue(row.isHittable)
    }

    @MainActor
    private func addWheels(_ app: XCUIApplication, name: String, increments: Int = 0, smallerPulley: Bool = false) {
        let new = app.buttons["newSetup"]
        XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 20))
        reveal(new, in: app)
        new.tap()
        let field = app.textFields["Setup name"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        for _ in 0..<increments { app.steppers.firstMatch.buttons["Increment"].tap() }
        if smallerPulley { app.steppers.element(boundBy: 1).buttons["Decrement"].tap() }
        field.tap()
        field.typeText(name)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 20))
    }

    @MainActor
    func testWheelSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let art = app.buttons["boardArtwork"]
        XCTAssertTrue(art.waitForExistence(timeout: 60))
        XCTAssertEqual(art.label, "Stock · 80 mm · 56T")
        art.tap()
        addWheels(app, name: "Evening")
        app.buttons["stockSetup"].tap()
        XCTAssertTrue(app.buttons["stockSetup"].isSelected)
        let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Evening'")).firstMatch
        XCTAssertTrue(saved.exists)
        saved.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(art.waitForExistence(timeout: 20))
        XCTAssertEqual(art.label, "Evening · 80 mm · 56T")
    }
}

extension CoastalUITests {
    @MainActor
    func testBeamsIsOneTapFromTheDashboard() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let lights = app.descendants(matching: .any)["beamsToggle"].firstMatch
        XCTAssertTrue(lights.waitForExistence(timeout: 60))
        XCTAssertEqual(lights.value as? String, "On")
        XCTAssertLessThanOrEqual(lights.frame.maxY, app.buttons["Start ride"].frame.minY, "Beams must be visible without scrolling")
        lights.tap()
        XCTAssertTrue(shows(lights, "Off"))
        app.buttons["beamsSettings"].tap()
        // The dashboard's own Beams button is a switch too, and stays behind the sheet.
        let power = app.switches.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Beams", "beamsToggle")).firstMatch
        XCTAssertTrue(power.waitForExistence(timeout: 20))
        settle(power)
        XCTAssertEqual(power.value as? String, "0")
        XCTAssertTrue(power.isEnabled)
        // SwiftUI exposes the full form row as the switch. Hit its trailing thumb.
        power.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(shows(power, "1"))
        XCTAssertTrue(app.sliders["Brightness"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(shows(lights, "On"))
    }
}

extension CoastalUITests {
    @MainActor
    func testDeckFlipsWithoutConnecting() {
        let app = XCUIApplication()
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let art = app.buttons["boardArtwork"]
        XCTAssertTrue(art.waitForExistence(timeout: 60))
        art.tap()
        let deck = app.buttons["Flip board"]
        XCTAssertTrue(deck.waitForExistence(timeout: 20))
        XCTAssertTrue(side(deck, "Top"))
        deck.tap()
        XCTAssertTrue(side(deck, "Underside"))
        deck.tap()
        XCTAssertTrue(side(deck, "Top"))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Connect"].waitForExistence(timeout: 20))
    }

    /// Waits for a sheet to stop sliding. A tap while it moves lands beside the control.
    @MainActor
    private func settle(_ element: XCUIElement) {
        var last = CGRect.null
        for _ in 0..<20 {
            if element.isHittable, element.frame == last { return }
            last = element.frame
            RunLoop.current.run(until: .now + 0.25)
        }
    }

    @MainActor
    private func shows(_ element: XCUIElement, _ value: String) -> Bool {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        return XCTWaiter.wait(for: [shown], timeout: 4) == .completed
    }

    @MainActor
    private func side(_ deck: XCUIElement, _ name: String) -> Bool {
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", name), object: deck)
        return XCTWaiter.wait(for: [shown], timeout: 4) == .completed
    }
}

extension CoastalUITests {
    /// Screens H3: Battery & range shows the range Coastal's fit has kept, never "Battery health", and the Battery log
    /// says what Coastal can't read rather than contradicting it.
    @MainActor
    func testBatteryScreensNeverClaimBatteryHealth() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-garage"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["yourBoard"].waitForExistence(timeout: 60))
        app.buttons["yourBoard"].tap()
        XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 15))
        let battery = app.buttons["Battery & range"]
        reveal(battery, in: app)
        battery.tap()
        XCTAssertTrue(app.staticTexts["Left now"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Battery health"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        let log = app.buttons["Battery log"]
        for _ in 0..<6 where !(log.exists && log.isHittable) { app.swipeUp() }
        log.tap()
        XCTAssertTrue(app.staticTexts["Coastal can’t read cell voltages. Enter them from another tool."].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Coastal can’t measure battery health."].exists)
    }

    /// Rides L2: Garage's readings name the controller's count as Board does.
    @MainActor
    func testGarageReadingsSayStockOdometer() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-garage"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 60))
        let readings = app.buttons["Readings"]
        for _ in 0..<8 where !(readings.exists && readings.isHittable) { app.swipeUp() }
        readings.tap()
        XCTAssertTrue(app.staticTexts["Stock odometer"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Odometer"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        let mileage = app.buttons["Odometer & trip"]
        for _ in 0..<8 where !(mileage.exists && mileage.isHittable) { app.swipeDown() }
        mileage.tap()
        XCTAssertTrue(app.staticTexts["controllerTotal"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Stock odometer"].exists || app.staticTexts["Last reading"].exists)
        XCTAssertFalse(app.staticTexts["Odometer"].exists)
    }

    /// Screens M4 and M5: the starting range is set where range is shown, with one name for the reserve, and the
    /// Wheels screen no longer has a second "first estimate".
    @MainActor
    func testRangeSetupLivesOnBatteryAndRange() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-fresh-demo", "-garage"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["yourBoard"].waitForExistence(timeout: 60))
        app.buttons["yourBoard"].tap()
        XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 15))
        let battery = app.buttons["Battery & range"]
        reveal(battery, in: app)
        battery.tap()
        XCTAssertTrue(app.staticTexts["Left now"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(labelled(app, "Coastal learns from your rides.").exists)
        XCTAssertFalse(labelled(app, "Calibration").exists)
        let starting = labelled(app, "Starting range")
        for _ in 0..<4 where !(starting.exists && starting.isHittable) { app.swipeUp() }
        XCTAssertTrue(starting.exists)
        XCTAssertTrue(labelled(app, "Used until Coastal learns from your rides.").exists)
        XCTAssertTrue(labelled(app, "Reserve, ").exists)
        XCTAssertFalse(labelled(app, "Low-battery level").exists)
        XCTAssertTrue(labelled(app, "Learned from").exists)
        attach(app, "Battery and range")
    }

    @MainActor
    func testEfficiencyUsesSimulatedRides() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-garage"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["yourBoard"].waitForExistence(timeout: 60))
        app.buttons["yourBoard"].tap()
        XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 20))
        let battery = app.buttons["Battery & range"]
        reveal(battery, in: app)
        battery.tap()
        XCTAssertTrue(app.staticTexts["Latest ride"].firstMatch.waitForExistence(timeout: 20))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Battery"
        capture.lifetime = .keepAlways
        add(capture)
    }
}

extension CoastalUITests {
    @MainActor
    func testDetectedModesRequireConfirmation() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo-model", "4"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let dashboard = app.buttons["Ride mode, Expert, 3 of 5"]
        XCTAssertTrue(dashboard.waitForExistence(timeout: 60))
        dashboard.tap()
        let pro = app.buttons["Pro, mode 4"]
        XCTAssertTrue(pro.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Hyper, mode 5"].exists)
        let expert = app.buttons["Expert, mode 3"]
        XCTAssertTrue(expert.isSelected, "Selected is a trait, not part of the label")
        XCTAssertFalse(pro.isSelected)
        // VoiceOver reads the range, which is why the sheet exists.
        XCTAssertTrue((pro.value as? String)?.hasSuffix("range") == true, String(describing: pro.value))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Modes"
        capture.lifetime = .keepAlways
        add(capture)
        pro.tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(expert.isSelected)
        pro.tap()
        app.alerts.buttons["Switch"].tap()
        XCTAssertTrue(pro.wait(for: \.isSelected, toEqual: true, timeout: 4))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Ride mode, Pro, 4 of 5"].waitForExistence(timeout: 20))
    }
}

extension CoastalUITests {
    @MainActor
    func testWheelArtworkAndRemote() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let art = app.buttons["boardArtwork"]
        XCTAssertTrue(art.waitForExistence(timeout: 60))
        art.tap()
        let camo = app.buttons["Orange camo"]
        XCTAssertTrue(camo.waitForExistence(timeout: 20))
        camo.tap()
        let flip = app.buttons["Flip board"]
        XCTAssertTrue(side(flip, "Underside"))
        addWheels(app, name: "Day", increments: 1)
        XCTAssertTrue((flip.value as? String)?.contains("81 mm · 56T") == true)
        attach(app, "Wheels")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(art.waitForExistence(timeout: 20))
        XCTAssertEqual(art.label, "Day · 81 mm · 56T")
        app.tabBars.buttons["Garage"].tap()
        XCTAssertTrue(app.buttons["Odometer & trip"].waitForExistence(timeout: 20))
        let remote = app.buttons["Remote"]
        reveal(remote, in: app)
        remote.tap()
        XCTAssertTrue(app.staticTexts["Coastal can’t check this for you."].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["No remote signal seen"].firstMatch.exists)
        attach(app, "Remote")
    }
}

extension CoastalUITests {
    @MainActor
    func testCustomSetupIsNamedAndReturnsToStock() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let art = app.buttons["boardArtwork"]
        XCTAssertTrue(art.waitForExistence(timeout: 60))
        app.buttons["boardTitle"].tap()
        addWheels(app, name: "Weekend", increments: 5, smallerPulley: true)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(art.waitForExistence(timeout: 20))
        XCTAssertEqual(art.label, "Weekend · 85 mm · 55T")
        attach(app, "Custom")
        art.tap()
        app.buttons["stockSetup"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(art.waitForExistence(timeout: 20))
        XCTAssertEqual(art.label, "Stock · 80 mm · 56T")
    }

    @MainActor
    func testDemoModelShowsThatBoardsStockSetupAndModes() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo-model", "5"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["boardTitle"].waitForExistence(timeout: 60))
        XCTAssertEqual(app.buttons["boardTitle"].label, "Boosted Mini S")
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Stock · 80 mm · 56T")).firstMatch.exists)
        XCTAssertTrue(app.buttons["Ride mode, Expert, 3 of 3"].exists)
        app.tabBars.buttons["Garage"].tap()
        app.buttons["yourBoard"].tap()
        let model = app.buttons["boardModel"].firstMatch
        reveal(model, in: app)
        XCTAssertTrue(model.label.contains("Boosted Mini S"), model.label)
        XCTAssertTrue(model.label.contains("Detected"), model.label)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Garage Mini S"
        capture.lifetime = .keepAlways
        add(capture)
    }
}

extension CoastalUITests {
    @MainActor
    func testTripOriginLeavesControllerMileageAlone() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let link = app.buttons["openMileage"]
        XCTAssertTrue(link.waitForExistence(timeout: 60))
        link.tap()
        let value = app.staticTexts["controllerTotal"]
        XCTAssertTrue(value.waitForExistence(timeout: 20))
        let total = value.label
        XCTAssertTrue(total.contains("mi"))
        app.buttons["Start trip"].tap()
        // No trip yet, so the dialog starts one rather than "resetting".
        XCTAssertTrue(app.staticTexts["Start trip?"].waitForExistence(timeout: 20))
        app.buttons["Start"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Reset trip"].waitForExistence(timeout: 20))
        XCTAssertEqual(value.label, total)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Mileage"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testBoardShowsOneEstimateAndBatteryDetailsIncludeRatedRange() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let range = app.buttons["openRange"]
        XCTAssertTrue(range.waitForExistence(timeout: 60))
        XCTAssertTrue(range.label.contains("Range"))
        let value = range.value as? String ?? ""
        XCTAssertTrue(value.contains("percent") && value.contains("left") && value.contains("reserve"), value)
        XCTAssertFalse(value.contains("rated"))
        XCTAssertFalse(app.buttons["liveSpeed"].exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Range"
        capture.lifetime = .keepAlways
        add(capture)
        range.tap()
        XCTAssertTrue(app.staticTexts["Left now"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Boosted’s figure for this charge"].exists)
        XCTAssertTrue(app.staticTexts["On a full charge"].exists)
        XCTAssertFalse(labelled(app, "Starting range").exists, "The demo has learned from rides")
    }

    @MainActor
    func testBeamsBrightnessStartupAndBrake() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let lights = app.buttons["beamsSettings"]
        XCTAssertTrue(lights.waitForExistence(timeout: 60))
        lights.tap()
        let half = app.buttons["Set brightness to 50 percent"].firstMatch
        XCTAssertTrue(half.waitForExistence(timeout: 15))
        // The sheet grows as it opens, so its first frames read small. Reading a frame can take seconds on a slow Mac.
        let tall = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in half.frame.height >= 43.5 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [tall], timeout: 30), .completed, "\(half.frame)")
        let slider = app.sliders["Brightness"]
        slider.adjust(toNormalizedSliderPosition: 0.3)
        let level = Int((slider.value as? String ?? "").replacingOccurrences(of: "%", with: "")) ?? -1
        // A slow Mac can let go of the slider early, so any step below the demo's 80% will do.
        XCTAssertTrue((10...75).contains(level) && level.isMultiple(of: 5), "\(level)")
        half.tap()
        XCTAssertEqual(slider.value as? String, "50%")
        for (name, expected) in [("Lights at startup", "1"), ("Blink when braking", "0")] {
            let toggle = app.switches[name].firstMatch
            XCTAssertTrue(toggle.exists)
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            XCTAssertEqual(toggle.value as? String, expected)
        }
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Beams"
        capture.lifetime = .keepAlways
        add(capture)
    }
}

extension CoastalUITests {
    @MainActor
    func testPairingGuideCanBeReadAndCancelledOffline() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let guide = app.buttons["How to pair"]
        XCTAssertTrue(guide.waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["Connect your board"].exists)
        guide.tap()
        XCTAssertTrue(text(app, "power button 5 times").waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["guideConnect"].exists)
        XCTAssertFalse(text(app, "Forget this device").exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Pairing"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["Close"].tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["guideConnect"].exists)
        app.buttons["Try the demo"].tap()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 20))
    }

    @MainActor
    private func text(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }
}

#if targetEnvironment(simulator)
extension CoastalUITests {
    @MainActor
    func testConnectScansDirectlyAndReportsUnavailableBluetooth() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let connect = app.buttons["Connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 60))
        connect.tap()
        // The simulator has no Bluetooth, so the scan ends with the reason instead of a spinner.
        XCTAssertTrue(app.staticTexts["Bluetooth unavailable"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["connectBoard"].exists)
        XCTAssertFalse(app.buttons["Cancel"].exists)
    }
}
#endif

extension CoastalUITests {
    @MainActor
    func testDashboardShowsTheChosenSideAndName() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-garage"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let customize = app.buttons["yourBoard"]
        XCTAssertTrue(customize.waitForExistence(timeout: 60))
        customize.tap()
        let side = app.switches["Show underside first"].firstMatch
        XCTAssertTrue(side.waitForExistence(timeout: 20))
        side.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        let name = app.textFields["Name"]
        revealRow(name, in: app)
        name.tap()
        name.typeText("Midnight\n")
        app.tabBars.buttons["Board"].tap()
        XCTAssertTrue(app.buttons["boardTitle"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.buttons["boardTitle"].label, "Midnight")
        XCTAssertTrue(self.side(app.buttons["boardArtwork"], "Underside"))
        XCTAssertTrue(app.buttons["Start ride"].exists)
    }
}

#if targetEnvironment(simulator)
extension CoastalUITests {
    @MainActor
    func testConnectEndsScanAndSurfacesUnavailableBoard() {
        let app = XCUIApplication()
        app.launchArguments = ["-expired-board"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let connect = app.buttons["connectBoard"]
        XCTAssertTrue(connect.waitForExistence(timeout: 60))
        XCTAssertEqual(connect.label, "Connect to Demo board")
        XCTAssertTrue(app.staticTexts["Choose your board"].exists)
        connect.tap()
        XCTAssertTrue(app.buttons["Try Again"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Board not found"].exists)
        XCTAssertTrue(app.staticTexts["Turn it on and move closer."].exists)
        XCTAssertFalse(app.staticTexts["Connect your board"].exists)
        XCTAssertFalse(app.staticTexts["Choose your board"].exists)
        XCTAssertFalse(connect.exists)
    }
}
#endif

extension CoastalUITests {
    @MainActor
    func testRideDeletionRequiresConfirmation() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-rides"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let rows = app.buttons.matching(identifier: "rideRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60))
        XCTAssertEqual(rows.count, 3)
        rows.firstMatch.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        let confirm = app.buttons["Delete ride"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        if app.buttons["Cancel"].exists {
            app.buttons["Cancel"].tap()
        } else {
            // iOS can anchor the popover over the navigation bar. Dismiss in the chart margin.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.43)).tap()
        }
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: confirm)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 4), .completed)
        XCTAssertEqual(rows.count, 3)
        rows.firstMatch.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        confirm.tap()
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                                              object: rows.element(boundBy: 2))
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 4), .completed)
        XCTAssertEqual(rows.count, 2)
    }
}

extension CoastalUITests {
    @MainActor
    func testUnlistedBoardShowsReadingsAndNoUnlock() {
        let app = XCUIApplication()
        app.launchArguments = ["-read-only-board"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let tile = app.descendants(matching: .any)["beamsToggle"].firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 60))
        XCTAssertEqual(tile.value as? String, "On")
        tile.tap()
        XCTAssertTrue(app.navigationBars["Beams"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Not tested on this board yet."].firstMatch.exists)
        XCTAssertFalse(app.buttons["Unlock"].exists)
        XCTAssertFalse(app.sliders["Brightness"].exists)
        app.buttons["Done"].tap()
        app.buttons["rideMode"].tap()
        XCTAssertTrue(app.staticTexts["Not tested on this board yet. Use the remote."].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Unlock"].exists)
    }

    @MainActor
    func testFirstLinkOffersOneUnlockAndChangesNothing() {
        let app = XCUIApplication()
        app.launchArguments = ["-read-only-board", "-listed-fixture", "-skip-first-run"]
        app.launch()
        let lights = app.descendants(matching: .any)["beamsToggle"].firstMatch
        XCTAssertTrue(lights.waitForExistence(timeout: 60))
        XCTAssertEqual(lights.value as? String, "On")
        lights.tap()
        XCTAssertTrue(app.alerts["Unlock controls?"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.alerts.buttons["Unlock"].exists)
        app.alerts.buttons["Cancel"].tap()
        // On a slow machine the simulated reading can expire here and show a dash. It must never read Off.
        XCTAssertNotEqual(lights.value as? String, "Off")
        app.buttons["beamsSettings"].tap()
        // The power switch gives way to a dash once the simulated reading expires, and the tile behind has the same name.
        let startup = app.switches["Lights at startup"].firstMatch
        XCTAssertTrue(startup.waitForExistence(timeout: 20))
        XCTAssertFalse(startup.isEnabled)
        XCTAssertTrue(app.buttons["Unlock"].exists)
    }

    /// Separate from the Beams test because the simulated readings are never renewed.
    @MainActor
    func testFirstLinkKeepsModesLocked() {
        let app = XCUIApplication()
        app.launchArguments = ["-read-only-board", "-listed-fixture", "-skip-first-run"]
        app.launch()
        let modes = app.buttons["rideMode"]
        XCTAssertTrue(modes.waitForExistence(timeout: 60))
        modes.tap()
        XCTAssertTrue(app.buttons["Unlock"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Eco, mode 2"].isEnabled)
        app.buttons["Done"].tap()
    }

    @MainActor
    func testChangedBoardIsReviewedOnceAndStaysLocked() {
        let app = XCUIApplication()
        app.launchArguments = ["-changed-board", "-listed-fixture", "-skip-first-run"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Board changed"].firstMatch.waitForExistence(timeout: 60))
        app.buttons["Review"].tap()
        XCTAssertTrue(app.staticTexts["Mode count"].waitForExistence(timeout: 20))
        app.buttons["Use new details"].tap()
        let lights = app.descendants(matching: .any)["beamsToggle"].firstMatch
        XCTAssertTrue(lights.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Review"].exists)
        lights.tap()
        XCTAssertTrue(app.alerts["Unlock controls?"].waitForExistence(timeout: 20))
        app.alerts.buttons["Cancel"].tap()
    }
}

extension CoastalUITests {
    @MainActor
    func testAQuickTripHomeKeepsTheBoardConnected() {
        let app = XCUIApplication()
        app.launchArguments = ["-read-only-board"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let connected = app.buttons["Connected"]
        XCTAssertTrue(connected.waitForExistence(timeout: 60))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(connected.waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["statusTitle"].exists)
        XCTAssertTrue(app.buttons["Start ride"].exists)
    }
}

extension CoastalUITests {
    @MainActor
    func testReturningBoardIsFoundWithoutATap() {
        let app = XCUIApplication()
        app.launchArguments = ["-remembered-board"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        // The name follows the model an earlier run detected, if any.
        let looking = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Looking for Boosted ", "…"))
        XCTAssertTrue(looking.firstMatch.waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["Turn it on and keep it nearby."].exists)
        XCTAssertTrue(app.buttons["Scan"].exists)
        XCTAssertTrue(app.buttons["How to pair"].exists)
        XCTAssertFalse(app.buttons["Connect"].exists)
        XCTAssertFalse(app.buttons["Pair Again"].exists)
        app.tabBars.buttons["Garage"].tap()
        let auto = app.switches["Connect automatically"].firstMatch
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 20))
        revealRow(auto, in: app)
        XCTAssertEqual(auto.value as? String, "1")
    }

    @MainActor
    func testWatchEditorFromGarage() {
        let app = XCUIApplication()
        app.launchArguments = ["-garage", "-health-fixture"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let watch = app.buttons["Apple Watch"].firstMatch
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 60))
        reveal(watch, in: app)
        watch.tap()
        XCTAssertTrue(app.navigationBars["Apple Watch"].waitForExistence(timeout: 15))
        let auto = app.switches["watchAutoStart"].firstMatch
        revealRow(auto, in: app)
        if auto.frame.maxY > app.tabBars.firstMatch.frame.minY {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(auto.isHittable)
        // A run that stopped early can leave this on, so compare with what it was.
        let wasOn = auto.value as? String
        auto.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", wasOn == "0" ? "1" : "0"), object: auto)
        wait(for: [changed], timeout: 15)
        XCTAssertNotEqual(auto.value as? String, wasOn)
        // Styling sits behind one Customize row; the essentials stay on the first screen.
        XCTAssertFalse(app.switches["Show icons"].exists)
        let customize = app.buttons["watchCustomize"].firstMatch
        for _ in 0..<3 where !customize.isHittable { app.swipeUp() }
        customize.tap()
        XCTAssertTrue(app.navigationBars["Customize"].waitForExistence(timeout: 15))
        let icons = app.switches["Show icons"].firstMatch
        for _ in 0..<4 where !icons.isHittable { app.swipeUp() }
        XCTAssertTrue(icons.waitForExistence(timeout: 15))
        let previous = icons.value as? String
        icons.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertNotEqual(icons.value as? String, previous)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let reset = app.buttons["Reset watch settings"].firstMatch
        for _ in 0..<3 where !reset.isHittable { app.swipeUp() }
        reset.tap()
        customize.tap()
        XCTAssertTrue(icons.waitForExistence(timeout: 15))
        XCTAssertEqual(icons.value as? String, previous, "Reset restores the styling too")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.swipeDown()
        app.swipeDown()
        let pages = app.buttons["watchPages"].firstMatch
        for _ in 0..<3 where !pages.isHittable { app.swipeDown() }
        pages.tap()
        XCTAssertTrue(app.navigationBars["Watch pages"].waitForExistence(timeout: 15))
        let gpsRow = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "iPhone GPS"))
        XCTAssertTrue(gpsRow.firstMatch.waitForExistence(timeout: 15))
    }
}

extension CoastalUITests {
    @MainActor
    func testSwipeSpeedSourcesAndReturn() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 60))
        app.buttons["Start ride"].tap()
        let speed = app.buttons["liveSpeed"]
        XCTAssertTrue(speed.waitForExistence(timeout: 20))
        speed.tap()
        let sources = app.segmentedControls.firstMatch.buttons
        let board = sources["Board"]
        let gps = sources["iPhone GPS"]
        XCTAssertTrue(board.waitForExistence(timeout: 20))
        XCTAssertTrue(board.isSelected)
        let page = app.staticTexts["boardReadout"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20))
        let before = XCTAttachment(screenshot: app.screenshot())
        before.name = "Board speed"
        before.lifetime = .keepAlways
        add(before)
        page.swipeLeft()
        XCTAssertTrue(gps.wait(for: \.isSelected, toEqual: true, timeout: 4))
        XCTAssertTrue(app.staticTexts["gpsReadout"].firstMatch.exists)
        let after = XCTAttachment(screenshot: app.screenshot())
        after.name = "GPS speed"
        after.lifetime = .keepAlways
        add(after)
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .textClipped]) { issue in
            print("Speed accessibility issue", issue.element?.debugDescription ?? "No matching element", issue.detailedDescription)
            return false
        }
        board.tap()
        XCTAssertTrue(board.wait(for: \.isSelected, toEqual: true, timeout: 4))
        app.buttons["Done"].tap()
        XCTAssertTrue(speed.waitForExistence(timeout: 20))
    }
}

extension CoastalUITests {
    @MainActor
    func testPairAgainShowsHowToForgetTheOldPairing() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-lost-pairing"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let pair = app.buttons["Pair Again"]
        XCTAssertTrue(pair.waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["The board forgot this iPhone."].exists)
        XCTAssertFalse(app.buttons["Connect"].exists)
        pair.tap()
        XCTAssertTrue(text(app, "power button 5 times").waitForExistence(timeout: 20))
        XCTAssertTrue(text(app, "Forget this device").exists)
        XCTAssertTrue(app.buttons["guideConnect"].exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Pair again"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["Close"].tap()
        XCTAssertTrue(pair.waitForExistence(timeout: 20))
    }

    func testPlanTabStartsEmptyAndAcceptsABatteryLevel() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["Your range"].exists || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Your range'")).firstMatch.exists)
        app.buttons["planBattery"].tap()
        XCTAssertTrue(app.sliders["Battery"].waitForExistence(timeout: 20))
        app.sliders["Battery"].adjust(toNormalizedSliderPosition: 0.5)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '%'")).firstMatch.waitForExistence(timeout: 20))
        add(XCTAttachment(screenshot: app.screenshot()))
    }
}

extension CoastalUITests {
    /// `-plan-sample` uses fixed routes and weather, so this makes no network requests.
    @MainActor
    func testPlanCardShowsRoadQualityBarAndScore() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-battery", "80"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let quality = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Pavement: '")).firstMatch
        XCTAssertTrue(quality.waitForExistence(timeout: 60))
        XCTAssertTrue(quality.label.contains("% "), quality.label)
        XCTAssertTrue(app.staticTexts["planRidingNotice"].label.contains("You decide where to ride."))
        let promise = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'safe'")).firstMatch
        XCTAssertFalse(promise.exists, "Plan should report measured traffic only")
        XCTAssertTrue(["Great", "Good", "Fair", "Rough"].contains { quality.label.contains($0) }, quality.label)
        XCTAssertFalse(app.descendants(matching: .any)["weatherWarning"].exists, "The sample is dry")
        attach(app, "Plan card with road quality")
        showDetails(app)
        XCTAssertTrue(quality.waitForExistence(timeout: 20))
        attach(app, "Trip detail with street mix")
    }

    /// Review S1: at the largest text size the road quality row stacks, so Go stays on screen.
    @MainActor
    func testPlanFitsTheScreenAtTheLargestTextSize() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "04:30", "-plan-battery", "80",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let quality = app.descendants(matching: .any)["roadQuality"].firstMatch
        XCTAssertTrue(quality.waitForExistence(timeout: 60))
        let screen = settledScreen(app)
        // The main action is Go for a skate plan and Start for a mixed trip. Check whichever is showing: this test
        // is about layout. A first match can be a copy off screen, so take the lowest one that is on it.
        let actions = app.buttons.matching(NSPredicate(format: "identifier == 'openMaps' OR identifier == 'startTrip'"))
            .allElementsBoundByIndex.filter(\.exists)
        let onScreen = actions.filter { $0.frame.minY < screen.maxY && $0.frame.maxY > screen.minY }
        guard let go = onScreen.max(by: { $0.frame.minY < $1.frame.minY }) ?? actions.first else {
            return XCTFail("Plan shows neither Go nor Start")
        }
        XCTAssertLessThanOrEqual(go.frame.maxX, screen.maxX + 1, "The main action is cut off: \(go.frame) in \(screen)")
        XCTAssertTrue(go.isHittable, "The main action should be visible without scrolling: \(go.frame) in \(screen)")
        XCTAssertLessThanOrEqual(quality.frame.maxX, screen.maxX + 1, "\(quality.frame)")
        attach(app, "Plan at AX5")

        // At noon the sample has a skate, the L and the M15-SBS bus, then a skate: the longest icon strip.
        // It wraps rather than widening the card.
        app.terminate()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "80",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(quality.waitForExistence(timeout: 60))
        // A card whose id names two rides, "line:from:to" each, whatever the lines are called.
        let twoRides = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "option-(skate|walk)/[^/]+:[^/]+:[^/]+/[^/]+:[^/]+:[^/]+.*")).firstMatch
        for _ in 0..<24 where !(twoRides.exists && twoRides.isHittable) { nudge(app) }
        XCTAssertTrue(twoRides.exists, "The sample has a trip with a change")
        XCTAssertLessThanOrEqual(twoRides.frame.maxX, screen.maxX + 1, "A multi-leg card runs off the screen: \(twoRides.frame) in \(screen)")
        attach(app, "Multi-leg card at AX5")
    }

    @MainActor
    func testOfflineOutsideAPackKeepsRetryAndMaps() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-berlin", "-plan-offline"]
        app.launch()
        let retry = app.buttons["retryStreetRoutes"]
        XCTAssertTrue(retry.waitForExistence(timeout: 60))
        XCTAssertTrue(labelled(app, "Can’t reach Apple Maps").exists)
        XCTAssertTrue(app.buttons["openMaps"].exists)
        retry.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["option-apple"].exists)
    }

    @MainActor
    func testRainyPlanShowsTheWarningBanner() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-rain", "-plan-battery", "80"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let banner = app.descendants(matching: .any)["weatherWarning"]
        XCTAssertTrue(banner.waitForExistence(timeout: 60))
        XCTAssertTrue(banner.label.hasPrefix("Rain now."), banner.label)
        XCTAssertTrue(banner.label.hasSuffix(" recommended.") || banner.label.hasSuffix(" min of skating.") || banner.label.hasSuffix("Skate with care."), banner.label)
        XCTAssertTrue(labelled(app, "out of the rain.").exists || labelled(app, "Less skating in the rain.").exists,
                      "Under the banner, the hero says why rather than repeating it")
        // Screens L6: the banner already says rain, so the conditions line doesn't.
        let conditions = app.descendants(matching: .any)["planConditions"].firstMatch
        XCTAssertTrue(conditions.exists)
        XCTAssertFalse(conditions.label.contains("Rain"), conditions.label)
        // This way may have no skating in it, so the headline can be gone. The full notice never is.
        XCTAssertTrue(labelled(app, "New York City says electric skateboards aren't legal to ride here.").exists)
        attach(app, "Rain warning")
        let start = app.buttons["startTrip"].firstMatch
        XCTAssertLessThanOrEqual(start.frame.maxY, app.tabBars.firstMatch.frame.minY, "Start must show under both warnings without scrolling")
    }

    /// Scrolls the plan up by about a quarter of the screen.
    private func nudge(_ app: XCUIApplication) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
    }

    /// The window's frame once the launch zoom is over. Frames read during it are scaled, so this waits until the
    /// window sits at the origin and stays put.
    private func settledScreen(_ app: XCUIApplication) -> CGRect {
        let window = app.windows.firstMatch
        var screen = CGRect.null
        let settled = expectation(for: NSPredicate { _, _ in
            let now = window.frame
            defer { screen = now }
            return now.origin == .zero && now.width > 0 && now == screen
        }, evaluatedWith: window)
        // The first plan on a fresh simulator can keep it busy for a minute.
        wait(for: [settled], timeout: 60)
        return screen
    }

    private func labelled(_ app: XCUIApplication, _ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    /// Opens the sheet all the way, unless it already is. A re-plan (S21: the timetable finishing loading) redraws the
    /// handle, so a tap that landed during it is tried again.
    private func showDetails(_ app: XCUIApplication) {
        let details = app.buttons["Show details"], map = app.buttons["Show map"]
        for _ in 0..<3 where !map.exists {
            if details.waitForExistence(timeout: 5) { details.tap() }
            _ = map.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(map.exists, "The sheet opens")
    }

    /// Every way stays on the list with its own line: the calmer skate, Apple's quicker one, and transit.
    /// Each card can be chosen, and each has a one-tap start beside it.
    @MainActor
    func testPlanShowsEveryWayWithTagsAndReasons() {
        let app = XCUIApplication()
        // A full battery, the same on every run.
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "100"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        // VoiceOver reads a card's tag first.
        let recommended = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'option-' AND label BEGINSWITH 'Recommended'")).firstMatch
        XCTAssertTrue(recommended.waitForExistence(timeout: 60))
        showDetails(app)
        let other = app.buttons["option-skate/alternate"]
        for _ in 0..<6 where !(other.exists && other.isHittable) { app.swipeUp() }
        XCTAssertTrue(other.isHittable, "Both skate routes are offered, whichever the battery favours")
        XCTAssertTrue(labelled(app, "Skate, fastest").exists)
        XCTAssertTrue(labelled(app, "Skate, protected lanes").exists)
        XCTAssertTrue(other.label.contains("recommended") || other.label.hasPrefix("Recommended"), other.label)
        for card in app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'option-'")).allElementsBoundByIndex {
            XCTAssertFalse(card.label.contains("Faster route") || card.label.contains("Busier route"), card.label)
            XCTAssertFalse(card.label.contains("quicker") && card.label.contains("slower"), card.label)
        }
        XCTAssertTrue(other.label.contains("Traffic"), other.label)
        XCTAssertTrue(labelled(app, "Traffic: mostly protected lanes").exists, "The route names the measured protection")
        // A route ruled out by the battery opens Maps instead, so it can't start a ride, and says why.
        for id in ["skate", "skate/alternate"] {
            let quick = app.buttons["quick-" + id]
            let ruledOut = !(quick.value as? String ?? "").isEmpty
            XCTAssertTrue(quick.label.hasPrefix(ruledOut ? "Open Apple Maps, cycling " : "Start trip, Skating "), quick.label)
        }
        let starts = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'quick-'"))
        XCTAssertGreaterThanOrEqual(starts.count, 3)
        XCTAssertEqual(Set(starts.allElementsBoundByIndex.map(\.label)).count, starts.count, "Each one-tap start has its own name")
        attach(app, "Plan with every way")
        other.tap()
        XCTAssertTrue(other.isSelected, "One tap chooses the other route")
        attach(app, "Other route chosen")
    }

    /// Screens H2: leaving for Apple Maps is named so, never "Go", and every card's one-tap action says where it goes.
    @MainActor
    func testPlanNamesEveryHandoffToMaps() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "5"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let skate = app.buttons["option-skate"]
        XCTAssertTrue(skate.waitForExistence(timeout: 60))
        showDetails(app)
        for _ in 0..<6 where !(skate.exists && skate.isHittable) { app.swipeUp() }
        skate.tap()
        let open = app.buttons["openMaps"]
        XCTAssertTrue(open.waitForExistence(timeout: 20), "A ruled-out skate opens Maps")
        XCTAssertTrue(open.label.hasPrefix("Open Apple Maps, cycling "), open.label)
        XCTAssertFalse(app.buttons["Go"].exists)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Directions in Apple Maps'")).count, 0)
        for quick in app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'quick-'")).allElementsBoundByIndex {
            XCTAssertTrue(quick.label.hasPrefix("Start trip, ") || quick.label.hasPrefix("Open Apple Maps, "), quick.label)
        }
        attach(app, "Ruled-out skate opens Maps")
    }

    /// Apple's transit card is always offered beside Coastal's transit, says
    /// what the tap does, opens Maps with no chooser, and says so inline when Maps doesn't open.
    /// `-plan-maps-fails` stands in a Maps that refuses, so the test stays in Coastal.
    @MainActor
    func testAppleTransitCardOpensMapsAndSaysWhenItCannot() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "80", "-plan-maps-fails"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let card = app.buttons["option-apple"]
        XCTAssertTrue(card.waitForExistence(timeout: 60), "Shown even though Coastal's own transit is quicker")
        XCTAssertFalse(card.label.hasPrefix("Recommended"), card.label)
        XCTAssertTrue(card.label.contains("Opens in Apple Maps"), card.label)
        XCTAssertTrue(card.label.contains("Arrive "), card.label)
        showDetails(app)
        for _ in 0..<6 where !(card.exists && card.isHittable) { app.swipeUp() }
        card.tap()
        let open = app.buttons["openMaps"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        XCTAssertTrue(open.label.hasPrefix("Open Apple Maps, transit "), open.label)
        XCTAssertTrue(open.label.hasSuffix(" min"), open.label)
        XCTAssertTrue(labelled(app, "Opens Apple Maps with transit directions.").exists)
        XCTAssertFalse(labelled(app, "Maps only").exists)
        for _ in 0..<6 where !open.isHittable { app.swipeDown() }
        attach(app, "Apple transit card")
        open.tap()
        let problem = app.descendants(matching: .any)["mapsProblem"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 20), "A Maps that doesn't open is said, under the buttons")
        XCTAssertEqual(problem.label, "Couldn’t open Apple Maps. Check that Maps is installed.")
        XCTAssertFalse(app.staticTexts["Navigate with"].exists, "No chooser for Apple's card")
        XCTAssertFalse(app.buttons["tripNext"].exists, "No trip starts")
        attach(app, "Apple Maps didn't open")
        let quick = app.buttons["quick-apple"]
        XCTAssertTrue(quick.label.hasPrefix("Open Apple Maps, transit "), quick.label)
        let skate = app.buttons["option-skate"]
        for _ in 0..<6 where !(skate.exists && skate.isHittable) { app.swipeUp() }
        skate.tap()
        XCTAssertFalse(problem.waitForExistence(timeout: 2), "Choosing another way clears it")
    }

    /// Coastal's best transit and Apple's sit together, each named, with minutes,
    /// arrival and Faster or how much slower in words. The chosen transit card's steps board a timetable run and say
    /// "Scheduled", never "Live". The sample's timetable is the bundled one; `-plan-sample` gives Apple 34 minutes.
    @MainActor
    func testPlanShowsScheduledStepsAndAppleCard() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "80"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let apple = app.buttons["option-apple"]
        XCTAssertTrue(apple.waitForExistence(timeout: 60))
        let known = NSPredicate(format: "label CONTAINS 'Apple Maps' AND label CONTAINS 'Arrive ' AND label CONTAINS '34'")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: known, evaluatedWith: apple)], timeout: 10), .completed, apple.label)
        let coast = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'option-skate/' AND (label BEGINSWITH 'Coastal' OR label BEGINSWITH 'Recommended, Coastal' OR label BEGINSWITH 'Fastest, Coastal')")).firstMatch
        XCTAssertTrue(coast.waitForExistence(timeout: 20), "Coastal's best transit is named in the pair")
        let words = ["Recommended", "recommended"]
        for card in [apple, coast] {
            XCTAssertTrue(words.contains { card.label.contains($0) }, card.label)
            XCTAssertTrue(card.label.contains("Arrive "), card.label)
            XCTAssertTrue(card.label.contains(" min"), card.label)
        }
        XCTAssertFalse(apple.label.hasPrefix("Recommended"), apple.label)
        showDetails(app)
        attach(app, "Coastal transit row")
        // Above the tab bar, which floats over the sheet's last quarter.
        let visible = app.windows.firstMatch.frame.maxY * 0.82
        let lower = apple.frame.minY > coast.frame.minY ? apple : coast, upper = lower == apple ? coast : apple
        for _ in 0..<12 where lower.frame.maxY > visible { nudge(app) }
        XCTAssertLessThan(abs(lower.frame.minY - upper.frame.maxY), 60, "The rows sit together")
        attach(app, "Apple and Coastal transit pair")
        coast.tap()
        let board = labelled(app, "Take the ")
        XCTAssertTrue(board.waitForExistence(timeout: 20), "The chosen transit card lists its steps")
        XCTAssertTrue(board.label.contains(" from "), board.label)
        XCTAssertTrue(labelled(app, "Get off at ").exists)
        XCTAssertTrue(labelled(app, "Scheduled · ").exists, "Timetable times say so in words")
        XCTAssertFalse(coast.label.contains("Live"), coast.label)

        app.terminate()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "80",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(apple.waitForExistence(timeout: 60))
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: known, evaluatedWith: apple)], timeout: 10), .completed, apple.label)
        showDetails(app)
        let top = app.windows.firstMatch.frame.maxY * 0.15
        for _ in 0..<30 where coast.frame.minY > top { nudge(app) }
        XCTAssertTrue(coast.isHittable)
        for card in [coast, apple] {
            XCTAssertLessThanOrEqual(card.frame.maxX, app.windows.firstMatch.frame.maxX + 1, "Nothing runs off the screen: \(card.frame)")
        }
        attach(app, "Coastal transit row at AX XXXL")
        for _ in 0..<30 where apple.frame.minY > top { nudge(app) }
        attach(app, "Apple Maps row at AX XXXL")
        coast.tap()
        XCTAssertTrue(labelled(app, "Take the ").waitForExistence(timeout: 20))
        let lastStep = coast.frame.maxY
        for _ in 0..<40 where coast.frame.maxY > app.windows.firstMatch.frame.maxY * 0.82 { nudge(app) }
        XCTAssertLessThan(coast.frame.maxY, lastStep + 1)
        attach(app, "Plan transit card steps at AX XXXL")
    }

    /// Screens M2: a skate the battery can't make says "Below reserve" everywhere, in words, never "Low battery" or "✕".
    @MainActor
    func testPlanSaysBelowReserveInWords() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "5"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let skate = app.buttons["option-skate"]
        XCTAssertTrue(skate.waitForExistence(timeout: 60))
        XCTAssertTrue(skate.label.lowercased().contains("below reserve"), skate.label)
        XCTAssertFalse(labelled(app, "Low battery").exists)
        XCTAssertFalse(labelled(app, "✕").exists)
        XCTAssertTrue(labelled(app, "Take transit. Not enough battery to skate all the way.").exists, "What to do comes with why")
        attach(app, "Below reserve")

        app.terminate()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "80"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'option-' AND label CONTAINS 'arrive with '")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "A card's battery is read as an arrival, not a bare percent")
    }

    /// Screens L2 and L7: with no plan the drag handle isn't offered as a button, and the Streets legend names its
    /// sources without jargon.
    @MainActor
    func testEmptyPlanHasNoDeadHandleAndThePlainLegend() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-local"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 60))
        XCTAssertFalse(app.buttons["Show details"].exists, "Nothing to show yet")
        XCTAssertTrue(app.buttons["Street colors"].waitForExistence(timeout: 20))
        app.buttons["Street colors"].tap()
        let footer = app.staticTexts["Street data from NYC DOT and USGS. Subway and bus times from the MTA."]
        XCTAssertTrue(app.navigationBars["Streets"].waitForExistence(timeout: 20))
        for _ in 0..<4 where !footer.exists { app.swipeUp() }
        XCTAssertTrue(footer.exists)
        XCTAssertFalse(labelled(app, "Vision Zero").exists)
        attach(app, "Streets legend")
    }

    /// Screens M8 and L1: at the largest text size the modes become full-width rows that keep growing, and the
    /// suggestions start below the taller search field.
    @MainActor
    func testPlanModesAndSuggestionsAtTheLargestTextSize() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-clock", "12:00", "-plan-battery", "80",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let first = app.buttons["mode-0"], second = app.buttons["mode-1"]
        for _ in 0..<12 where !(first.exists && first.isHittable) { nudge(app) }
        XCTAssertTrue(first.exists && second.exists, "The selected way has a mode picker")
        XCTAssertEqual(first.frame.minX, second.frame.minX, accuracy: 1, "Rows, not segments")
        XCTAssertGreaterThan(second.frame.minY, first.frame.maxY - 1)
        XCTAssertGreaterThanOrEqual(first.frame.height, 44)
        attach(app, "Modes at AX5")

        let field = app.textFields.firstMatch
        for _ in 0..<12 where !field.isHittable { app.swipeDown() }
        field.tap()
        field.typeText("Bry")
        let list = app.descendants(matching: .any)["planSuggestions"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 60))
        XCTAssertGreaterThanOrEqual(list.frame.minY, field.frame.maxY, "The first suggestion isn't under the search field")
    }

    /// Screens L15: the selected transit card leaves "Leave by" to the departure line above it.
    @MainActor
    func testSelectedTransitCardDoesNotRepeatLeaveBy() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-live-sample", "-plan-clock", "12:00", "-plan-battery", "80"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'option-' AND label BEGINSWITH 'Recommended'")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 60))
        XCTAssertTrue(app.descendants(matching: .any)["tripDepartures"].firstMatch.waitForExistence(timeout: 20), "The departure line")
        XCTAssertFalse(selected.label.contains("Leave by"), selected.label)
        XCTAssertFalse(selected.label.contains(" leaves "), selected.label)
        // Unselected cards still say when to leave, or, with S21's timetable picking the first run the rider catches,
        // when their train leaves.
        let others = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'option-' AND (label CONTAINS 'Leave by' OR label CONTAINS ' leaves ')"))
        XCTAssertTrue(others.firstMatch.waitForExistence(timeout: 20), "Unselected cards still say it: " + app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH 'option-'")).allElementsBoundByIndex.map(\.label).joined(separator: " | "))
    }

    /// At the largest text size the search field's clear button and the map buttons stay inside the window and can
    /// be tapped.
    @MainActor
    func testSearchAndMapButtonsStayOnScreenAtTheLargestTextSize() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-short", "-plan-clock", "12:00", "-plan-battery", "80",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(labelled(app, "Short walk · leave the board.").waitForExistence(timeout: 60), "The plan is ready")
        let whole = app.buttons["Show whole route"]
        let screen = settledScreen(app)
        attach(app, "Search and map buttons at AX5")
        for button in [app.buttons["Clear start and destination"], app.buttons["Street colors"], whole] {
            XCTAssertTrue(button.exists, button.description)
            XCTAssertTrue(screen.contains(button.frame), "\(button.label) at \(button.frame) leaves the window \(screen)")
            XCTAssertTrue(button.isHittable, "\(button.label) can be tapped")
        }
        // The panel's cards and their one-tap buttons keep inside the screen's width too.
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'option-' OR identifier BEGINSWITH 'quick-'"))
        XCTAssertGreaterThan(cards.count, 2)
        for card in cards.allElementsBoundByIndex {
            XCTAssertTrue(card.frame.minX >= screen.minX && card.frame.maxX <= screen.maxX,
                          "\(card.identifier) at \(card.frame) runs past the screen \(screen)")
        }
    }

    @MainActor
    func testAShortTripRecommendsWalking() {
        let app = XCUIApplication()
        app.launchArguments = ["-plan", "-plan-sample", "-plan-short", "-plan-clock", "12:00", "-plan-battery", "80"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(labelled(app, "Short walk · leave the board.").waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["quick-walk"].exists, "Walking starts in one tap")
        XCTAssertTrue(app.buttons["quick-walk"].label.hasPrefix("Start trip, Walking "), app.buttons["quick-walk"].label)
        attach(app, "Short walk")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testRideDetailShowsRouteChartsAndEvents() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-rides"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let rows = app.buttons.matching(identifier: "rideRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["allRides"].exists)
        rows.firstMatch.tap()
        let map = app.descendants(matching: .any)["rideMap"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Energy"].exists)
        // Six readings show; the rest wait under More.
        let energyTile = app.descendants(matching: .any)["Energy, estimated"].firstMatch
        XCTAssertFalse(energyTile.exists)
        XCTAssertTrue(app.descendants(matching: .any)["Top speed"].firstMatch.exists)
        let more = app.buttons["More"].firstMatch
        for _ in 0..<3 where !more.isHittable { app.swipeUp() }
        more.tap()
        XCTAssertTrue(energyTile.waitForExistence(timeout: 20))
        for _ in 0..<4 where !app.buttons["Speed"].isHittable { app.swipeDown() }
        app.buttons["Speed"].tap()
        XCTAssertTrue(app.buttons["Speed"].isSelected)
        app.buttons["Elevation"].tap()
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Ride detail"
        capture.lifetime = .keepAlways
        add(capture)
        let speedChart = app.descendants(matching: .any)["speedChart"].firstMatch
        for _ in 0..<4 where !speedChart.isHittable { app.swipeUp() }
        XCTAssertTrue(speedChart.exists)
        let summary = app.staticTexts["behaviorSummary"]
        for _ in 0..<4 where !summary.isHittable { app.swipeUp() }
        XCTAssertTrue(summary.label.contains("hard brake"), summary.label)
        let export = app.buttons["Export GPX"]
        for _ in 0..<4 where !export.isHittable { app.swipeUp() }
        XCTAssertTrue(export.exists)
        // One calibration path: the GPS suggestion card. The manual form lives under Wheels.
        XCTAssertFalse(app.buttons["Calibrate distance"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["allRides"].tap()
        XCTAssertTrue(app.navigationBars["All rides"].waitForExistence(timeout: 20))
    }
}

extension CoastalUITests {
    @MainActor
    func testWidgetLinksOpenTheirScreen() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-read-only-board"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["Connected"].waitForExistence(timeout: 60))
        app.open(try XCTUnwrap(URL(string: "coastal://beams")))
        let reading = app.descendants(matching: .any)["beamsReading"].firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 20))
        XCTAssertEqual(reading.value as? String, "On")
        XCTAssertFalse(app.switches["Beams"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Unlock"].exists)
        app.open(try XCTUnwrap(URL(string: "coastal://rides")))
        XCTAssertTrue(app.navigationBars["Rides"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.tabBars.buttons["Rides"].isSelected)
        XCTAssertFalse(app.switches["Beams"].firstMatch.exists)
        app.open(try XCTUnwrap(URL(string: "coastal://board")))
        XCTAssertTrue(app.buttons["Connected"].waitForExistence(timeout: 20))
    }

    @MainActor
    func testBeamsLinkOpensTheBoardWhenOffline() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-remembered-board"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.staticTexts["statusTitle"].waitForExistence(timeout: 60))
        app.tabBars.buttons["Rides"].tap()
        app.open(try XCTUnwrap(URL(string: "coastal://beams")))
        XCTAssertTrue(app.staticTexts["statusTitle"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.switches["Beams"].firstMatch.exists)
    }
}

extension CoastalUITests {
    /// Tap turns Beams on or off. Touch and hold opens every setting, as the settings button does.
    @MainActor
    func testBeamsTileTapTogglesAndLongPressOpensSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let lights = app.descendants(matching: .any)["beamsToggle"].firstMatch
        XCTAssertTrue(lights.waitForExistence(timeout: 60))
        XCTAssertEqual(lights.value as? String, "On")
        lights.tap()
        XCTAssertTrue(shows(lights, "Off"))
        // The tile itself is a switch named Beams, so look for something only the sheet has.
        let preset = app.buttons["Set brightness to 50 percent"].firstMatch
        XCTAssertFalse(preset.waitForExistence(timeout: 1), "A tap never opens the sheet")
        lights.tap()
        XCTAssertTrue(shows(lights, "On"))
        lights.press(forDuration: 1.0)
        XCTAssertTrue(preset.waitForExistence(timeout: 20), "Holding opens the settings")
        let power = app.switches.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Beams", "beamsToggle")).firstMatch
        XCTAssertEqual(power.value as? String, "1", "Holding doesn't toggle Beams")
        app.buttons["Done"].tap()
        XCTAssertTrue(shows(lights, "On"))
        XCTAssertTrue(app.buttons["beamsSettings"].isHittable, "Holding is never the only way to the settings")
    }

    /// Demo rides carry a sample Watch heart rate, so the map's heart rate layer, its stats and
    /// the heart rate chart can be checked without a Watch.
    @MainActor
    func testRideMapShowsHeartRateLayerForDemoRide() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-rides"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let rows = app.buttons.matching(identifier: "rideRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 60))
        rows.firstMatch.tap()
        let map = app.descendants(matching: .any)["rideMap"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 20))
        let layer = app.buttons["Heart rate"]
        XCTAssertTrue(layer.waitForExistence(timeout: 20))
        layer.tap()
        XCTAssertTrue(layer.isSelected)
        XCTAssertTrue(map.value.map { "\($0)" }?.contains("Colored by heart rate") == true, "\(map.value ?? "")")
        XCTAssertTrue(app.descendants(matching: .any)["Avg heart rate"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["Max heart rate"].firstMatch.exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Heart rate map"
        capture.lifetime = .keepAlways
        add(capture)
        let insight = app.descendants(matching: .any)["heartRateInsight"].firstMatch
        // Drag below the map: a swipe that starts on the map pans it instead of the page.
        let window = app.windows.firstMatch
        let heartChart = app.descendants(matching: .any)["heartRateChart"].firstMatch
        XCTAssertTrue(heartChart.waitForExistence(timeout: 20))
        // Until the chart clears the tab bar.
        for _ in 0..<8 where heartChart.frame.maxY > window.frame.maxY - 140 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        }
        XCTAssertTrue(insight.label.hasPrefix("Heart rate peaked at"), insight.label)
        let chart = XCTAttachment(screenshot: app.screenshot())
        chart.name = "Heart rate chart"
        chart.lifetime = .keepAlways
        add(chart)
    }
}

extension CoastalUITests {
    /// A tap beside "Reset" used to reset the distance adjustment.
    @MainActor
    func testOnlyResetClearsTheDistanceAdjustment() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-calibrated", "-skip-first-run"]
        app.launch()
        let title = app.buttons["boardTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 60))
        title.tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 20))
        let adjustment = app.staticTexts["Distance adjustment"].firstMatch
        // The row answers for its text, so the text never counts as hittable. Its place on screen decides, and the tap goes there.
        let bar = app.tabBars.firstMatch.frame.minY
        for _ in 0..<10 where !adjustment.exists || adjustment.frame.maxY > bar - 60 { app.swipeUp(velocity: .slow) }
        XCTAssertLessThan(adjustment.frame.maxY, bar)
        let reset = app.buttons["Reset distance adjustment"]
        XCTAssertTrue(reset.exists)
        adjustment.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // The row also holds a link to a measured course.
        let measured = app.navigationBars["Calibrate distance"]
        if measured.waitForExistence(timeout: 3) { measured.buttons.firstMatch.tap() }
        XCTAssertFalse(reset.waitForNonExistence(timeout: 4), "Only Reset may reset it")
        for _ in 0..<4 where !reset.isHittable { app.swipeUp(velocity: .slow) }
        reset.tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 10))
    }

    /// A trip covers every tab, and "Ride not saved" used to wait under it.
    @MainActor
    func testRideNotSavedShowsOverATrip() {
        let app = XCUIApplication()
        app.launchArguments = ["-trip-sample", "-trip-replay", "-save-alert", "-skip-first-run"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["turnBanner"].firstMatch.waitForExistence(timeout: 60))
        let alert = app.alerts["Ride not saved"]
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        alert.buttons["OK"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["turnBanner"].firstMatch.exists)
    }

    /// The same alert over a sheet on Board.
    @MainActor
    func testRideNotSavedShowsOverASheet() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-save-alert", "-skip-first-run"]
        app.launch()
        let edit = app.buttons["editBoard"]
        XCTAssertTrue(edit.waitForExistence(timeout: 60))
        edit.tap()
        let alert = app.alerts["Ride not saved"]
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        alert.buttons["OK"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 10))
        XCTAssertFalse(edit.isHittable, "The sheet stays open")
    }
}
