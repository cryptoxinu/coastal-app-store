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

        XCTAssertEqual(prefs.setups.map(\.name), ["Orangatang Bee’s Knees", "Orangatang Kegel", "Orangatang Kegel", "Orangatang Caguama", "Orangatang Caguama 97 mm"])
        XCTAssertEqual(prefs.setups.map(\.parts), [Parts(mm: 90, teeth: 60), Parts(mm: 80, teeth: 56), Parts(mm: 80, teeth: 64),
                                                   Parts(mm: 85, teeth: 56), Parts(mm: 97, teeth: 68)])
        let wheels = try XCTUnwrap(prefs.activeSetup), ids = prefs.setups.map(\.id)
        XCTAssertEqual(wheels, prefs.setups[0])
        XCTAssertEqual(prefs.rides.map(\.setup.id), [ids[0], nil, ids[3], ids[4]])
        XCTAssertEqual(prefs.rides.map(\.setupName), ["Orangatang Bee’s Knees", nil, "Orangatang Caguama", "Orangatang Caguama 97 mm"])

        XCTAssertEqual(prefs.profiles.count, 2)
        XCTAssertEqual(prefs.profile.peripheral?.uuidString, shown)
        XCTAssertEqual(prefs.boardName, "Weekend")
        XCTAssertEqual(prefs.shownModel, .miniS)
        XCTAssertEqual(prefs.reserve, 25)
        XCTAssertEqual(prefs.profile.tuning, [ids[0].uuidString: 1.02, "stock-5": 0.98, ids[1].uuidString: 0.95, ids[4].uuidString: 1.05],
                       "Other wheels of the stock size keep their own calibration")
        XCTAssertEqual(prefs.profile.startingRange, [wheels.id.uuidString: ChosenRange(miles: 7.5, mode: 3),
                                                     ids[2].uuidString: ChosenRange(miles: 9, mode: 2)],
                       "A range nobody chose stays automatic")
        let second = try XCTUnwrap(prefs.profiles.first { $0.peripheral?.uuidString == other })
        XCTAssertEqual(second.model, .miniS)
        XCTAssertEqual(second.tuning, [ids[3].uuidString: 1.01])
        XCTAssertEqual(Array(prefs.controllerRecords.keys), [shown], "A record with an answer missing vouches for nothing")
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

    /// A swapped controller reports its own model, so the rider says which board it is, once.
    func testAMovedBoardIsCheckedOnce() throws {
        let (defaults, url) = try storage()
        let open = { BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }) }
        let session = open(), miles = session.prefs.rides.map(\.miles), calibration = session.prefs.setup.calibration
        session.becameActive()
        XCTAssertTrue(session.autoConnect)
        XCTAssertEqual(session.phase, .idle, "Nothing connects before the rider has seen the board")
        XCTAssertTrue(session.needsBoardCheck)
        session.prefs.pick(.miniX)
        XCTAssertEqual(session.prefs.profiles.map(\.model), [.miniX, .miniS])
        XCTAssertEqual(session.prefs.profile.reported, .miniS)
        XCTAssertEqual(session.prefs.setup.calibration, calibration)
        session.prefs.pick(.miniS)
        XCTAssertNil(session.prefs.profile.override, "What the board reports needs no pick")
        session.prefs.pick(.miniX)
        XCTAssertTrue(session.needsBoardCheck)
        session.prefs.profile.checked = true
        XCTAssertFalse(session.needsBoardCheck)
        XCTAssertTrue(session.writable.isEmpty)
        let reopened = open()
        XCTAssertFalse(reopened.needsBoardCheck)
        XCTAssertEqual(reopened.prefs.shownModel, .miniX)
        XCTAssertEqual(reopened.prefs.rides.map(\.miles), miles)
    }

    /// Choosing the second board in Garage used to connect to it straight away.
    func testEachMovedBoardIsCheckedBeforeItConnects() throws {
        let (defaults, url) = try storage()
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        session.becameActive()
        session.prefs.profile.checked = true
        try session.selectBoard(XCTUnwrap(UUID(uuidString: other)))
        XCTAssertEqual(session.savedID?.uuidString, other)
        XCTAssertTrue(session.needsBoardCheck)
        XCTAssertEqual(session.phase, .idle)
    }

    func testCheckingLaterConnectsNothing() throws {
        let (defaults, url) = try storage()
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        session.becameActive()
        session.checkBoardLater()
        XCTAssertFalse(session.needsBoardCheck)
        session.becameActive()
        XCTAssertEqual(session.phase, .idle)
        XCTAssertEqual(session.status.action, .connect)
        session.connect()
        XCTAssertTrue(session.needsBoardCheck, "Connect shows the check first")
        XCTAssertEqual(session.phase, .idle)
        session.checkBoardLater()
        try session.selectBoard(XCTUnwrap(UUID(uuidString: other)))
        XCTAssertTrue(session.needsBoardCheck, "Each board has its own check")
        XCTAssertEqual(session.phase, .idle)
    }

    func testABoardPairedInCoastalIsntCheckedAgain() {
        var prefs = Preferences()
        GarageStore.scope(&prefs, to: UUID())
        XCTAssertEqual(prefs.profile.checked, true)
        GarageStore.scope(&prefs, to: UUID())
        XCTAssertEqual(prefs.profiles.map(\.checked), [true, true])
    }

    /// The old version's own sum, for every wheel it knew, two pulleys and every model.
    func testNoRideChangesDistance() throws {
        let sizes = ["Boosted 105s": 105, "Orangatang Dad Bod": 105, "Orangatang Bee’s Knees": 90, "Orangatang Caguama": 85,
                     "Lunar • Stock": 80, "Orangatang Kegel": 80]
        for (name, mm) in sizes {
            for (teeth, model) in [56, 68].flatMap({ teeth in BoardModel.allCases.map { (teeth, $0) } }) {
                var garage = try object(original())
                garage["controllerRecords"] = [String: Any]()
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

    /// Killed after the move and before the checkpoint was cleared.
    func testAnOldCheckpointOfASavedRideIsCleared() throws {
        let (defaults, url) = try storage()
        defaults.set(try unfinished(), forKey: "inProgress")
        _ = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        defaults.set(try unfinished(), forKey: "inProgress")
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        XCTAssertNil(session.message)
        XCTAssertEqual(session.prefs.rides.count, 5)
        XCTAssertNil(defaults.data(forKey: "inProgress"))
    }

    func testRidesInAnOldRecoveryCopyComeBack() throws {
        let (defaults, url) = try storage()
        var copy = try object(original())
        var rides = try XCTUnwrap(copy["rides"] as? [[String: Any]])
        rides[0]["id"] = "11111111-2222-4333-8444-555555555520"
        rides[0]["start"] = 810000000
        rides[0]["end"] = 810001200
        rides[0]["initial"] = 40
        rides[0]["remaining"] = 30
        copy["rides"] = rides
        copy["baselines"] = ["Orangatang Kegel-64": 99]
        let data = try JSONSerialization.data(withJSONObject: copy)
        defaults.set(data, forKey: "garageBackup")
        let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        XCTAssertEqual(store.load().rides.map(\.initial), [90, 80, 70, 60, 40])
        XCTAssertFalse(store.recoveryNeeded, "The same ride in both copies is no damage")
        XCTAssertNil(defaults.data(forKey: "garageBackup"))
        XCTAssertTrue(defaults.dictionaryRepresentation().contains { $0.key.hasPrefix("garageBackup-") && $0.value as? Data == data },
                      "It now expires, and goes with deleted rides")
    }

    func testARecoveryCopyOnItsOwnIsOpened() throws {
        let (defaults, url) = try storage()
        defaults.set(try original(), forKey: "garageBackup")
        defaults.removeObject(forKey: "garage")
        defaults.set(try unfinished(), forKey: "inProgress")
        let prefs = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        XCTAssertEqual(prefs.rides.map(\.initial), [50, 90, 80, 70, 60])
        XCTAssertEqual(prefs.boardName, "Weekend")
        XCTAssertNil(defaults.data(forKey: "garageBackup"))
    }

    func testAFinishedCopyOfARideWinsOverADamagedOneAndItsCheckpoint() throws {
        let (defaults, url) = try storage()
        defaults.set(try original(), forKey: "garageBackup")
        var garage = try object(original())
        var rides = try XCTUnwrap(garage["rides"] as? [[String: Any]])
        var checkpoint = rides[0]
        checkpoint["ticks"] = 1010000
        rides[0]["startTicks"] = "damaged"
        garage["rides"] = rides
        defaults.set(try JSONSerialization.data(withJSONObject: garage), forKey: "garage")
        defaults.set(try JSONSerialization.data(withJSONObject: checkpoint), forKey: "inProgress")
        let prefs = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        XCTAssertEqual(prefs.rides.map(\.initial), [90, 80, 70, 60])
        XCTAssertEqual(prefs.rides[0].miles, 3.869309, accuracy: 0.00001)
        XCTAssertFalse(prefs.rides[0].interrupted)
    }

    func testSettingsThatNoLongerOpenGiveWayToTheRecoveryCopy() throws {
        for damaged in ["{}", #"{"wheel": "Orangatang Kegel", "rides": null}"#, "broken"].map({ Data($0.utf8) }) {
            let (defaults, url) = try storage()
            defaults.set(try original(), forKey: "garageBackup")
            defaults.set(damaged, forKey: "garage")
            defaults.set(try unfinished(), forKey: "inProgress")
            let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }), prefs = store.load()
            XCTAssertEqual(prefs.rides.map(\.initial), [50, 90, 80, 70, 60])
            XCTAssertEqual(prefs.boardName, "Weekend")
            XCTAssertTrue(store.recoveryNeeded)
            let kept = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("garageBackup-") }.compactMap { $0.value as? Data }
            XCTAssertEqual(Set(kept), [damaged, try original()])
        }
    }

    /// Today's settings are never replaced by an older copy.
    func testMovedSettingsWinOverARecoveryCopy() throws {
        let (defaults, url) = try storage()
        let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        var prefs = store.load()
        prefs.rides.removeLast()
        try store.save(prefs)
        defaults.set(try original(), forKey: "garageBackup")
        let reopened = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        XCTAssertEqual(reopened.rides.map(\.initial), [90, 80, 70])
    }

    func testARideWithAMissingFieldGivesWayToItsWholeCopy() throws {
        let (defaults, url) = try storage()
        defaults.set(try original(), forKey: "garageBackup")
        var garage = try object(original())
        var rides = try XCTUnwrap(garage["rides"] as? [[String: Any]])
        rides[0]["ticks"] = nil
        garage["rides"] = rides
        defaults.set(try JSONSerialization.data(withJSONObject: garage), forKey: "garage")
        let prefs = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        XCTAssertEqual(prefs.rides.map(\.initial), [90, 80, 70, 60])
        XCTAssertEqual(prefs.rides[0].miles, 3.869309, accuracy: 0.00001)
    }

    func testTwoWheelsAtOneCustomSizeKeepTheirOwnCalibration() throws {
        let (defaults, url) = try storage()
        var garage = try object(original())
        garage["boardTuning"] = [shown: ["Orangatang Caguama-68-97mm": 1.05, "Orangatang Kegel-68-97mm": 0.95]]
        defaults.set(try JSONSerialization.data(withJSONObject: garage), forKey: "garage")
        let prefs = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        let tuning = Dictionary(uniqueKeysWithValues: prefs.setups.compactMap { setup in
            prefs.profile.tuning[setup.id.uuidString].map { (setup.name, $0) }
        })
        XCTAssertEqual(tuning, ["Orangatang Caguama 97 mm": 1.05, "Orangatang Kegel 97 mm": 0.95])
        XCTAssertEqual(prefs.rides[3].miles, 1.082246, accuracy: 0.00001)
    }

    /// Its record is all that's left of the second board, and a record with an answer missing isn't trusted.
    func testABoardKnownOnlyByAnIncompleteRecordStays() throws {
        let (defaults, url) = try storage()
        var garage = try object(original())
        garage["mileage"] = [String: Any]()
        garage["boardTuning"] = [shown: [String: Any]()]
        defaults.set(try JSONSerialization.data(withJSONObject: garage), forKey: "garage")
        let prefs = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        XCTAssertEqual(prefs.profiles.map(\.peripheral?.uuidString), [shown, other])
        XCTAssertEqual(prefs.profiles[1].reported, .miniS)
        XCTAssertEqual(Array(prefs.controllerRecords.keys), [shown])
    }

    func testARestoredCopyKeepsItsExpiry() throws {
        let (defaults, url) = try storage()
        defaults.set(Data("old".utf8), forKey: "garageBackupRecovered")
        defaults.set(Date.now.addingTimeInterval(-31 * 86400), forKey: "garageBackupRecoveredAt")
        let open = { _ = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load() }
        open()
        XCTAssertNil(defaults.data(forKey: "garageBackupRecovered"))
        open()
        XCTAssertFalse(defaults.dictionaryRepresentation().contains { $0.key.hasPrefix("garageBackup-") && $0.value as? Data == Data("old".utf8) })
        XCTAssertTrue(defaults.dictionaryRepresentation().contains { $0.key.hasPrefix("garageBackup-") }, "Today's copy stays")
    }

    /// Nothing told that version the model, so the 80 mm wheels the rider chose stay chosen.
    func testWheelsChosenBeforeAnyBoardStay() throws {
        let garage: [String: Any] = ["wheel": "Lunar • Stock", "pulleys": [Any](), "rides": [Any](), "tuning": ["Lunar • Stock-56": 0.98],
                                     "balanceNotes": [Any](), "controllerRecords": [String: Any]()]
        let named = try XCTUnwrap(NamedWheels(JSONSerialization.data(withJSONObject: garage), paired: nil))
        let prefs = try XCTUnwrap(FirstGarage(named.firstGarage())).converted(paired: nil).prefs
        XCTAssertEqual(prefs.activeSetup?.parts, Parts(mm: 80, teeth: 56))
        XCTAssertEqual(prefs.setup.calibration, 0.98)
    }

    /// That version fitted one set of wheels to every board, so 80 mm isn't stock beside a board sold on 85 mm.
    func testABoardSoldOnOtherWheelsKeepsTheOnesItHad() throws {
        let (defaults, url) = try storage()
        var garage = try object(original())
        garage["wheel"] = "Lunar • Stock"
        garage["pulleys"] = [Any]()
        garage["controllerRecords"] = [String: Any]()
        garage["mileage"] = [shown: ["model": 6, "ticks": 5, "date": 0, "discontinuity": false],
                             other: ["model": 3, "ticks": 5, "date": 0, "discontinuity": false]]
        defaults.set(try JSONSerialization.data(withJSONObject: garage), forKey: "garage")
        let prefs = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        let wheels = try XCTUnwrap(prefs.activeSetup)
        XCTAssertEqual(wheels.parts, Parts(mm: 80, teeth: 56))
        XCTAssertEqual(prefs.profiles.map(\.activeSetup), [wheels.id, wheels.id])
        XCTAssertEqual(prefs.setup.calibration, 0.98)
        XCTAssertEqual(prefs.rides[1].miles, 1.8064, accuracy: 0.00001)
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
