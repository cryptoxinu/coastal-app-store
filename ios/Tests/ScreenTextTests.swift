import XCTest
@testable import Coastal

final class ScreenTextTests: XCTestCase {
    /// 8 PM in New York is already tomorrow in GMT.
    func testADayIsTheRidersOwn() throws {
        let evening = try Date("2026-12-24T01:00:00Z", strategy: .iso8601)
        XCTAssertEqual(evening.localDay(in: try XCTUnwrap(TimeZone(identifier: "America/New_York"))), "2026-12-23")
        XCTAssertEqual(evening.localDay(in: .gmt), "2026-12-24")
    }

    @MainActor
    func testSavedCountsReadNaturallyAndLeaveOutTheEmptyBoard() {
        var prefs = Preferences()
        XCTAssertEqual(SavedCounts.lines(prefs, places: 0), ["0 boards · 0 setups", "0 rides · 0 recent places"])
        // Naming a board before pairing one makes a draft.
        prefs.profile.name = "Draft"
        XCTAssertEqual(SavedCounts.lines(prefs, places: 1), ["0 boards · 0 setups", "0 rides · 1 recent place"])
        GarageStore.scope(&prefs, to: UUID())
        prefs.saveSetup(WheelSetup(name: "City", mm: 90, teeth: 66, color: .orange))
        XCTAssertEqual(SavedCounts.lines(prefs, places: 2), ["1 board · 1 setup", "0 rides · 2 recent places"])
    }
}
