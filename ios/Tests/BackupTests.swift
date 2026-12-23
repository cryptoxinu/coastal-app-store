import XCTest
@testable import Coastal

@MainActor
final class BackupTests: XCTestCase {
    private func example() throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "backup", withExtension: "json")))
    }

    func testPreviewAndMergeAreIdempotentAndCannotGrantTrust() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let url = root.appending(path: "Rides.json")
        let session = BoardSession(defaults: defaults, ridesURL: url)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: example()) as? [String: Any])
        let id = UUID()
        json["paired"] = id.uuidString
        json["controllerRecords"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([id.uuidString: ControllerRecord(.demo)]))
        json["confirmedLights"] = [id.uuidString]
        json["termsDecision"] = ["allowed": true]
        let backup = try BackupImport(data: JSONSerialization.data(withJSONObject: json))
        let preview = backup.preview(in: session.prefs)
        XCTAssertEqual(preview.boards, 1)
        XCTAssertEqual(preview.setups, 1)
        XCTAssertEqual(preview.rides, 1)
        XCTAssertTrue(session.prefs.profiles.isEmpty)
        let routes = RouteStore(directory: root.appending(path: "Routes"), thumbnails: root.appending(path: "Thumbs"))
        try session.restore(backup, preview: preview, store: routes)
        XCTAssertNil(session.savedID)
        XCTAssertTrue(session.prefs.controllerRecords.isEmpty)
        XCTAssertTrue(session.writable.isEmpty)
        XCTAssertNil(defaults.object(forKey: "confirmedLights"))
        XCTAssertNil(defaults.object(forKey: "termsDecision"))
        XCTAssertEqual(session.prefs.rides.first?.miles ?? 0, 1.8064, accuracy: 0.00001)
        XCTAssertEqual(session.prefs.rides.first?.mode, 1)
        session.prefs.setups[0].name = "Local"
        let second = backup.preview(in: session.prefs)
        XCTAssertEqual(second.skipped, 3)
        XCTAssertEqual(second.rides, 0)
        try session.restore(backup, preview: second, store: routes)
        let reopened = BoardSession(defaults: defaults, ridesURL: url)
        XCTAssertEqual(reopened.prefs.profiles.count, 1)
        XCTAssertEqual(reopened.prefs.setups.map(\.name), ["Local"])
        XCTAssertEqual(reopened.prefs.rides.count, 1)
        reopened.simulateConnection(board: .demo, id: id)
        XCTAssertEqual(reopened.prefs.profiles.count, 2)
        XCTAssertTrue(reopened.transferBoard(try XCTUnwrap(reopened.prefs.profiles.first { $0.name == "Harbor" }).id, on: reopened.linkID))
        XCTAssertEqual(reopened.ownRides.count, 1)
        XCTAssertTrue(reopened.writable.isEmpty)
    }

    func testExportRoundTripKeepsAnExistingRouteAndStillAddsTheRide() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let source = RouteStore(directory: root.appending(path: "Source"), thumbnails: root.appending(path: "SourceThumbs"))
        let destination = RouteStore(directory: root.appending(path: "Target"), thumbnails: root.appending(path: "TargetThumbs"))
        let address = UUID()
        var prefs = Preferences()
        GarageStore.scope(&prefs, to: address)
        prefs.profile.reported = .miniX
        prefs.profile.name = "Weekend"
        prefs.controllerRecords[address.uuidString] = ControllerRecord(.demo)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let ride = try XCTUnwrap(Ride(board: .demo, source: address.uuidString, setup: prefs.setup, at: start))
        prefs.rides = [ride]
        let route = RideRoute(rideID: ride.id, start: start,
                              points: [RoutePoint(time: start, latitude: 0, longitude: 0, horizontalAccuracy: 5)])
        let log = RideLog(rideID: ride.id, start: start, board: [BoardSample(time: start, battery: 82)])
        try source.save(route)
        try source.save(log)
        let exported = try RiderArchive.data(prefs: prefs, recent: [], routes: source).data
        let backup = try BackupImport(data: exported)
        let session = BoardSession(defaults: defaults, ridesURL: root.appending(path: "Rides.json"))
        let preview = backup.preview(in: session.prefs)
        let existing = RideRoute(rideID: ride.id, start: start)
        try destination.save(existing)
        // The ride list was damaged but this file survived. The ride must still come back.
        try session.restore(backup, preview: preview, store: destination)
        XCTAssertEqual(try destination.load(ride.id), existing)
        XCTAssertEqual(try destination.loadLog(ride.id), log)
        XCTAssertEqual(session.prefs.rides.first?.id, ride.id)
        XCTAssertTrue(session.prefs.controllerRecords.isEmpty)
        let roundTrip = try RiderArchive.data(prefs: session.prefs, recent: [], routes: destination).data
        XCTAssertFalse(String(decoding: roundTrip, as: UTF8.self).contains(address.uuidString))
        XCTAssertTrue(try BackupImport(data: roundTrip).preview(in: session.prefs).empty)
    }

    func testExportLeavesOutUnreadableFilesAndCanStillBeImported() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let routes = RouteStore(directory: root.appending(path: "Routes"), thumbnails: root.appending(path: "Thumbs"))
        var prefs = Preferences()
        prefs.profile.reported = .miniX
        // A photo that a phone backup didn't bring along.
        prefs.profile.look = .photo(UUID())
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let ride = try XCTUnwrap(Ride(board: .demo, source: "profile:" + prefs.profile.id.uuidString, setup: prefs.setup, at: start))
        prefs.rides = [ride]
        try routes.save(RideLog(rideID: ride.id, start: start, board: [BoardSample(time: start, battery: 82)]))
        try Data("broken".utf8).write(to: routes.url(for: ride.id))
        let output = try RiderArchive.data(prefs: prefs, recent: [], routes: routes)
        XCTAssertEqual(output.leftOut, 2)
        let preview = try BackupImport(data: output.data).preview(in: Preferences())
        XCTAssertEqual(preview.rides, 1)
        XCTAssertEqual(preview.boards, 1)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: output.data) as? [String: Any])
        let recording = try XCTUnwrap((json["rides"] as? [[String: Any]])?.first)
        XCTAssertNil(recording["route"])
        XCTAssertNotNil(recording["log"], "One broken file doesn't take the others with it")
    }

    func testOptionalPassiveHistoryIsCompatibleWithTheSameBackupVersion() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: example()) as? [String: Any])
        json["passiveHistory"] = ["trips": [], "charges": []]
        let backup = try BackupImport(data: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(backup.preview(in: Preferences()).rides, 1)
    }

    func testRejectsUnsupportedMalformedAndOversizedValues() throws {
        let sample = try XCTUnwrap(String(data: example(), encoding: .utf8))
        for (before, after) in [
            (#""version": 1"#, #""version": 2"#),
            (#""reservePercent": 20"#, #""reservePercent": 99"#),
            (#""mm": 90"#, #""mm": 0"#),
            (#""batteryEnd": 60"#, #""batteryEnd": 101"#),
            (#""ticks": 70000"#, #""ticks": 0"#),
            (#""modeSlot": 2"#, #""modeSlot": 0"#),
            (#""undersideFirst": false"#, #""undersideFirst": false, "photoPNG": "AAAA""#)
        ] {
            XCTAssertThrowsError(try BackupImport(data: Data(sample.replacingOccurrences(of: before, with: after).utf8)), before)
        }
    }
}
