import XCTest

/// Walks the screens the release review looks at. Set `TEST_RUNNER_COASTAL_SHOTS` to a folder to
/// save each screen as a PNG; without it the test only checks that each screen opens.
final class ReviewScreens: XCTestCase {
    private var folder: URL? {
        ProcessInfo.processInfo.environment["COASTAL_SHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    @MainActor func capture(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: folder.appendingPathComponent(name + ".png"))
    }

    @MainActor
    func testReviewScreens() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let demo = app.buttons["Try the demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 60))
        capture(app, "Board-disconnected")
        demo.tap()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 15))
        capture(app, "Board-demo")
        app.buttons["Start ride"].tap()
        XCTAssertTrue(app.buttons["Finish ride"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["liveMode"].firstMatch.waitForExistence(timeout: 15))
        capture(app, "Board-recording")
        app.buttons["Finish ride"].tap()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 15))
        capture(app, "Board-after-ride")

        app.tabBars.buttons["Rides"].tap()
        XCTAssertTrue(app.buttons["allRides"].waitForExistence(timeout: 15))
        capture(app, "Rides")
        app.swipeUp()
        capture(app, "Rides-bottom")
        app.tabBars.buttons["Garage"].tap()
        XCTAssertTrue(app.buttons["Leave demo"].waitForExistence(timeout: 15))
        capture(app, "Garage")
        app.buttons["Leave demo"].tap()

        app.terminate()
        app.launchArguments = ["-demo", "-rides"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let rows = app.buttons.matching(identifier: "rideRow")
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 60))
        rows.element(boundBy: 1).tap()
        XCTAssertTrue(app.descendants(matching: .any)["rideMap"].firstMatch.waitForExistence(timeout: 60))
        capture(app, "Ride-detail")
        // Begin below the map so scrolling the page doesn't pan the route.
        let window = app.windows.firstMatch
        let lower = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        let upper = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        lower.press(forDuration: 0.05, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.25)
        capture(app, "Ride-detail-2")
        let more = app.buttons["More"].firstMatch
        app.bringIntoView(more)
        more.tap()
        lower.press(forDuration: 0.05, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.25)
        capture(app, "Ride-detail-3")

        app.terminate()
        app.launchArguments = ["-garage"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let watch = app.buttons["Apple Watch"]
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 60))
        capture(app, "Garage-offline")
        for _ in 0..<5 where !watch.exists || !watch.isHittable { app.swipeUp() }
        XCTAssertTrue(watch.isHittable)
        watch.tap()
        XCTAssertTrue(app.navigationBars["Apple Watch"].waitForExistence(timeout: 15))
        capture(app, "Watch-settings")
        app.swipeUp()
        capture(app, "Watch-settings-2")
        reviewRemote(app, size: "standard")
    }

    @MainActor
    func testBoardLooks() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let art = app.buttons["boardArtwork"]
        XCTAssertTrue(art.waitForExistence(timeout: 60))
        art.tap()
        let camo = app.buttons["Orange camo"]
        XCTAssertTrue(camo.waitForExistence(timeout: 15))
        capture(app, "Your-board-stock")
        camo.tap()
        XCTAssertTrue(camo.wait(for: \.isSelected, toEqual: true, timeout: 15))
        capture(app, "Your-board-camo")
        let new = app.buttons["newSetup"]
        for _ in 0..<4 where !new.isHittable { app.swipeUp() }
        new.tap()
        let name = app.textFields["Setup name"]
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        capture(app, "New-setup")
        app.buttons["Orange"].tap()
        app.steppers.firstMatch.buttons["Increment"].tap()
        name.tap()
        name.typeText("Evening")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Your board"].waitForExistence(timeout: 15))
        capture(app, "Your-board-custom")
    }

    @MainActor
    func testCompactBoard() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-compact-board"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let start = app.buttons["Start ride"]
        XCTAssertTrue(start.waitForExistence(timeout: 60))
        capture(app, "Board-compact")
        app.swipeUp()
        let mileage = app.buttons["openMileage"]
        XCTAssertTrue(mileage.isHittable)
        XCTAssertLessThanOrEqual(mileage.frame.maxY, start.frame.minY)
        capture(app, "Board-compact-controls")
    }

    @MainActor
    func testLargestBoard() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-long-board-name", "-UIPreferredContentSizeCategoryName",
                               "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 60))
        capture(app, "Board-largest-text")
        captureEditor(app, size: "largest")
        app.swipeUp()
        capture(app, "Board-largest-controls")
    }

    @MainActor
    private func captureEditor(_ app: XCUIApplication, size: String) {
        app.buttons["editBoard"].tap()
        XCTAssertTrue(app.navigationBars["Edit Board"].waitForExistence(timeout: 15))
        capture(app, "Board-editor-" + size)
        for _ in 0..<12 where !app.buttons["Reset"].isHittable { app.swipeUp() }
        capture(app, "Board-accents-" + size)
        app.buttons["Done"].tap()
    }

    @MainActor
    func testDashboardPersistence() {
        let app = XCUIApplication()
        // A demo's layout is temporary, so this needs a board that isn't one.
        app.launchArguments = ["-read-only-board", "-skip-first-run", "-test-dashboard"]
        app.launch()
        let edit = app.buttons["editBoard"]
        XCTAssertTrue(edit.waitForExistence(timeout: 60))
        edit.tap()
        let setup = app.buttons["card-setup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 15))
        setup.tap()
        app.buttons["move-mode"].tap()
        app.buttons["Move up"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["openRange"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Start ride"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(edit.waitForExistence(timeout: 60))
        edit.tap()
        XCTAssertTrue(setup.waitForExistence(timeout: 15))
        XCTAssertEqual(setup.value as? String, "Hidden")
        XCTAssertLessThan(app.buttons["card-mode"].frame.minY, setup.frame.minY)
        capture(app, "Board-editor-saved")
        for _ in 0..<6 where !app.buttons["Reset"].isHittable { app.swipeUp() }
        app.buttons["Reset"].tap()
        app.buttons["Done"].tap()
    }

    @MainActor
    func testSmallPhone() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let start = app.buttons["Start ride"]
        XCTAssertTrue(start.waitForExistence(timeout: 60))
        capture(app, "Board-smallest")
        captureEditor(app, size: "smallest")
        app.swipeUp()
        let mileage = app.buttons["openMileage"]
        XCTAssertTrue(mileage.isHittable)
        XCTAssertLessThanOrEqual(mileage.frame.maxY, start.frame.minY)
        capture(app, "Board-smallest-controls")
        app.terminate()
        readyScreens(large: false, small: true)
        readyScreens(large: true, small: true)
        boardCheck(large: false, small: true)
        reviewRemote(app, size: "smallest")
    }

    @MainActor
    private func reviewRemote(_ app: XCUIApplication, size: String) {
        app.terminate()
        app.launchArguments = ["-garage", "-skip-first-run"]
        if size == "largest" {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 60))
        let remote = app.buttons["Remote"]
        for _ in 0..<10 where !remote.isHittable { app.swipeUp() }
        remote.tap()
        XCTAssertTrue(app.navigationBars["Remote"].waitForExistence(timeout: 20))
        capture(app, "Remote-" + size)
        let orange = app.buttons["remoteLight-amber"]
        for _ in 0..<10 where !orange.isHittable { app.swipeUp() }
        XCTAssertTrue(orange.isHittable)
        capture(app, "Remote-light-" + size)
        let charge = app.buttons["I charged the remote"]
        for _ in 0..<6 where !charge.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(charge.isHittable)
        charge.tap()
        // The new lines push the button down, so the picture waits until it is clear of them.
        let note = app.staticTexts["Time outside recorded rides isn’t counted."]
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        for _ in 0..<40 where charge.frame.minY < note.frame.maxY { usleep(250_000) }
        XCTAssertGreaterThanOrEqual(charge.frame.minY, note.frame.maxY)
        capture(app, "Remote-charged-" + size)

        app.terminate()
        app.launchArguments = ["-board-findings", "-skip-first-run"]
        if size == "largest" {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        let notice = app.buttons["fullBatteryNotice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 60))
        notice.tap()
        let dismiss = app.buttons["Got it"]
        XCTAssertTrue(dismiss.waitForExistence(timeout: 15))
        capture(app, "Full-battery-" + size)
        dismiss.tap()
        let findings = app.staticTexts["What Coastal found"]
        for _ in 0..<10 where !findings.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(findings.isHittable)
        capture(app, "Board-findings-" + size)
        // The recall comes first on Board, above what Coastal found.
        let recall = app.buttons["I checked my battery"].firstMatch
        for _ in 0..<20 where !recall.isHittable { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(recall.isHittable)
        capture(app, "Battery-recall-" + size)
    }

    @MainActor
    func testEmptyRidesAndLongName() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-fresh-demo", "-long-board-name"]
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 60))
        capture(app, "Board-long-name")
        app.tabBars.buttons["Rides"].tap()
        XCTAssertTrue(app.staticTexts["No rides yet"].firstMatch.waitForExistence(timeout: 15))
        capture(app, "Rides-empty")
    }

    /// Every ride screen, at the usual text size and the largest. Also run on the smallest phone.
    @MainActor
    func testRideScreens() {
        let app = XCUIApplication()
        for (size, extra) in [("", [String]()), ("-largest", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])] {
            app.launchArguments = ["-demo", "-skip-first-run"] + extra
            app.launch()
            XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 60))
            app.buttons["Start ride"].tap()
            XCTAssertTrue(app.buttons["Finish ride"].waitForExistence(timeout: 30))
            app.buttons["Finish ride"].tap()
            XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 30))
            app.tabBars.buttons["Rides"].tap()
            let rows = app.buttons.matching(identifier: "rideRow")
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30))
            sleep(3)
            capture(app, "Rides-list" + size)
            rows.firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any)["Distance"].firstMatch.waitForExistence(timeout: 30))
            sleep(3)
            capture(app, "Ride-short" + size)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            let info = app.buttons["calibrationEvidence"].firstMatch
            app.bringIntoView(info)
            capture(app, "Rides-calibration" + size)
            info.tap()
            XCTAssertTrue(app.buttons["Hide suggestion"].waitForExistence(timeout: 20))
            capture(app, "Rides-calibration-info" + size)
            app.buttons["OK"].firstMatch.tap()
            app.bringIntoView(rows.element(boundBy: 1))
            rows.element(boundBy: 1).tap()
            XCTAssertTrue(app.descendants(matching: .any)["rideMap"].firstMatch.waitForExistence(timeout: 60))
            sleep(3)
            capture(app, "Ride-speed" + size)
            if size.isEmpty {
                for layer in ["Energy", "Elevation", "Heart rate"] {
                    app.buttons[layer].firstMatch.tap()
                    sleep(2)
                    capture(app, "Ride-" + layer.lowercased().replacingOccurrences(of: " ", with: "-"))
                }
            }
            for id in ["rideEvents", "speedBands", "moreStats"] {
                let row = app.buttons[id].firstMatch
                app.bringIntoView(row)
                row.tap()
                sleep(1)
                capture(app, "Ride-" + id + size)
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            let all = app.buttons["allRides"].firstMatch
            for _ in 0..<10 where !all.exists || !all.isHittable { app.swipeDown(velocity: .slow) }
            all.tap()
            XCTAssertTrue(app.navigationBars["All rides"].waitForExistence(timeout: 20))
            sleep(3)
            capture(app, "All-rides" + size)
            app.terminate()
        }
    }

    @MainActor
    func testLargestSheetsAndRide() {
        let app = XCUIApplication()
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchArguments = ["-demo"] + largest
        app.launchArguments.append("-skip-first-run")
        app.launch()
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 60))
        for (key, title) in [("rideMode", "Ride mode"), ("beamsSettings", "Beams")] {
            let control = app.buttons[key].firstMatch
            // Clear of the pinned bar: a control half under it counts as hittable, and the tap starts a ride.
            let bar = app.buttons["Start ride"].frame.minY - 10
            for _ in 0..<5 where !control.isHittable || control.frame.maxY > bar { app.swipeUp(velocity: .slow) }
            control.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 15))
            capture(app, title + "-largest-text")
            app.buttons["Done"].tap()
            XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 15))
        }
        app.tabBars.buttons["Rides"].tap()
        let ride = app.buttons.matching(identifier: "rideRow").firstMatch
        for _ in 0..<5 where !ride.exists || !ride.isHittable { app.swipeUp(velocity: .slow) }
        ride.tap()
        XCTAssertTrue(app.descendants(matching: .any)["rideMap"].firstMatch.waitForExistence(timeout: 15))
        capture(app, "Ride-detail-largest-text")
        app.terminate()
        app.launchArguments = ["-uitest"] + largest
        app.launchArguments.append("-skip-first-run")
        app.launch()
        let guide = app.buttons["How to pair"]
        XCTAssertTrue(guide.waitForExistence(timeout: 60))
        for _ in 0..<4 where !guide.isHittable { app.swipeUp(velocity: .slow) }
        guide.tap()
        XCTAssertTrue(app.buttons["guideConnect"].waitForExistence(timeout: 15))
        capture(app, "Pairing-largest-text")
        reviewRemote(app, size: "largest")
    }
}
