import CoreLocation
import XCTest
@testable import Coastal

@MainActor
final class PlanLocationTests: XCTestCase {
    private final class Manager: CLLocationManager {
        var allowed = true
        var undecided = false
        var reduced = false
        var prompts = 0
        override func requestWhenInUseAuthorization() { prompts += 1 }
        override var authorizationStatus: CLAuthorizationStatus { undecided ? .notDetermined : allowed ? .authorizedWhenInUse : .denied }
        override var accuracyAuthorization: CLAccuracyAuthorization { reduced ? .reducedAccuracy : .fullAccuracy }
        var asks = 0
        override func requestLocation() { asks += 1 }
    }

    private let manager = Manager()
    private let start = PlanPlace(name: "Park", spot: Spot(lat: 39.74, lon: -104.99))
    private let end = PlanPlace(name: "Library", spot: Spot(lat: 39.745, lon: -104.99))

    private func model(clock: @escaping @Sendable () -> Date = { .now }, history: RecentPlaces? = nil, routes: (any RouteSource)? = nil,
                       load: (@Sendable (RegionPack) async -> PlanData)? = nil) -> PlanModel {
        let suite = UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        var planner = TripPlanner.forArguments(["-plan-sample"])
        if let routes { planner.routes = routes }
        if let load { planner.loadPack = load }
        planner.now = clock
        planner.maps = MapsPause()
        planner.appleLimit = AppleTransitLimit()
        return PlanModel(planner: planner, defaults: UserDefaults(suiteName: suite)!,
                         locator: PlanLocator(makeManager: { [manager] in manager }), history: history)
    }

    private func fix(_ model: PlanModel, _ place: PlanPlace) {
        model.locator.locationManager(manager, didUpdateLocations: [CLLocation(latitude: place.spot.lat, longitude: place.spot.lon)])
    }

    private func plan(_ model: PlanModel) async throws {
        model.replan(PlanRider())
        let deadline = Date.now.addingTimeInterval(15)
        while model.phase == .planning, Date.now < deadline { await Task.yield() }
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNotNil(model.plan)
    }

    func testPermissionTimeDoesNotCountTowardFixDeadline() async {
        manager.undecided = true
        let locator = PlanLocator(timeout: .milliseconds(20), makeManager: { self.manager })
        locator.find()
        locator.locationManagerDidChangeAuthorization(manager)
        XCTAssertFalse(locator.deadlineRunning)
        manager.undecided = false
        locator.locationManagerDidChangeAuthorization(manager)
        XCTAssertTrue(locator.deadlineRunning)
        let limit = Date.now + 1
        while locator.state == .finding, Date.now < limit { await Task.yield() }
        XCTAssertEqual(locator.state, .failed)
    }

    func testActivationDuringLoadingDiscardsTheOldTimetable() async {
        actor Fixture {
            var loads = 0
            func load() -> PlanData {
                loads += 1
                if loads == 1 { TimetableStore.noteActivation() }
                return PlanData(streets: nil, terrain: nil, transit: nil, subwayExpired: loads == 1, busExpired: false)
            }
        }
        let fixture = Fixture()
        let model = model(load: { _ in await fixture.load() })
        model.start(from: PlanPlace(name: "Park", spot: TripPlanner.sampleStart))
        await model.load()
        XCTAssertEqual(model.data?.subwayExpired, false)
        let count = await fixture.loads
        XCTAssertEqual(count, 2)
    }

    func testNewYorkStreetOutageKeepsThePreviousSkateEvenWithTimetableRoutes() async throws {
        struct Outage: RouteSource {
            func routes(from: Spot, to: Spot, walking: Bool) async throws -> [PlannedRoute] {
                guard from == TripPlanner.sampleStart else { throw PlanFailure.offline }
                return [PlannedRoute(path: [from, to], miles: from.miles(to: to), notices: [])]
            }
        }
        let noon = try XCTUnwrap(TripPlanner.pinnedTime("12:00", today: .now))
        let model = model(clock: { noon }, routes: Outage())
        model.go(to: PlanPlace(name: "Bryant Park", spot: Spot(lat: 40.7536, lon: -73.9832)))
        fix(model, PlanPlace(name: "Park", spot: TripPlanner.sampleStart))
        try await plan(model)
        let original = try XCTUnwrap(model.plan)
        XCTAssertTrue(original.options.contains { $0.kind == .skate })
        XCTAssertFalse(original.rides.isEmpty)
        model.refresh()
        fix(model, PlanPlace(name: "Near the park", spot: Spot(lat: 40.7149, lon: -73.9681)))
        try await plan(model)
        XCTAssertTrue(model.usingEarlierLocation)
        XCTAssertEqual(model.plan?.id, original.id)
        XCTAssertEqual(model.origin?.spot, TripPlanner.sampleStart)
    }

