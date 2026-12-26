import UIKit
import XCTest
@testable import Coastal

extension RiderArchive {
    /// An export that fits in one file.
    static func data(prefs: Preferences, recent: [PlanPlace], saved: [SavedPlace] = [], routes: RouteStore = .shared) throws -> (data: Data, leftOut: Int) {
        var files: [Data] = []
        let leftOut = try export(prefs, recent: recent, saved: saved, routes: routes) { files.append($0) }
        XCTAssertEqual(files.count, 1)
        return (try XCTUnwrap(files.first), leftOut)
    }
}

@MainActor
final class BackupTests: XCTestCase {
    private func example() throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "backup", withExtension: "json")))
    }

    func testPreviewAndMergeAreIdempotentAndCannotGrantTrust() async throws {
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
        try await session.restore(backup, preview: preview, store: routes)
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
        try await session.restore(backup, preview: second, store: routes)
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

    func testExportRoundTripKeepsAnExistingRouteAndStillAddsTheRide() async throws {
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
        try await session.restore(backup, preview: preview, store: destination)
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

    private func picture(side: CGFloat) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
    }

    private func session(_ name: String, in root: URL) throws -> BoardSession {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return BoardSession(defaults: defaults, ridesURL: root.appending(path: name + "/Rides.json"), protectedDataAvailable: { true })
    }

    func testALargeExportComesInPartsThatEachImportAlone() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var photos = [UUID()]
        defer {
            for photo in photos { try? FileManager.default.removeItem(at: BoardPhoto.file(photo)) }
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: BoardPhoto.file(photos[0]).deletingLastPathComponent(), withIntermediateDirectories: true)
        try picture(side: 8).write(to: BoardPhoto.file(photos[0]))
        let source = RouteStore(directory: root.appending(path: "Source"), thumbnails: root.appending(path: "SourceThumbs"))
        var prefs = Preferences()
        prefs.profile = BoardProfile(id: prefs.selected, reported: .miniX, name: "Day", look: .photo(photos[0]))
        prefs.saveSetup(WheelSetup(name: "City", mm: 90, teeth: 66, color: .orange))
        prefs.profiles.append(BoardProfile(id: UUID(), reported: .plus, name: "Night"))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        prefs.rides = try (0..<12).map { index in
            let ride = try XCTUnwrap(Ride(board: .demo, source: prefs.profiles[index % 2].historyKey, setup: prefs.setup,
                                          at: start.addingTimeInterval(Double(-index) * 3600)))
            try source.save(RideLog(rideID: ride.id, start: ride.start,
                                    board: (0..<100).map { BoardSample(time: ride.start.addingTimeInterval(Double($0)), battery: 82) }))
            return ride
        }
        let whole = try RiderArchive.data(prefs: prefs, recent: [], routes: source).data
        let limit = whole.count / 4
        var parts: [Data] = []
        XCTAssertEqual(try RiderArchive.export(prefs, recent: [], routes: source, limit: limit) { parts.append($0) }, 0)
        XCTAssertGreaterThan(parts.count, 3)
        XCTAssertTrue(parts.allSatisfy { $0.count <= limit }, "\(parts.map(\.count)) over \(limit)")

        // Any one of them, on a new phone.
        for (index, part) in parts.enumerated() {
            let alone = try session("Alone\(index)", in: root)
            let backup = try BackupImport(data: part), preview = backup.preview(in: alone.prefs)
            try await alone.restore(backup, preview: preview, store: RouteStore(directory: root.appending(path: "Routes\(index)"), thumbnails: root.appending(path: "Thumbs\(index)")))
            photos += alone.prefs.profiles.compactMap(\.look.photoID)
            XCTAssertEqual(alone.prefs.rides.count, preview.rides)
            XCTAssertGreaterThan(preview.rides + preview.boards, 0)
            let boards = Set(alone.prefs.profiles.map(\.historyKey))
            XCTAssertTrue(alone.prefs.rides.allSatisfy { boards.contains($0.source) }, "Each ride comes with its board")
        }

        // All of them, in the wrong order.
        let target = RouteStore(directory: root.appending(path: "Target"), thumbnails: root.appending(path: "TargetThumbs"))
        let together = try session("Together", in: root)
        for part in parts.reversed() {
            let backup = try BackupImport(data: part)
            try await together.restore(backup, preview: backup.preview(in: together.prefs), store: target)
        }
        photos += together.prefs.profiles.compactMap(\.look.photoID)
        XCTAssertEqual(together.prefs.rides.map(\.id), prefs.rides.map(\.id))
        XCTAssertEqual(Set(together.prefs.profiles.map(\.name)), ["Day", "Night"])
        XCTAssertEqual(together.prefs.setups, prefs.setups)
        XCTAssertNotNil(together.prefs.profiles.first { $0.name == "Day" }?.look.photoID)
        for ride in prefs.rides { XCTAssertEqual(try target.loadLog(ride.id), try source.loadLog(ride.id)) }
    }

    /// Two imports of one file share its rides' files, so the one that lost used to delete them.
    func testASecondImportWaitsForTheFirstAndLeavesItsFilesAlone() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = RouteStore(directory: root.appending(path: "Source"), thumbnails: root.appending(path: "SourceThumbs"))
        var prefs = Preferences()
        prefs.profile = BoardProfile(id: prefs.selected, reported: .miniX, name: "Day")
        prefs.rides = try (0..<20).map { index in
            let ride = try XCTUnwrap(Ride(board: .demo, source: prefs.profile.historyKey, setup: prefs.setup,
                                          at: Date(timeIntervalSince1970: 1_800_000_000 - Double(index) * 3600)))
            try source.save(RideLog(rideID: ride.id, start: ride.start,
                                    board: (0..<100).map { BoardSample(time: ride.start.addingTimeInterval(Double($0)), battery: 82) }))
            return ride
        }
        let backup = try BackupImport(data: RiderArchive.data(prefs: prefs, recent: [], routes: source).data)
        let target = RouteStore(directory: root.appending(path: "Target"), thumbnails: root.appending(path: "TargetThumbs"))
        let phone = try session("Phone", in: root), preview = backup.preview(in: phone.prefs)
        let first = Task { try await phone.restore(backup, preview: preview, store: target) }
        let second = Task { try await phone.restore(backup, preview: preview, store: target) }
        var added = 0
        for attempt in [first, second] {
            if case .success = await attempt.result { added += 1 }
        }
        XCTAssertEqual(added, 1)
        XCTAssertEqual(phone.prefs.rides.count, prefs.rides.count)
        for ride in prefs.rides { XCTAssertEqual(try target.loadLog(ride.id), try source.loadLog(ride.id)) }
    }

    /// A part can be filled to the byte, and the selected board's id is part of it.
    func testNoPartIsOverTheLimitWhereverItFalls() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let routes = RouteStore(directory: root.appending(path: "Routes"), thumbnails: root.appending(path: "Thumbs"))
        var prefs = Preferences()
        prefs.profile = BoardProfile(id: prefs.selected, reported: .miniX, name: "Day")
        prefs.rides = try (0..<3).map { index in
            try XCTUnwrap(Ride(board: .demo, source: prefs.profile.historyKey, setup: prefs.setup,
                                at: Date.now.addingTimeInterval(Double(-index) * 3600)))
        }
        let whole = try RiderArchive.data(prefs: prefs, recent: [], routes: routes).data.count
        for limit in (whole - 80)...whole {
            var parts: [Int] = []
            _ = try RiderArchive.export(prefs, recent: [], routes: routes, limit: limit) { parts.append($0.count) }
            XCTAssertLessThanOrEqual(try XCTUnwrap(parts.max()), limit)
        }
    }

    func testManyFullSizePhotosImportTogether() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: example()) as? [String: Any])
        let board = try XCTUnwrap((json["boards"] as? [[String: Any]])?.first)
        let photo = picture(side: BoardPhoto.maxSide).base64EncodedString()
        json["rides"] = [[String: Any]]()
        json["boards"] = try (0..<8).map { _ in
            var copy = board
            copy["id"] = UUID().uuidString
            copy["look"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(BoardLook.photo(UUID())))
            copy["photoPNG"] = photo
            return copy
        }
        XCTAssertEqual(try BackupImport(data: JSONSerialization.data(withJSONObject: json)).preview(in: Preferences()).boards, 8)
    }

    func testAnEstimatedPackComesBackAsAnEstimate() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let routes = RouteStore(directory: root.appending(path: "Routes"), thumbnails: root.appending(path: "Thumbs"))
        var prefs = Preferences()
        prefs.profile.reported = .miniX
        var ride = try XCTUnwrap(Ride(board: .demo, source: prefs.profile.historyKey, setup: prefs.setup, at: Date(timeIntervalSince1970: 1_800_000_000)))
        ride.pack = nil
        ride.inferredPack = 1
        prefs.rides = [ride]
        let exported = try RiderArchive.data(prefs: prefs, recent: [], routes: routes).data
        let restoredTo = try session("Restored", in: root)
        let backup = try BackupImport(data: exported)
        try await restoredTo.restore(backup, preview: backup.preview(in: restoredTo.prefs), store: routes)
        let restored = try XCTUnwrap(restoredTo.prefs.rides.first)
        XCTAssertNil(restored.pack, "Never a reported pack")
        XCTAssertEqual(restored.inferredPack, 1)
        XCTAssertEqual(restored.packWattHours, ride.packWattHours)
        let text = String(decoding: exported, as: UTF8.self)
        let wrong = text.replacingOccurrences(of: #""inferredPack":1"#, with: #""inferredPack":3"#)
        XCTAssertNotEqual(wrong, text)
        XCTAssertThrowsError(try BackupImport(data: Data(wrong.utf8)))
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
