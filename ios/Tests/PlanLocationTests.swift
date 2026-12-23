import CoreLocation
import XCTest
@testable import Coastal

@MainActor
final class PlanLocationTests: XCTestCase {
    private final class Manager: CLLocationManager {
        var allowed = true
        override var authorizationStatus: CLAuthorizationStatus { allowed ? .authorizedWhenInUse : .denied }
        override var accuracyAuthorization: CLAccuracyAuthorization { .fullAccuracy }
        override func requestLocation() {}
    }

    private let manager = Manager()
    private let start = PlanPlace(name: "Park", spot: Spot(lat: 39.74, lon: -104.99))
    private let end = PlanPlace(name: "Library", spot: Spot(lat: 39.745, lon: -104.99))

    private func model(clock: @escaping @Sendable () -> Date = { .now }, history: RecentPlaces? = nil) -> PlanModel {
        let suite = UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        var planner = TripPlanner.forArguments(["-plan-sample"])
        planner.now = clock
        planner.maps = MapsPause()
        planner.appleLimit = AppleTransitLimit()
        return PlanModel(planner: planner, defaults: UserDefaults(suiteName: suite)!,
                         locator: PlanLocator(makeManager: { [manager] in manager }), history: history)
    }

    func testRefreshFailureKeepsPlanAndLiveRefreshReady() async throws {
        let clock = TestClock()
        clock.now = .now
        let model = model(clock: { clock.now })
        model.go(to: end)
        model.locator.locationManager(manager, didUpdateLocations: [CLLocation(latitude: start.spot.lat, longitude: start.spot.lon)])
        model.replan(PlanRider())
        let deadline = Date.now.addingTimeInterval(15)
        while model.phase == .planning, Date.now < deadline { await Task.yield() }
        let id = try XCTUnwrap(model.plan?.id), origin = model.origin
        clock.now += PlanModel.planLife + 1
        await model.refreshTimes()
        XCTAssertEqual(model.phase, .locating)
        model.locator.locationManager(manager, didFailWithError: CLError(.locationUnknown))
        XCTAssertEqual(model.phase, .ready)
        XCTAssertTrue(model.usingEarlierLocation)
        await model.refreshTimes()
        XCTAssertEqual(model.plan?.id, id)
        XCTAssertEqual(model.origin, origin)
        model.retry()
        XCTAssertEqual(model.phase, .locating)
        XCTAssertEqual(model.plan?.id, id)
    }

    func testClearDropsManualStartAndCanUseMyLocationBeforeDestination() {
        let model = model()
        model.start(from: start)
        model.clear()
        XCTAssertNil(model.origin)
        model.useMyLocation()
        XCTAssertEqual(model.phase, .locating)
    }

    func testInvalidAndStaleOneShotsFinish() {
        let locator = PlanLocator(makeManager: { self.manager })
        for point in [CLLocation(latitude: 100, longitude: 0),
                      CLLocation(coordinate: start.spot.coordinate, altitude: 0, horizontalAccuracy: -1, verticalAccuracy: 0, timestamp: .now),
                      CLLocation(coordinate: start.spot.coordinate, altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 0,
                                 timestamp: .now.addingTimeInterval(-121))] {
            locator.find()
            locator.locationManager(manager, didUpdateLocations: [point])
            XCTAssertEqual(locator.state, .failed)
        }
    }

    func testDestinationFirstWithoutPermissionAndSwap() {
        manager.allowed = false
        let model = model()
        model.pick(end, asStart: false)
        XCTAssertNil(model.origin)
        XCTAssertEqual(model.locator.state, .idle)
        XCTAssertEqual(model.phase, .empty)
        model.pick(start, asStart: true)
        XCTAssertEqual(model.phase, .planning)
        model.swap()
        XCTAssertEqual(model.origin, end)
        XCTAssertEqual(model.destination, start)
        model.clear()
        model.pick(end, asStart: true)
        XCTAssertEqual(model.recent, [end, start])
        model.clearRecent()
        XCTAssertTrue(model.recent.isEmpty)
    }