    func testEarlierFixSurvivesNewDestinationThenSwapWhenLocationFails() async throws {
        let clock = TestClock()
        clock.now = .now
        let model = model(clock: { clock.now })
        model.useMyLocation()
        fix(model, start)
        clock.now += 120
        model.go(to: end)
        for swapped in [false, true] {
            if swapped { model.swap() }
            XCTAssertEqual(model.phase, .locating)
            model.locator.locationManager(manager, didFailWithError: CLError(.locationUnknown))
            XCTAssertEqual((swapped ? model.destination : model.origin)?.spot, start.spot)
            XCTAssertTrue(model.usingEarlierLocation)
            try await plan(model)
            XCTAssertEqual(swapped ? model.origin : model.destination, end)
        }
    }

    func testFixWhileResolvingDoesNotCancelTheChosenPlace() async {
        let model = model()
        model.go(to: end)
        model.choose(asStart: true, find: { self.start }, done: { _ in })
        fix(model, end)
        let limit = Date.now + 2
        while model.resolving, Date.now < limit { await Task.yield() }
        XCTAssertEqual(model.origin, start)
    }

    func testCorruptHistoryIsKeptAsideAndNewSelectionsStillSave() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let history = RecentPlaces(file: folder.appending(path: "recent.json"))
        try history.save([start])
        let bad = Data("incomplete".utf8)
        try bad.write(to: history.file)
        let reopened = model(history: history)
        XCTAssertNil(reopened.recentProblem)
        reopened.pick(end, asStart: true)
        XCTAssertEqual(model(history: history).recent, [end])
        XCTAssertEqual(try Data(contentsOf: history.unreadable), bad)
        reopened.clearRecent()
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.unreadable.path))
    }

    func testFirstPermissionPromptIsOnlyOnTapAndPreciseLocationIsExplained() {
        manager.undecided = true
        let model = model()
        model.go(to: end)
        XCTAssertTrue(model.canChooseLocation)
        XCTAssertEqual(manager.prompts, 0)
        XCTAssertEqual(model.phase, .empty)
        model.useMyLocation()
        model.locator.locationManagerDidChangeAuthorization(manager)
        XCTAssertEqual(manager.prompts, 1)
        XCTAssertEqual(model.phase, .locating)
        manager.undecided = false
        manager.reduced = true
        model.locator.locationManagerDidChangeAuthorization(manager)
        guard case .needsStart(let reason) = model.phase else { return XCTFail("Expected a retry") }
        XCTAssertTrue(reason.contains("Precise Location"))
    }

    func testNewEndpointsAndSwapRecheckAnOldFixOnEitherSide() {
        let clock = TestClock()
        clock.now = .now
        let model = model(clock: { clock.now })
        model.useMyLocation()
        fix(model, start)
        clock.now += 90
        model.go(to: end)
        XCTAssertEqual(model.phase, .locating)
        XCTAssertNil(model.origin)
        fix(model, start)
        clock.now += 90
        model.swap()
        XCTAssertEqual(model.phase, .locating)
        XCTAssertFalse(model.locatingStart)
        XCTAssertEqual(model.origin, end)
        fix(model, start)
        clock.now += 90
        model.start(from: end)
        XCTAssertEqual(model.phase, .locating)
        XCTAssertFalse(model.locatingStart)
    }

    func testSwapWhileFindingAndLateFixAfterEditing() {
        let model = model()
        model.go(to: end)
        model.swap()
        XCTAssertEqual(model.origin, end)
        XCTAssertEqual(model.phase, .locating)
        XCTAssertFalse(model.locatingStart)
        model.go(to: start)
        fix(model, end)
        XCTAssertEqual(model.destination, start)
        XCTAssertEqual(model.phase, .planning)
    }

    func testFailedReplacementOfTypedStartDoesNotCallItAnEarlierFix() async throws {
        let model = model()
        model.start(from: start)
        model.go(to: end)
        try await plan(model)
        model.useMyLocation()
        model.locator.locationManager(manager, didFailWithError: CLError(.locationUnknown))
        XCTAssertNil(model.plan)
        XCTAssertNil(model.origin)
        XCTAssertFalse(model.usingEarlierLocation)
        XCTAssertEqual(model.destination, end)
    }

    func testFailedReplacementRouteKeepsBothThePlanAndItsOrigin() async throws {
        let model = model()
        model.go(to: end)
        fix(model, start)
        try await plan(model)
        let earlier = model.origin, id = model.plan?.id
        for place in [end, PlanPlace(name: "Far", spot: Spot(lat: 52.52, lon: 13.405))] {
            model.refresh()
            fix(model, place)
            XCTAssertEqual(model.origin, earlier)
            try await plan(model)
            XCTAssertEqual(model.plan?.id, id)
            XCTAssertEqual(model.origin, earlier)
            XCTAssertTrue(model.usingEarlierLocation)
        }
        // A retry while a replacement is being planned must discard its pending location.
        model.retry()
        fix(model, PlanPlace(name: "West", spot: Spot(lat: 39.738, lon: -105.01)))
        XCTAssertEqual(model.phase, .planning)
        model.replan(PlanRider())
        model.retry()
        XCTAssertEqual(model.phase, .locating)
        XCTAssertEqual(model.plan?.id, id)
        let moved = PlanPlace(name: "Next block", spot: Spot(lat: 39.738, lon: -104.99))
        fix(model, moved)
        try await plan(model)
        XCTAssertEqual(model.origin?.spot, moved.spot)
        XCTAssertNotEqual(model.plan?.id, id)
        XCTAssertFalse(model.usingEarlierLocation)
    }

    func testRefreshDoesNotCancelPlaceLookup() async throws {
        let clock = TestClock()
        clock.now = .now
        let model = model(clock: { clock.now })
        model.go(to: end)
        fix(model, start)
        try await plan(model)
        clock.now += PlanModel.planLife + 1
        var answered = false
        model.choose(asStart: true, find: { self.start }, done: { _ in answered = true })
        await model.refreshTimes()
        let limit = Date.now.addingTimeInterval(2)
        while model.resolving, Date.now < limit { await Task.yield() }
        XCTAssertTrue(answered)
        XCTAssertEqual(model.origin, start)
    }

    func testUnreadableRecentPlacesAreRetriedBeforeAnEdit() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        let history = RecentPlaces(file: folder.appending(path: "recent.json"))
        try FileManager.default.createDirectory(at: history.file, withIntermediateDirectories: true)
        let afterUnlock = model(history: history)
        let reopened = model(history: history)
        XCTAssertNotNil(reopened.recentProblem)
        try FileManager.default.removeItem(at: history.file)
        try history.save([start])
        await afterUnlock.reappeared()
        XCTAssertNil(afterUnlock.recentProblem)
        XCTAssertEqual(afterUnlock.recent, [start])
        reopened.pick(end, asStart: true)
        XCTAssertEqual(model(history: history).recent, [end, start])
    }

    func testCrossingBoundaryDropsRegionalData() async {
        let model = model()
        model.start(from: PlanPlace(name: "West", spot: Spot(lat: 40.75, lon: -74.255)))
        XCTAssertNotNil(model.region)
        model.go(to: PlanPlace(name: "Across", spot: Spot(lat: 40.75, lon: -74.265)))
        await model.load()
        XCTAssertNil(model.region)
        XCTAssertNil(model.data)
        model.replan(PlanRider())
        let limit = Date.now.addingTimeInterval(10)
        while model.phase == .planning, Date.now < limit { await Task.yield() }
        XCTAssertEqual(Set(model.plan?.options.map(\.id) ?? []), ["skate", "walk", "apple"])
    }

    func testLongWalkIsOfferedButNeverRecommended() {
        let move = TransitMove(from: start.spot, to: end.spot, toward: "", miles: 3, minutes: 60, walking: true)
        let walk = TripOption(id: "walk", kind: .walk, draft: Itinerary(steps: [.move(move)], extraFares: 0))
        let window = TripWindow(hours: [], start: start.spot, end: end.spot, estimate: 60)
        var plan = TripPlan(detailed: [walk], compared: [], window: window, credit: nil, created: .now,
                            subwayExpired: false, busExpired: false)
        plan.update(PlanRider(), mode: nil, live: LiveTransit(), at: .now)
        XCTAssertNil(plan.best)
        XCTAssertEqual(plan.options.first?.id, "walk")
        let board = TransitMove(from: start.spot, to: end.spot, toward: "", miles: 3, minutes: 10)
        let skate = TripOption(id: "skate", kind: .skate, draft: Itinerary(steps: [.move(board)], extraFares: 0))
        XCTAssertTrue(TripScore.reason(skate, among: [skate] + plan.options, TripContext()).hasSuffix("faster than walking."))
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
        let locator = PlanLocator(timeout: .milliseconds(20), makeManager: { self.manager })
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

    // MARK: A fix good enough to name the street

    func testARoughOrOldFixIsNotMyLocation() {
        let locator = PlanLocator(timeout: .seconds(60), makeManager: { self.manager })
        locator.find()
        locator.locationManagerDidChangeAuthorization(manager)
        func fix(accuracy: Double, age: Double) {
            locator.locationManager(manager, didUpdateLocations: [CLLocation(
                coordinate: start.spot.coordinate, altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: Date.now - age)])
        }
        let asked = manager.asks
        fix(accuracy: 500, age: 0)
        XCTAssertEqual(locator.state, .finding, "500 m can be streets away")
        fix(accuracy: 10, age: 60)
        XCTAssertEqual(locator.state, .finding, "A minute ago can be streets away")
        XCTAssertEqual(manager.asks, asked + 2, "Asked again each time")
        fix(accuracy: 10, age: 0)
        XCTAssertEqual(locator.state, .found(start.spot))
    }

    func testOnlyRoughFixesKeepThePreviousPlansStart() async throws {
        let model = model()
        model.go(to: end)
        fix(model, start)
        try await plan(model)
        model.refresh()
        model.locator.locationManager(manager, didUpdateLocations: [CLLocation(
            coordinate: end.spot.coordinate, altitude: 0, horizontalAccuracy: 1500, verticalAccuracy: -1, timestamp: .now)])
        XCTAssertEqual(model.locator.state, .finding)
        model.locator.locationManager(manager, didFailWithError: CLError(.locationUnknown))
        XCTAssertEqual(model.origin?.spot, start.spot)
        XCTAssertTrue(model.usingEarlierLocation)
    }
}
