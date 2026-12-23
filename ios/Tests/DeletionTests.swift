import XCTest
@testable import Coastal

/// Deleting a ride or its route either happens or says it didn't.
@MainActor
final class DeletionTests: XCTestCase {
    private var root = URL.temporaryDirectory

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "deletion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "Garage"), withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for name in ["Garage", "Routes"] { try? lock(name, false) }
        try? FileManager.default.removeItem(at: root)
    }

    /// A locked folder keeps its files, as a locked phone does.
    private func lock(_ name: String, _ locked: Bool, mode: Int = 0o555) throws {
        try FileManager.default.setAttributes([.posixPermissions: locked ? mode : 0o755], ofItemAtPath: root.appending(path: name).path)
    }

    private func store() -> RouteStore {
        RouteStore(directory: root.appending(path: "Routes"), thumbnails: root.appending(path: "Thumbs"))
    }

    private func session(with rides: [Ride]) throws -> (BoardSession, () -> BoardSession) {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let url = root.appending(path: "Garage/Rides.json")
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        session.prefs.rides = rides
        return (session, { BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }) })
    }

    private func ride() throws -> Ride {
        try XCTUnwrap(Ride(board: .demo, source: "sample", setup: Setup(model: .miniX), at: .now))
    }

    func testARouteThatCannotBeDeletedIsReported() throws {
        let routes = store(), id = UUID()
        XCTAssertTrue(routes.deleteAllRoutes(), "No folder yet: nothing to delete")
        try routes.save(RideRoute(rideID: id, start: .now))
        try lock("Routes", true)
        XCTAssertFalse(routes.deleteRoute(id))
        XCTAssertFalse(routes.delete(id))
        XCTAssertFalse(routes.deleteAllRoutes())
        XCTAssertNotNil(try routes.load(id))
        try lock("Routes", true, mode: 0o000)
        XCTAssertFalse(routes.deleteAllRoutes(), "A folder it can't read isn't an empty one")
        try lock("Routes", false)
        XCTAssertTrue(routes.deleteAllRoutes())
        XCTAssertNil(try routes.load(id))
    }

    func testDeleteAllRoutesOnlyClaimsWhatItDid() async throws {
        let routes = store(), id = UUID(), legacy = root.appending(path: "none.json")
        try routes.save(RideRoute(rideID: id, start: .now))
        try lock("Routes", true)
        let failed = await Garage.deleteLocationHistory(routes: routes, legacyFile: legacy)
        XCTAssertFalse(failed)
        try lock("Routes", false)
        let done = await Garage.deleteLocationHistory(routes: routes, legacyFile: legacy)
        XCTAssertTrue(done)
        XCTAssertNil(try routes.load(id))
    }

    func testARideKeepsItsRouteWhenTheHistoryCannotBeSaved() throws {
        let first = try ride(), second = try ride(), routes = store()
        let (board, reopen) = try session(with: [first, second])
        try routes.save(RideRoute(rideID: first.id, start: first.start))
        try lock("Garage", true)
        XCTAssertEqual(board.deleteRide(first.id, files: routes), .notSaved)
        XCTAssertEqual(board.prefs.rides, [first, second], "Still in the list")
        XCTAssertNotNil(try routes.load(first.id), "With its route")
        try lock("Garage", false)
        XCTAssertEqual(reopen().prefs.rides, [first, second])
        XCTAssertEqual(board.deleteRide(first.id, files: routes), .done)
        XCTAssertNil(try routes.load(first.id))
        XCTAssertEqual(reopen().prefs.rides, [second])
    }

    /// A finished ride keeps its own copy until the history is saved. Deleting the ride takes that copy too.
    func testARideThatCouldNotBeSavedStaysDeleted() throws {
        let (board, reopen) = try session(with: [])
        board.simulateConnection(board: .demo, id: UUID())
        board.beginRide()
        try lock("Garage", true)
        board.endRide()
        XCTAssertTrue(board.archivePending)
        let pending = try XCTUnwrap(board.prefs.rides.first)
        XCTAssertEqual(board.deleteRide(pending.id, files: store()), .notSaved)
        try lock("Garage", false)
        XCTAssertEqual(board.deleteRide(pending.id, files: store()), .done)
        XCTAssertFalse(board.archivePending)
        XCTAssertTrue(reopen().prefs.rides.isEmpty)
    }

    func testARouteLeftBehindByADeletedRideCanBeDeletedAgain() throws {
        let only = try ride(), routes = store()
        let (board, reopen) = try session(with: [only])
        try routes.save(RideRoute(rideID: only.id, start: only.start))
        try lock("Routes", true)
        XCTAssertEqual(board.deleteRide(only.id, files: routes), .filesLeft)
        XCTAssertTrue(reopen().prefs.rides.isEmpty)
        XCTAssertFalse(routes.delete(only.id))
        try lock("Routes", false)
        XCTAssertTrue(routes.delete(only.id))
        XCTAssertNil(try routes.load(only.id))
    }
}
