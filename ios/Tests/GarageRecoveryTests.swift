import UIKit
import XCTest
@testable import Coastal

@MainActor
final class GarageRecoveryTests: XCTestCase {
    private func storage() throws -> (UserDefaults, URL) {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try FileManager.default.removeItem(at: dir)
        }
        return (defaults, dir.appending(path: "Rides.json"))
    }

    private func ride() throws -> Ride {
        try XCTUnwrap(Ride(board: .demo, source: "sample", setup: Setup(model: .miniX), at: .now))
    }

    func testReadFailureLeavesOriginalAloneAndRetriesOnActivation() throws {
        let (defaults, url) = try storage()
        let files = FileManager.default
        // A directory in place of a file produces a read error distinct from a decoding error.
        try files.createDirectory(at: url, withIntermediateDirectories: false)
        let session = BoardSession(defaults: defaults, ridesURL: url)
        XCTAssertNotNil(session.message)
        XCTAssertTrue(files.fileExists(atPath: url.path))
        session.prefs.reserve = 24
        try files.removeItem(at: url)
        let previous = try ride()
        try JSONEncoder().encode([previous]).write(to: url)
        session.becameActive()
        XCTAssertEqual(session.prefs.rides, [previous])
        XCTAssertEqual(session.prefs.reserve, 24)
    }

    func testFailedRideWriteKeepsCheckpointAndSavesSettings() throws {
        let (defaults, url) = try storage()
        let session = BoardSession(defaults: defaults, ridesURL: url)
        session.simulateConnection(board: .demo, id: UUID())
        session.beginRide()
        let checkpoint = try XCTUnwrap(defaults.data(forKey: "inProgress"))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        session.endRide()
        session.prefs.profile.name = "Weekend"
        let settings = try XCTUnwrap(defaults.data(forKey: "garage"))
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: settings).boardName, "Weekend")
        XCTAssertEqual(defaults.data(forKey: "inProgress"), checkpoint)
        try FileManager.default.removeItem(at: url)
        session.becameActive()
        XCTAssertNil(defaults.data(forKey: "inProgress"))
        XCTAssertEqual(try JSONDecoder().decode([Ride].self, from: Data(contentsOf: url)), session.prefs.rides)
    }

    func testCrashAfterRideWriteKeepsCompletedCopyExactlyOnce() throws {
        let (defaults, url) = try storage()
        let checkpoint = try ride()
        defaults.set(try JSONEncoder().encode(checkpoint), forKey: "inProgress")
        var complete = checkpoint
        complete.ticks += 2000
        complete.end = complete.start.addingTimeInterval(90)
        try JSONEncoder().encode([complete]).write(to: url)
        let session = BoardSession(defaults: defaults, ridesURL: url)
        XCTAssertEqual(session.prefs.rides, [complete])
        XCTAssertNil(defaults.data(forKey: "inProgress"))
        XCTAssertEqual(BoardSession(defaults: defaults, ridesURL: url).prefs.rides, [complete])
    }

    func testDamagedEntryDoesNotHideOtherRidesOrLoseTheOriginal() throws {
        let (defaults, url) = try storage()
        let first = try ride(), last = try ride()
        var invalid = first
        invalid.remaining = 101
        let encoder = JSONEncoder()
        let records = try [first, invalid, last, first].map { try JSONSerialization.jsonObject(with: encoder.encode($0)) }
        let data = try JSONSerialization.data(withJSONObject: records + [["start": "broken"]])
        try data.write(to: url)
        let session = BoardSession(defaults: defaults, ridesURL: url)
        XCTAssertNotNil(session.message)
        XCTAssertEqual(session.prefs.rides.map(\.id), [first.id, last.id])
        let files = try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        let original = try XCTUnwrap(files.first { $0 != url })
        XCTAssertEqual(try Data(contentsOf: original), data)
        let reopened = BoardSession(defaults: defaults, ridesURL: url)
        XCTAssertNil(reopened.message)
        XCTAssertEqual(reopened.prefs.rides.map(\.id), [first.id, last.id])
    }

    private func photo() async throws -> UUID {
        let id = UUID()
        addTeardownBlock { @MainActor in BoardPhoto.remove(id) }
        let size = CGSize(width: 64, height: 64)
        let data = UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.gray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let saved = await BoardPhoto.set(data, id: id)
        XCTAssertTrue(saved)
        XCTAssertNotNil(BoardPhoto.image(id))
        return id
    }

    func testForgetDeletesOnlyThisBoardsPhotoAndDraftCannotReappear() async throws {
        let (defaults, url) = try storage()
        let session = BoardSession(defaults: defaults, ridesURL: url)
        let a = UUID()
        session.simulateConnection(board: .demo, id: a)
        let saved = try await photo()
        session.prefs.profile.look = .photo(saved)
        session.disconnect()
        session.simulateConnection(board: .demo, id: UUID())
        let forgotten = try await photo()
        session.prefs.profile.look = .photo(forgotten)
        session.disconnect(forget: true)
        XCTAssertNil(BoardPhoto.image(forgotten))
        XCTAssertNotNil(BoardPhoto.image(saved))
        let draft = try await photo()
        session.prefs.profile.name = "Draft"
        session.prefs.profile.look = .photo(draft)
        session.selectBoard(a)
        XCTAssertNil(BoardPhoto.image(draft))
        XCTAssertEqual(session.prefs.profile.look, .photo(saved))
        session.disconnect(forget: true)
        XCTAssertNil(BoardPhoto.image(saved))
        session.simulateConnection(board: .demo, id: UUID())
        XCTAssertEqual(session.prefs.profile.name, "")
        XCTAssertEqual(session.prefs.profile.look, .stock)
    }
}