    func testRecentPlacesAreLocalAndClearAcrossLaunches() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let history = RecentPlaces(file: folder.appending(path: "recent.json"))
        model(history: history).pick(start, asStart: true)
        let reopened = model(history: history)
        XCTAssertEqual(reopened.recent, [start])
        XCTAssertEqual(reopened.search.region.center.latitude, start.spot.lat, accuracy: 0.001)
        reopened.clearRecent()
        XCTAssertTrue(model(history: history).recent.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.file.path))
    }

    func testMyLocationCanBeTheDestination() {
        let model = model()
        model.useMyLocation(asStart: false)
        model.locator.locationManager(manager, didUpdateLocations: [CLLocation(latitude: end.spot.lat, longitude: end.spot.lon)])
        XCTAssertNil(model.origin)
        XCTAssertEqual(model.destination?.isHere, true)
        model.start(from: start)
        XCTAssertEqual(model.phase, .planning)
        model.swap()
        XCTAssertEqual(model.origin?.isHere, true)
        XCTAssertTrue(model.recent.isEmpty)
    }

    func testOutsidePlansDoNotLoadStreetOrTimetableData() async throws {
        for point in [start.spot, Spot(lat: 52.52, lon: 13.405)] {
            let model = model()
            let to = Spot(lat: point.lat + 0.03, lon: point.lon)
            model.pick(PlanPlace(name: "Park", spot: point), asStart: true)
            model.pick(PlanPlace(name: "Museum", spot: to), asStart: false)
            await model.load()
            XCTAssertNil(model.region)
            XCTAssertEqual(model.search.region.center.latitude, to.lat, accuracy: 0.001)
            model.replan(PlanRider())
            let deadline = Date.now.addingTimeInterval(10)
            while model.phase == .planning, Date.now < deadline { await Task.yield() }
            let plan = try XCTUnwrap(model.plan)
            XCTAssertNil(model.data)
            XCTAssertFalse(plan.busExpired || plan.subwayExpired)
            XCTAssertEqual(Set(plan.options.map(\.id)), ["skate", "walk", "apple"])
            XCTAssertEqual(plan.credit != nil, point == start.spot)
        }
    }

    func testResumedTransitUsesTheStopsRegionEvenWhenThePhoneIsElsewhere() {
        func ride(at spot: Spot) -> TransitRide {
            let stop = TransitStop(index: 0, id: "A", name: "Park", spot: spot, accessible: true, bus: false)
            return TransitRide(route: "1", toward: "", from: stop, to: stop, path: [],
                               scheduledWait: 0, scheduled: 5, wait: 0, minutes: 5)
        }
        XCTAssertNil(RegionPack.transit(for: [ride(at: start.spot)]))
        XCTAssertEqual(RegionPack.transit(for: [ride(at: TripPlanner.sampleStart)])?.id, RegionPack.bundled.id)
    }

    func testDenverReturnForecastUsesLocalMidnight() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Denver"))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-15T21:00:00-07:00"))
        let hours = (0...4).map { offset in
            WeatherHour(date: start + Double(offset * 3600), chance: offset == 2 ? 0.9 : 0, timeZone: zone)
        }
        XCTAssertEqual(RideWeather.assess(hours, from: start, to: start + 1800)?.later, start + 7200)
    }

    func testSilentRequestTimesOut() async {
        let locator = PlanLocator(timeout: .zero, makeManager: { self.manager })
        locator.find()
        let deadline = Date.now.addingTimeInterval(1)
        while locator.state == .finding, Date.now < deadline { await Task.yield() }
        XCTAssertEqual(locator.state, .failed)
    }

    func testReturnResumesUnfinishedRequestAndSettingsGrantRetries() async {
        let model = model()
        model.go(to: end)
        model.close()
        await model.reappeared()
        XCTAssertEqual(model.phase, .locating)
        XCTAssertEqual(model.destination, end)
        manager.allowed = false
        model.locator.locationManagerDidChangeAuthorization(manager)
        guard case .needsStart = model.phase else { return XCTFail("Expected a retry") }
        model.retry()
        XCTAssertEqual(model.phase, .locating)
        model.locator.locationManagerDidChangeAuthorization(manager)
        manager.allowed = true
        await model.reappeared()
        XCTAssertEqual(model.phase, .locating)
    }
}
