import XCTest
@testable import Coastal

@MainActor
final class RecoveryRetentionTests: XCTestCase {
    func testRecoveryCopiesAgeFromWhenSetAsideAndOnlyExpireAfterUnlock() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let dir = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let history = dir.appending(path: "Rides.json")
        let broken = Data("[".utf8)
        try broken.write(to: history)
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: history.path)
        defaults.set(broken, forKey: "garage")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let store = GarageStore(defaults: defaults, ridesURL: history)
        let prefs = store.load(at: now)
        XCTAssertTrue(store.recoveryNeeded)
        try store.save(prefs)
        let key = try XCTUnwrap(defaults.dictionaryRepresentation().keys.first { $0.hasPrefix("garageBackup-") })
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("Rides.json.unreadable-") })
        let unrelated = dir.appending(path: "Other.json.unreadable-old")
        try broken.write(to: unrelated)
        let expiry = now.addingTimeInterval(30 * 86400)
        _ = GarageStore(defaults: defaults, ridesURL: history).load(at: expiry.addingTimeInterval(-1))
        XCTAssertEqual(defaults.data(forKey: key), broken)
        XCTAssertEqual(try Data(contentsOf: backup), broken)
        let marker = dir.appending(path: "Garage.open")
        try FileManager.default.removeItem(at: marker)
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
        _ = GarageStore(defaults: defaults, ridesURL: history, protectedDataAvailable: { false }).load(at: expiry)
        XCTAssertEqual(defaults.data(forKey: key), broken)
        XCTAssertEqual(try Data(contentsOf: backup), broken)
        _ = GarageStore(defaults: defaults, ridesURL: history, protectedDataAvailable: { true }).load(at: expiry)
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertEqual(try Data(contentsOf: unrelated), broken)
        XCTAssertNotNil(defaults.data(forKey: "garage"))
    }
}
