import XCTest

extension XCUIApplication {
    /// The demo waits beside the pairing steps for a rider with no board.
    @MainActor func startDemo() {
        buttons["How to pair"].firstMatch.tap()
        let demo = buttons["Try the demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 20))
        demo.tap()
    }

    /// Scrolls the page under the pinned buttons. A swipe that starts on one of them moves nothing.
    @MainActor func scrollPage() {
        coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
            .press(forDuration: 0.05, thenDragTo: coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.14)))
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
            ("not-found", "Board not found", ["Try again", "How to pair"]),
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
            // Only the list of boards gives up the picture, for the names. Each has its own.
            if state.sample != "found" {
                XCTAssertEqual(title.frame.minY, top ?? title.frame.minY, accuracy: 1, state.sample)
                top = title.frame.minY
            }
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
        let forget = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Still not pairing'")).firstMatch
        let connect = app.buttons["guideConnect"].frame.minY
        for _ in 0..<16 where !forget.exists || !forget.isHittable || forget.frame.maxY > connect { app.scrollPage() }
        XCTAssertTrue(forget.isHittable)
        XCTAssertLessThanOrEqual(forget.frame.maxY, connect, "Connect covers no step")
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
        // The row counts as hittable under the pinned buttons too, so its place is checked.
        let page = app.scrollViews.firstMatch.frame
        for _ in 0..<16 where !model.exists || model.frame.midY > page.maxY { app.scrollPage() }
        XCTAssertTrue(model.isHittable)
        XCTAssertTrue(page.contains(CGPoint(x: model.frame.midX, y: model.frame.midY)), "The reported model shows")
        capture(app, "Connect-connected" + size)
        app.terminate()
    }
}
