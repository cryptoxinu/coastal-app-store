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

    private var defaults: UserDefaults!

    private func session(with rides: [Ride], routes: RouteStore = .shared) throws -> (BoardSession, () -> BoardSession) {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        self.defaults = defaults
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let url = root.appending(path: "Garage/Rides.json")
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        session.prefs.rides = rides
        return (session, {
            BoardSession(defaults: defaults, routes: RouteRecorder(store: routes), ridesURL: url, protectedDataAvailable: { true })
        })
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

    /// Killed after the deletion was saved and before the ride's own copy and its files went.
    func testAKillDuringADeletionNeverBringsTheRideBack() throws {
        let routes = store()
        let (board, reopen) = try session(with: [], routes: routes)
        board.simulateConnection(board: .demo, id: UUID())
        board.beginRide()
        try lock("Garage", true)
        board.endRide()
        let pending = try XCTUnwrap(board.prefs.rides.first)
        let copy = try XCTUnwrap(defaults.data(forKey: "inProgress"))
        try lock("Garage", false)
        XCTAssertTrue(board.deleteRide(pending.id))
        defaults.set(copy, forKey: "inProgress")
        defaults.set(true, forKey: "inProgressEnded")
        try routes.save(RideRoute(rideID: pending.id, start: pending.start))

        let relaunched = reopen()
        XCTAssertTrue(relaunched.prefs.rides.isEmpty)
        XCTAssertFalse(relaunched.archivePending)
        XCTAssertNil(defaults.data(forKey: "inProgress"))
        XCTAssertNil(try routes.load(pending.id), "Its route goes too")
        XCTAssertTrue(reopen().prefs.rides.isEmpty)
    }

    /// The same kill, and the history can't be read at the next launch until the phone is unlocked.
    func testALockedHistoryNeverBringsADeletedRideBack() throws {
        let other = try ride(), gone = try ride(), routes = store()
        let (board, reopen) = try session(with: [other], routes: routes)
        board.deletions.add(gone)
        defaults.set(try JSONEncoder().encode(gone), forKey: "inProgress")
        defaults.set(true, forKey: "inProgressEnded")
        try routes.save(RideRoute(rideID: gone.id, start: gone.start))
        let history = root.appending(path: "Garage/Rides.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: history.path)
        let relaunched = reopen()
        XCTAssertTrue(relaunched.historyUnavailable)
        XCTAssertTrue(relaunched.prefs.rides.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: history.path)
        relaunched.retryRideStorage()
        XCTAssertEqual(relaunched.prefs.rides, [other])
        XCTAssertNil(try routes.load(gone.id))
        XCTAssertEqual(reopen().prefs.rides, [other])
    }

    /// Killed before anything of the deletion was saved: the ride and its route are both still there.
    func testADeletionThatWasNeverSavedLeavesTheRideAndItsRoute() throws {
        let only = try ride(), routes = store()
        let (board, reopen) = try session(with: [only], routes: routes)
        try routes.save(RideRoute(rideID: only.id, start: only.start))
        board.deletions.add(only)
        let relaunched = reopen()
        XCTAssertEqual(relaunched.prefs.rides, [only])
        XCTAssertNotNil(try routes.load(only.id))
        XCTAssertTrue(relaunched.deletions.entries.isEmpty)
    }

    func testAFailedDeletionIsNotRemembered() throws {
        let only = try ride()
        let (board, _) = try session(with: [only])
        try lock("Garage", true)
        XCTAssertFalse(board.deleteRide(only.id))
        XCTAssertTrue(board.deletions.entries.isEmpty)
        try lock("Garage", false)
        XCTAssertTrue(board.deleteRide(only.id))
        XCTAssertEqual(board.deletions.entries.map(\.id), [only.id])
    }

    /// The Watch sends heart rate once, and it can arrive long after its ride was deleted.
    func testHeartRateOfADeletedRideIsNeverKept() throws {
        let routes = store()
        // A whole second, so the date reads back from the file exactly as it was.
        let start = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - 600).rounded())
        var recorder = HeartRateRecorder(start: start)
        for second in 0..<600 { recorder.add(120, at: start.addingTimeInterval(Double(second))) }
        let trace = try XCTUnwrap(recorder.trace)
        for named in [true, false] {
            var gone = try ride()
            gone.start = start
            gone.end = start.addingTimeInterval(600)
            let (board, reopen) = try session(with: [gone], routes: routes)
            board.prefs.watchLayout.showsHeartRate = true
            let payload = WatchHeartRate(rideStart: named ? gone.start : nil, trace: trace)
            // Waiting when the ride is deleted, beside another ride's that no health choice allows yet.
            let earlier = start.addingTimeInterval(-7200)
            let kept = WatchHeartRate(rideStart: earlier, trace: HeartRateTrace(start: earlier, bpm: trace.bpm))
            try routes.saveHeartRateInbox([kept, payload])
            XCTAssertEqual(board.deleteRide(gone.id, files: routes), .done)
            XCTAssertEqual(routes.loadHeartRateInbox(), [kept], "named: \(named)")
            // Killed before the waiting readings went: the next launch drops them, whatever the health choice.
            try routes.saveHeartRateInbox([kept, payload])
            XCTAssertTrue(reopen().forgetWaitingHeartRate(store: routes))
            XCTAssertEqual(routes.loadHeartRateInbox(), [kept], "named: \(named)")
            // A locked phone keeps them, and the rider hears so.
            try routes.saveHeartRateInbox([kept, payload])
            try lock("Routes", true)
            XCTAssertFalse(board.deleteFiles(of: gone.id, in: routes), "named: \(named)")
            try lock("Routes", false)
            XCTAssertTrue(board.deleteFiles(of: gone.id, in: routes))
            try routes.saveHeartRateInbox([])
            // Arriving after it, and after a relaunch.
            board.receiveHeartRate(payload, store: routes)
            XCTAssertTrue(routes.loadHeartRateInbox().isEmpty, "named: \(named)")
            reopen().receiveHeartRate(payload, store: routes)
            XCTAssertTrue(routes.loadHeartRateInbox().isEmpty, "named: \(named)")
        }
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
