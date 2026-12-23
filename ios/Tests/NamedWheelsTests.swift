import XCTest
@testable import Coastal

/// An early test version named its wheels and saved the name with every ride. The sample is made up.
@MainActor
final class NamedWheelsTests: XCTestCase {
    private let shown = "11111111-2222-4333-8444-555555555501", other = "11111111-2222-4333-8444-555555555502"

    private func original() throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "named-wheels-garage", withExtension: "json")))
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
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

    /// A checkpoint of a ride that was never saved, in the same old form.
    private func unfinished() throws -> Data {
        var ride = try XCTUnwrap((object(original())["rides"] as? [[String: Any]])?.first)
        ride["id"] = "11111111-2222-4333-8444-555555555514"
        ride["start"] = 819100000
        ride["end"] = 819100600
        ride["initial"] = 50
        ride["remaining"] = 45
        return try JSONSerialization.data(withJSONObject: ride)
    }

    func testRidesWheelsAndCalibrationMove() throws {
        let (defaults, url) = try storage()
        let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        let prefs = store.load()
        XCTAssertFalse(store.settingsUnavailable)
        XCTAssertFalse(store.recoveryNeeded)

        XCTAssertEqual(prefs.rides.map(\.initial), [90, 80, 70, 60])
        for (ride, miles) in zip(prefs.rides, [3.869309, 1.8064, 1.53544, 1.082246]) {
            XCTAssertEqual(ride.miles, miles, accuracy: 0.00001)
        }
        XCTAssertEqual(prefs.rides[0].tripID, prefs.trips?.first?.id)
        XCTAssertEqual(prefs.rides[0].celsius, 12.5)
        XCTAssertEqual(prefs.rides[1].pack, 2)

        XCTAssertEqual(prefs.setups.map(\.parts), [Parts(mm: 90, teeth: 60), Parts(mm: 80, teeth: 64), Parts(mm: 97, teeth: 68)])
        let wheels = try XCTUnwrap(prefs.activeSetup)
        XCTAssertEqual(wheels.name, "Orangatang Bee’s Knees")
        XCTAssertEqual(wheels.parts, Parts(mm: 90, teeth: 60))
        XCTAssertEqual(prefs.rides.map(\.setup.id), [wheels.id, nil, nil, prefs.setups[2].id])

        XCTAssertEqual(prefs.profiles.count, 2)
        XCTAssertEqual(prefs.profile.peripheral?.uuidString, shown)
        XCTAssertEqual(prefs.boardName, "Weekend")
        XCTAssertEqual(prefs.shownModel, .miniS)
        XCTAssertEqual(prefs.reserve, 25)
        XCTAssertEqual(prefs.profile.tuning, [wheels.id.uuidString: 1.02, "stock-5": 0.98, prefs.setups[2].id.uuidString: 1.05])
        XCTAssertEqual(prefs.profile.startingRange, [wheels.id.uuidString: ChosenRange(miles: 7.5, mode: 3),
                                                     prefs.setups[1].id.uuidString: ChosenRange(miles: 9, mode: 2)],
                       "A range nobody chose stays automatic")
        let second = try XCTUnwrap(prefs.profiles.first { $0.peripheral?.uuidString == other })
        XCTAssertEqual(second.model, .plus)
        XCTAssertEqual(second.tuning, ["stock-3": 1.01])
        XCTAssertEqual(prefs.calibrationHistory?.map(\.key), [wheels.id.uuidString])
        XCTAssertEqual(prefs.mileage?[shown]?.originSetup?.id, wheels.id)
        XCTAssertEqual(prefs.calibration?.trips.first?.setup.id, wheels.id)
        XCTAssertEqual(prefs.calibration?.chains[shown]?.last.setup.id, wheels.id)
        XCTAssertTrue(prefs.metric)
        XCTAssertFalse(prefs.keepRoutes)

        let kept = try original()
        XCTAssertTrue(defaults.dictionaryRepresentation().contains { $0.key.hasPrefix("garageBackup-") && $0.value as? Data == kept })
        let reopened = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        XCTAssertEqual(reopened.rides, prefs.rides)
        XCTAssertEqual(reopened.profiles, prefs.profiles)
    }

    /// The old version's own sum, for every wheel it knew, two pulleys and every model.
    func testNoRideChangesDistance() throws {
        let sizes = ["Boosted 105s": 105, "Orangatang Dad Bod": 105, "Orangatang Bee’s Knees": 90, "Orangatang Caguama": 85,
                     "Lunar • Stock": 80, "Orangatang Kegel": 80]
        for (name, mm) in sizes {
            for (teeth, model) in [56, 68].flatMap({ teeth in BoardModel.allCases.map { (teeth, $0) } }) {
                var garage = try object(original())
                garage["mileage"] = [shown: ["model": model.rawValue, "ticks": 5, "date": 0, "discontinuity": false]]
                var ride = try XCTUnwrap((garage["rides"] as? [[String: Any]])?.first)
                ride["setup"] = ["wheel": name, "teeth": teeth, "calibration": 0.97]
                garage["rides"] = [ride]
                let first = try XCTUnwrap(FirstGarage(XCTUnwrap(NamedWheels(JSONSerialization.data(withJSONObject: garage), paired: UUID(uuidString: shown))).firstGarage()))
                let moved = try first.converted(paired: UUID(uuidString: shown)).prefs
                let before = 100000 * 0.000036128 * Double(mm) / 80 * 56 / Double(teeth) * 0.97
                XCTAssertEqual(try XCTUnwrap(moved.rides.first).miles, before, accuracy: 0.0005, "\(name) \(teeth)T on \(model)")
            }
        }
    }

    func testAnUnfinishedRideIsKeptAsInterrupted() throws {
        let (defaults, url) = try storage()
        defaults.set(try unfinished(), forKey: "inProgress")
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        XCTAssertNil(session.message)
        XCTAssertNil(session.active)
        XCTAssertEqual(session.prefs.rides.map(\.initial), [50, 90, 80, 70, 60])
        XCTAssertEqual(session.prefs.rides.map(\.interrupted), [true, false, false, false, false])
        XCTAssertNil(defaults.data(forKey: "inProgress"))
        XCTAssertTrue(session.writable.isEmpty)
        XCTAssertEqual(BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).prefs.rides.count, 5)
    }

    func testAFailedMoveLeavesEverythingAndTriesAgain() throws {
        let (defaults, url) = try storage()
        defaults.set(try unfinished(), forKey: "inProgress")
        let full = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        _ = full.load()
        XCTAssertTrue(full.settingsUnavailable)
        XCTAssertEqual(defaults.data(forKey: "garage"), try original())
        XCTAssertNotNil(defaults.data(forKey: "inProgress"))
        XCTAssertEqual(GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load().rides.count, 5)
    }

    func testAnUnknownWheelOnlyCostsItsOwnRide() throws {
        let (defaults, url) = try storage()
        var garage = try object(original())
        var rides = try XCTUnwrap(garage["rides"] as? [[String: Any]])
        rides[1]["setup"] = ["wheel": "Something else", "teeth": 56, "calibration": 1]
        garage["rides"] = rides
        let damaged = try JSONSerialization.data(withJSONObject: garage)
        defaults.set(damaged, forKey: "garage")
        let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        XCTAssertEqual(store.load().rides.map(\.initial), [90, 70, 60])
        XCTAssertTrue(store.recoveryNeeded)
        XCTAssertTrue(defaults.dictionaryRepresentation().contains { $0.key.hasPrefix("garageBackup-") && $0.value as? Data == damaged })
    }

    func testLaterFormatsAreLeftAlone() throws {
        let first = try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "first-garage", withExtension: "json")))
        XCTAssertNil(NamedWheels(first, paired: nil))
        XCTAssertNil(NamedWheels(try JSONEncoder().encode(Preferences()), paired: nil))
        XCTAssertNil(NamedWheels(Data("broken".utf8), paired: nil))
    }

    func testRetiredTripHistoryIsRemoved() throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: support) }
        let retired = ["Plan/transitComparisons.json", "Plan/corridors.json", "Plan/corridors-pending.json", "Traffic/traffic.json"]
        for path in retired + ["Plan/recent.json"] {
            let file = support.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("[]".utf8).write(to: file)
        }
        for _ in 0..<2 { try LegacyTransitHistory.remove(support.appending(path: retired[0])) }
        for path in retired { XCTAssertFalse(FileManager.default.fileExists(atPath: support.appending(path: path).path), path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: support.appending(path: "Plan/recent.json").path))
    }
}
