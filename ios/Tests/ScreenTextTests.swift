import XCTest
@testable import Coastal

final class ScreenTextTests: XCTestCase {
    /// 8 PM in New York is already tomorrow in GMT.
    func testADayIsTheRidersOwn() throws {
        let evening = try Date("2026-12-24T01:00:00Z", strategy: .iso8601)
        XCTAssertEqual(evening.localDay(in: try XCTUnwrap(TimeZone(identifier: "America/New_York"))), "2026-12-23")
        XCTAssertEqual(evening.localDay(in: .gmt), "2026-12-24")
    }

    /// The full facts sit one tap away. None may be lost when their words change.
    func testPrivacyFactsStayComplete() {
        func text(_ facts: [Fact]) -> String { facts.map { $0.title + " " + $0.text }.joined(separator: " ") }
        func check(_ facts: [Fact], _ parts: [String]) {
            for part in parts { XCTAssertTrue(text(facts).contains(part), part) }
        }
        check(Facts.export, ["Boards", "setups", "photos", "rides", "routes", "heart rate", "trips", "places", "terms decision",
                             "charges estimated", "several files", "someone you trust"])
        check(Facts.deleting, ["Apple Health", "Watch out of reach", "Files you shared", "older backups"])
        check(Facts.sharing, ["Apple Maps", "National Weather Service", "GitHub Pages", "Cloudflare", "never your exact location",
                              "IP address", "heart rate back", "iPhone backup", "left out"])
        check(Facts.backup, ["heart rate", "Same board, new controller", "stay as they are"])
    }

    @MainActor
    func testSavedCountsReadNaturallyAndLeaveOutTheEmptyBoard() {
        var prefs = Preferences()
        XCTAssertEqual(SavedCounts.lines(prefs, places: 0), ["Nothing saved yet"])
        // Naming a board before pairing one makes a draft.
        prefs.profile.name = "Draft"
        XCTAssertEqual(SavedCounts.lines(prefs, places: 1), ["1 recent place"])
        GarageStore.scope(&prefs, to: UUID())
        prefs.saveSetup(WheelSetup(name: "City", mm: 90, teeth: 66, color: .orange))
        XCTAssertEqual(SavedCounts.lines(prefs, places: 2), ["1 board · 1 setup", "2 recent places"])
        XCTAssertEqual(SavedCounts.lines(prefs, places: 0, saved: 3), ["1 board · 1 setup", "3 saved places"])
    }
}
