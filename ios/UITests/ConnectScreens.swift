import XCTest

extension XCUIApplication {
    /// The demo waits beside the pairing steps for a rider with no board.
    @MainActor func startDemo() {
        buttons["How to pair"].firstMatch.tap()
        let demo = buttons["Try the demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 20))
        demo.tap()
    }
}

/// Every state of the connection, held still for its picture.
extension ReviewScreens {
    @MainActor func testConnectStates() { connectStates(large: false) }
    @MainActor func testConnectStatesLargestText() { connectStates(large: true) }

    @MainActor func connectStates(large: Bool, small: Bool = false) {
        let states: [(sample: String, title: String, buttons: [String])] = [
            ("ready", "Connect your board", ["Connect", "How to pair"]),
            ("searching", "Looking for your board", ["Cancel"]),
            ("found", "Choose your board", ["Scan again", "Cancel"]),
            ("prompt", "Tap Pair", ["Cancel"]),
            ("connecting", "Connecting…", ["Cancel"]),
            ("not-found", "Board not found", ["Try again"]),
            ("no-reply", "Couldn’t connect", ["Try again"]),
            ("unsupported", "Board not supported", ["Try again"]),
            ("pairing-help", "Pair your board", ["How to pair"]),
            ("bluetooth-off", "Bluetooth is off", []),
            ("no-permission", "Allow Bluetooth", ["Open Settings"])
        ]
        let size = (small ? "-small" : "") + (large ? "-largest" : "")
        let app = XCUIApplication()
        var top: CGFloat?
        func launch(_ arguments: [String]) {
            app.terminate()
            app.launchArguments = arguments + ["-skip-first-run"]
            if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
            app.launch()
        }
        for state in states {
            launch(["-uitest", "-connect-sample", state.sample])
            let title = app.staticTexts["statusTitle"]
            XCTAssertTrue(title.waitForExistence(timeout: 60), state.sample)
            XCTAssertEqual(title.label, state.title)
            // The board and the words stay in one place from state to state.
            XCTAssertEqual(title.frame.minY, top ?? title.frame.minY, accuracy: 1, state.sample)
            top = title.frame.minY
            for button in state.buttons { XCTAssertTrue(app.buttons[button].isHittable, "\(state.sample): \(button) shows without scrolling") }
            capture(app, "Connect-" + state.sample + size)
            if state.sample == "found" {
                let boards = app.buttons.matching(identifier: "connectBoard")
                XCTAssertEqual(boards.count, 2)
                XCTAssertEqual(boards.element(boundBy: 0).value as? String, "Saved · Close")
                XCTAssertEqual(boards.element(boundBy: 1).value as? String, "Farther away")
            }
        }

        launch(["-remembered-board"])
        XCTAssertTrue(app.buttons["Find another board"].waitForExistence(timeout: 60))
        for button in ["Find another board", "How to pair"] { XCTAssertTrue(app.buttons[button].isHittable, button) }
        capture(app, "Connect-looking" + size)

        launch(["-lost-pairing"])
        XCTAssertTrue(app.staticTexts["Pairing lost"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["Pair again"].isHittable)
        capture(app, "Connect-pairing-lost" + size)
        app.buttons["Pair again"].tap()
        XCTAssertTrue(app.buttons["guideConnect"].waitForExistence(timeout: 20))
        capture(app, "Connect-guide-again" + size)
        let settings = app.buttons["Open Settings"]
        for _ in 0..<8 where !settings.exists || !settings.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(settings.isHittable)
        capture(app, "Connect-guide-forget" + size)

        launch(["-uitest"])
        XCTAssertTrue(app.buttons["How to pair"].waitForExistence(timeout: 60))
        app.buttons["How to pair"].tap()
        XCTAssertTrue(app.buttons["guideConnect"].waitForExistence(timeout: 20))
        capture(app, "Connect-guide" + size)

        // A first connection: the board is lit, and the model it reported can be changed.
        launch(["-board-findings"])
        let model = app.buttons["reportedModel"]
        XCTAssertTrue(app.buttons["Start ride"].waitForExistence(timeout: 60))
        for _ in 0..<8 where !model.exists || !model.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(model.isHittable)
        capture(app, "Connect-connected" + size)
        app.terminate()
    }
}
