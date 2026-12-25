import XCTest
@testable import Coastal

final class RegionalTransitTests: XCTestCase {
    private let embarcadero = Spot(lat: 37.792762, lon: -122.397037)
    private let montgomery = Spot(lat: 37.789213, lon: -122.401642)

    func testBARTLinesAreNamedTheWayRidersSayThem() {
        XCTAssertEqual(["Blue-S", "Yellow-N", "L", "6X", "Bx12-SBS"].map(TransitMap.name), ["Blue", "Yellow", "L", "6", "Bx12-SBS"])
    }

    func testRegionalResourcesAndCrossCountryTrip() throws {
        let sf = try XCTUnwrap(RegionPack.covering(embarcadero, to: montgomery))
        XCTAssertEqual(sf.id, "sf")
        XCTAssertEqual(sf.timeZone.identifier, "America/Los_Angeles")
        XCTAssertNil(sf.streets)
        XCTAssertNil(sf.elevation)
        XCTAssertEqual(sf.live is BARTTransit, RelayTransit.configured != nil)
        XCTAssertNotEqual(sf.cache, RegionPack.bundled.cache)
        XCTAssertEqual(sf.updates?.lastPathComponent, "sf")
        let brooklyn = Spot(lat: 40.7173, lon: -73.9569)
        XCTAssertNil(RegionPack.covering(brooklyn, to: embarcadero))
        XCTAssertNil(RegionPack.covering(embarcadero, to: brooklyn))
    }

    func testPacificServiceDayWhilePhoneIsInTokyoAndAtSpringChange() throws {
        let sf = try XCTUnwrap(RegionPack.covering(embarcadero))
        var phone = Calendar(identifier: .gregorian)
        phone.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let date = try XCTUnwrap(phone.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 15)))
        XCTAssertEqual(ServiceDay(containing: date, calendar: sf.calendar).value, 20261222)
        let spring = ServiceDay(value: 20270314)
        let start = spring.origin(in: sf.calendar)
        XCTAssertEqual(sf.calendar.component(.hour, from: start), 23)
        XCTAssertEqual(start.timeIntervalSince(spring.adding(-1).origin(in: sf.calendar)), 23 * 3600)
    }

    func testOvernightBARTAndSyntheticMuniConnection() throws {
        let sf = try XCTUnwrap(RegionPack.covering(embarcadero))
        let name = try XCTUnwrap(sf.transitParts[.subway])
        let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "ctt.z")
            ?? Bundle.main.url(forResource: name, withExtension: "ctt.z", subdirectory: "Timetable"))
        let bart = try Timetable.load(url: url, generation: "bart")
        // BART trip 1965218 on Tuesday runs into Wednesday, stopping at EMBR at 24:20.
        let midnight = ServiceDay(value: 20261223).origin(in: sf.calendar)
        var bus = TimetableWriter(part: .bus, firstDay: 20261222, dayCount: 2)
        let start = Spot(lat: 37.800, lon: -122.435)
        bus.stop("A", "Start", start.lat, start.lon, bus: true)
        bus.stop("B", "Transfer", embarcadero.lat, embarcadero.lon, bus: true)
        let route = bus.route("Test Muni", bus: true)
        let service = bus.service([20261223])
        bus.patterns = [.init(route: route, stops: [0, 1], headsign: "Transfer",
                              trips: [TimetableWriter.trip(300, gaps: [300], headsign: "Transfer", service: service)])]
        let surface = try Timetable(data: bus.data(), generation: "synthetic")
        let map = try XCTUnwrap(TransitMap(parts: [bart, surface], at: midnight, calendar: sf.calendar))
        let run = try XCTUnwrap(map.network.runs(route: "Yellow-S", from: "EMBR", to: "MONT", bus: false,
                                                after: midnight + 60, limit: 1).first)
        XCTAssertEqual(run.departs, midnight + 1200)
        XCTAssertEqual(run.arrives, midnight + 1260)
        XCTAssertEqual(run.run?.day.value, 20261222)
        let trip = try XCTUnwrap(map.find(TransitQuery(from: start, to: montgomery, date: midnight,
                                                      skating: false, hops: false, reach: 0.1)))
        XCTAssertEqual(trip.rides.map(\.bus), [true, false])
        XCTAssertEqual(trip.rides.last?.from.id, "EMBR")
    }
}
