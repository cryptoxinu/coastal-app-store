import XCTest
@testable import Coastal

/// Times are told by the clocks where the trip is, the same way on the iPhone and the Watch.
final class RegionClockTests: XCTestCase {
    typealias F = TransitFixtures
    private let pacific = TimeZone(identifier: "America/Los_Angeles")!

    /// Newer systems put a narrow space before AM.
    private func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }

    func testTheZoneIsNamedOnlyWhenThePhonesClockDiffers() {
        let date = F.at(20261218, "13:45")
        XCTAssertEqual(plain(RegionClock.time(date, in: newYorkZone, phone: newYorkZone)), "1:45 PM")
        XCTAssertEqual(plain(RegionClock.time(date, in: newYorkZone, phone: TimeZone(identifier: "America/Toronto")!)), "1:45 PM",
                       "Another city, the same clock")
        XCTAssertEqual(plain(RegionClock.time(date, in: newYorkZone, phone: pacific)), "1:45 PM EST")
        XCTAssertEqual(plain(RegionClock.hour(F.at(20261218, "15:00"), in: newYorkZone, phone: newYorkZone)), "3 PM")
    }

    func testAnotherDaysDepartureNamesItsDay() {
        func time(_ day: Int32, _ time: String, now: Date) -> String {
            plain(RegionClock.time(F.at(day, time), in: newYorkZone, now: now, phone: newYorkZone))
        }
        let late = F.at(20261218, "23:50")
        XCTAssertEqual(time(20261219, "05:12", now: late), "Sat 5:12 AM")
        XCTAssertEqual(time(20261219, "00:05", now: late), "12:05 AM", "Minutes away: no one takes it for another night's")
        XCTAssertEqual(time(20261218, "18:00", now: F.at(20261218, "08:00")), "6:00 PM", "The same day")
    }

    /// The day is the region's: 10 PM in Los Angeles is already tomorrow in New York.
    func testTheDayIsTheRegionsDay() {
        let now = F.at(20261219, "01:00")
        XCTAssertEqual(plain(RegionClock.time(F.at(20261219, "08:06"), in: newYorkZone, now: now, phone: pacific)), "8:06 AM EST")
    }

    func testTheLockScreenAndTheWatchShowTheSameTime() {
        let now = F.at(20261218, "13:30"), departs = F.at(20261218, "13:45"), arrives = F.at(20261218, "14:15")
        for zone in [newYorkZone, pacific] {
            let run = RideDeparture(departs: departs, arrives: arrives, source: .scheduled, route: "L", toward: "8 Av", run: nil, calls: [], fetched: nil)
            var transit = WatchNav.Transit(line: "L", board: "Bedford Av", exit: "1 Av", stops: 3, stopsLeft: nil, action: "Board",
                                           departs: departs, source: "scheduled")
            transit.zone = zone.identifier
            XCTAssertTrue(transit.rows(stopsLeft: nil).contains(TripTiming.note(run, arriving: false, now: now, in: zone)), zone.identifier)
            transit.action = "Ride"
            transit.arrives = arrives
            XCTAssertTrue(transit.rows(stopsLeft: nil).contains("Arrive " + TripTiming.note(run, arriving: true, now: now, in: zone)), zone.identifier)
        }
    }

    /// An older phone's packet has no zone. The Watch reads it and tells the time by its own clock.
    func testAWatchReadsAPacketWithoutAZone() throws {
        let departs = F.at(20261218, "13:45")
        var transit = WatchNav.Transit(line: "L", board: "Bedford Av", exit: "1 Av", stops: 3, stopsLeft: nil, action: "Board",
                                       departs: departs, source: "scheduled")
        transit.zone = "America/New_York"
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(transit)) as? [String: Any])
        XCTAssertEqual(fields.removeValue(forKey: "zone") as? String, "America/New_York")
        let old = try JSONDecoder().decode(WatchNav.Transit.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertNil(old.zone)
        XCTAssertTrue(old.rows(stopsLeft: nil).contains("\(departs.formatted(date: .omitted, time: .shortened)) · scheduled"))
    }
}
