import XCTest
@testable import Coastal

final class ReadyTests: XCTestCase {
    @MainActor func testAgreementIsVersionedAndDeclineDoesNotBlockReview() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = RiderAccess(defaults: defaults, arguments: [])
        XCTAssertTrue(access.firstRun)
        XCTAssertFalse(access.allowed)
        access.decide(false)
        let declined = RiderAccess(defaults: defaults, arguments: [])
        XCTAssertFalse(declined.allowed)
        XCTAssertFalse(declined.firstRun)
        let now = Date(timeIntervalSince1970: 1234567)
        declined.decide(true, at: now)
        let saved = RiderAccess(defaults: defaults, arguments: [])
        XCTAssertEqual(saved.decision?.date, now)
        XCTAssertTrue(saved.allowed)
        XCTAssertFalse(saved.firstRun)
        let changed = RiderAccess(defaults: defaults, arguments: [], version: "later")
        XCTAssertFalse(changed.allowed)
        XCTAssertTrue(changed.firstRun)
    }

    @MainActor func testExportKeepsRouteAndSetupWithoutHardwareIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let routes = RouteStore(directory: root, thumbnails: root)
        let peripheral = UUID()
        var prefs = Preferences()
        GarageStore.scope(&prefs, to: peripheral)
        prefs.profile.name = "Harbor"
        prefs.profile.reported = .miniX
        prefs.saveSetup(WheelSetup(name: "Cruise", mm: 90, teeth: 56, color: .orange))
        let ride = try XCTUnwrap(Ride(board: .demo, source: peripheral.uuidString + "/private-pack", setup: prefs.setup, at: .now))
        prefs.rides = [ride]
        var route = RideRoute(rideID: ride.id, start: ride.start)
        route.points = [RoutePoint(time: ride.start, latitude: 1.25, longitude: 2.5, horizontalAccuracy: 5)]
        try routes.save(route)
        let data = try RiderArchive.data(prefs: prefs, recent: [PlanPlace(name: "Pier", spot: Spot(lat: 1, lon: 2))], routes: routes)
        let text = String(decoding: data, as: UTF8.self)
        for word in ["Harbor", "Cruise", "Pier", "latitude", "1.25"] { XCTAssertTrue(text.contains(word)) }
        for word in [peripheral.uuidString, "private-pack", "peripheral", "controllerRecords"] { XCTAssertFalse(text.contains(word)) }
    }

    @MainActor func testDeletionIncludesRecoveryCopiesAndKeepsUnrelatedFiles() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RiderData(support: root, caches: root, defaults: defaults, domain: suite)
        let history = ["Rides.json", "Rides.json.unreadable-old", "Routes/old.journal", "Routes/old.heart.json",
                       "RouteThumbnails/old.png", "trip.json", "Plan/transitComparisons.json"]
        let other = ["Board-\(UUID()).png", "Plan/recent.json", "Timetable/active.json"]
        for name in history + other + ["unrelated"] {
            let file = root.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: file)
        }
        for key in ["inProgress", "garageBackup-old", "paired", "plan.checks"] { defaults.set(true, forKey: key) }
        try store.erase(everything: false)
        for name in history { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: name).path), name) }
        for name in other { XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: name).path), name) }
        XCTAssertNil(defaults.object(forKey: "inProgress"))
        XCTAssertTrue(defaults.bool(forKey: "paired"))
        try store.erase(everything: true)
        for name in other { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: name).path), name) }
        XCTAssertNil(defaults.object(forKey: "garageBackup-old"))
        XCTAssertNil(defaults.object(forKey: "paired"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "unrelated").path))
    }
}
