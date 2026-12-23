import XCTest
@testable import Coastal

/// The first version (commit 7dbf250) saved the rides, wheels and calibration inside the "garage" settings.
@MainActor
final class FirstGarageTests: XCTestCase {
    private let shown = "11111111-2222-4333-8444-555555555501", other = "11111111-2222-4333-8444-555555555502"

    private func original() throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "first-garage", withExtension: "json")))
    }

    private func storage() throws -> (UserDefaults, URL) {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let dir = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try FileManager.default.removeItem(at: dir)
        }
        defaults.set(try original(), forKey: "garage")
        defaults.set(shown, forKey: "paired")
        return (defaults, dir.appending(path: "Rides.json"))
    }

    func testEverythingMovesOnceAndTheOriginalIsKept() throws {
        let (defaults, url) = try storage()
        let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        let prefs = store.load()
        XCTAssertFalse(store.settingsUnavailable)
        XCTAssertFalse(store.recoveryNeeded)

        XCTAssertEqual(prefs.rides.map(\.initial), [90, 80, 70])
        XCTAssertEqual(prefs.rides[0].miles, 3.517553, accuracy: 0.00001)
        XCTAssertEqual(prefs.rides[1].miles, 1.8064, accuracy: 0.00001)
        XCTAssertEqual(prefs.rides[0].celsius, 12.5)
        XCTAssertEqual(prefs.rides[1].pack, 2)
        XCTAssertEqual(prefs.trips?.map(\.destination), ["Harbor Cafe"])

        let wheels = try XCTUnwrap(prefs.setups.first)
        XCTAssertEqual(prefs.setups.count, 1)
        XCTAssertEqual(wheels.name, "City 90s")
        XCTAssertEqual(wheels.parts, Parts(mm: 90, teeth: 66))
        XCTAssertEqual(prefs.rides.map(\.setup.id), [wheels.id, nil, wheels.id], "Each ride names the wheels it was on")

        XCTAssertEqual(prefs.profiles.count, 2)
        XCTAssertEqual(prefs.profile.peripheral?.uuidString, shown)
        XCTAssertEqual(prefs.boardName, "Weekend")
        XCTAssertEqual(prefs.shownModel, .miniX)
        XCTAssertTrue(prefs.profile.underneath)
        XCTAssertEqual(prefs.reserve, 25)
        XCTAssertEqual(prefs.activeSetup, wheels)
        XCTAssertEqual(prefs.setup.calibration, 1.02)
        XCTAssertEqual(prefs.profile.tuning["stock-6"], 0.98)
        XCTAssertEqual(prefs.chosenRange?.miles, 7.5)
        XCTAssertEqual(prefs.chosenRange?.mode, 3)
        let second = try XCTUnwrap(prefs.profiles.first { $0.peripheral?.uuidString == other })
        XCTAssertEqual(second.model, .plus)
        XCTAssertEqual(second.tuning, ["stock-3": 1.01])
        XCTAssertEqual(prefs.calibrationHistory?.map(\.key), [wheels.id.uuidString], "The change can still be undone")
        XCTAssertEqual(prefs.mileage?[shown]?.originSetup?.id, wheels.id)
        XCTAssertEqual(prefs.calibration?.trips.first?.setup.id, wheels.id)
        XCTAssertTrue(prefs.metric)
        XCTAssertFalse(prefs.keepRoutes)
        XCTAssertTrue(prefs.controllerRecords.isEmpty, "Moving never vouches for a board")

        let kept = try original()
        XCTAssertTrue(defaults.dictionaryRepresentation().contains { $0.key.hasPrefix("garageBackup-") && $0.value as? Data == kept })
        let moved = try XCTUnwrap(defaults.data(forKey: "garage"))
        let reopened = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        XCTAssertEqual(reopened.rides, prefs.rides)
        XCTAssertEqual(reopened.profiles, prefs.profiles)
        XCTAssertEqual(defaults.data(forKey: "garage"), moved, "It moves once")
    }

    func testTheAppOpensOnTheMovedBoard() throws {
        let (defaults, url) = try storage()
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        XCTAssertFalse(session.historyUnavailable)
        XCTAssertEqual(session.prefs.boardName, "Weekend")
        XCTAssertEqual(session.prefs.rides.count, 3)
        XCTAssertTrue(session.writable.isEmpty)
        session.prefs.reserve = 30
        XCTAssertEqual(BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).prefs.rides.count, 3)
    }

    func testAFailedMoveLeavesTheOriginalAndTriesAgain() throws {
        let (defaults, url) = try storage()
        for failing in [url, url.appendingPathExtension("next")] {
            let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }) { data, file in
                if file == failing { throw CocoaError(.fileWriteOutOfSpace) }
                try data.write(to: file, options: .atomic)
            }
            let prefs = store.load()
            XCTAssertTrue(store.settingsUnavailable)
            XCTAssertThrowsError(try store.save(prefs), "Nothing is saved over the original")
            XCTAssertEqual(defaults.data(forKey: "garage"), try original())
        }
        let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        XCTAssertEqual(store.load().rides.count, 3)
        XCTAssertFalse(store.settingsUnavailable)
    }

    func testOneBrokenRideDoesNotStopTheOthers() throws {
        let (defaults, url) = try storage()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: original()) as? [String: Any])
        var rides = try XCTUnwrap(json["rides"] as? [[String: Any]])
        rides.insert(["id": "broken"], at: 0)
        json["rides"] = rides
        let damaged = try JSONSerialization.data(withJSONObject: json)
        defaults.set(damaged, forKey: "garage")
        let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        XCTAssertEqual(store.load().rides.count, 3)
        XCTAssertTrue(store.recoveryNeeded)
        XCTAssertTrue(defaults.dictionaryRepresentation().contains { $0.key.hasPrefix("garageBackup-") && $0.value as? Data == damaged })
    }

    func testADamagedSettingDoesNotTakeTheRidesWithIt() throws {
        let damage: [(String, Any)] = [
            ("dashboard", ["title": "Weekend", "underneath": "yes"]), ("dashboard", 3), ("reserve", "low"),
            ("baselineModes", [1, 2]), ("boardTuning", "none"), ("calibrationDismissed", ["x"]), ("trips", "none"), ("metric", "km")
        ]
        for (field, value) in damage {
            let (defaults, url) = try storage()
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: original()) as? [String: Any])
            json[field] = value
            let damaged = try JSONSerialization.data(withJSONObject: json)
            defaults.set(damaged, forKey: "garage")
            let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
            let prefs = store.load()
            XCTAssertEqual(prefs.rides.count, 3, field)
            XCTAssertEqual(prefs.profile.peripheral?.uuidString, shown, field)
            XCTAssertTrue(store.recoveryNeeded, field)
            XCTAssertTrue(defaults.dictionaryRepresentation().contains { $0.key.hasPrefix("garageBackup-") && $0.value as? Data == damaged }, field)
            try store.save(prefs)
            XCTAssertEqual(GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load().rides.count, 3, field)
        }
    }

    func testTodaysSettingsAreLeftAlone() throws {
        XCTAssertNil(FirstGarage(try JSONEncoder().encode(Preferences())))
        XCTAssertNil(FirstGarage(Data("broken".utf8)))
        XCTAssertNotNil(FirstGarage(try original()))
    }
}
