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

    private func model() -> PlanModel {
        let suite = UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return PlanModel(planner: .forArguments(["-plan-sample"]), defaults: UserDefaults(suiteName: suite)!,
                         locator: PlanLocator(makeManager: { self.manager }))
    }

    func testRefreshFailureKeepsPlanAndLiveRefreshReady() async throws {
        let model = model()
        model.go(to: end)
        model.locator.locationManager(manager, didUpdateLocations: [CLLocation(latitude: start.spot.lat, longitude: start.spot.lon)])
        model.locationChanged()
        model.replan(PlanRider())
        let deadline = Date.now.addingTimeInterval(15)
        while model.phase == .planning, Date.now < deadline { await Task.yield() }
        let id = try XCTUnwrap(model.plan?.id), origin = model.origin
        model.refresh()
        model.locator.locationManager(manager, didFailWithError: CLError(.locationUnknown))
        model.locationChanged()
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

    func testMyLocationCanBeTheDestination() {
        let model = model()
        model.useMyLocation(asStart: false)
        model.locator.locationManager(manager, didUpdateLocations: [CLLocation(latitude: end.spot.lat, longitude: end.spot.lon)])
        model.locationChanged()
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
        model.locationChanged()
        guard case .needsStart = model.phase else { return XCTFail("Expected a retry") }
        model.retry()
        XCTAssertEqual(model.phase, .locating)
        model.locator.locationManagerDidChangeAuthorization(manager)
        model.locationChanged()
        manager.allowed = true
        await model.reappeared()
        XCTAssertEqual(model.phase, .locating)
    }
}
