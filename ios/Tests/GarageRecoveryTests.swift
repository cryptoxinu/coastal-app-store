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

    func testEmptyDefaultsBeforeFirstUnlockCannotReplaceGarage() throws {
        let (defaults, url) = try storage()
        let marker = url.deletingLastPathComponent().appending(path: "Garage.open")
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
        var available = false
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { available })
        session.prefs.reserve = 40
        XCTAssertNil(defaults.data(forKey: "garage"))
        XCTAssertNil(defaults.object(forKey: "historyID"))
        let id = UUID()
        var prior = Preferences()
        prior.profile.peripheral = id
        prior.profile.name = "Weekend"
        prior.controllerRecords[id.uuidString] = ControllerRecord(.demo)
        prior.saveSetup(WheelSetup(name: "City", mm: 90, teeth: 66, color: .orange))
        let original = try JSONEncoder().encode(prior)
        let reading = LastReading(board: id, battery: 70, miles: 12, date: .now)
        defaults.set(original, forKey: "garage")
        defaults.set(id.uuidString, forKey: "paired")
        defaults.set(id.uuidString, forKey: "pairingLost")
        defaults.set([id.uuidString], forKey: "confirmedBeamsPower")
        defaults.set(try JSONEncoder().encode(reading), forKey: "lastReading")
        session.retryRideStorage()
        session.disconnect(forget: true)
        XCTAssertNil(session.savedID)
        XCTAssertTrue(session.writable.isEmpty)
        XCTAssertTrue(session.prefs.controllerRecords.isEmpty)
        XCTAssertEqual(defaults.data(forKey: "garage"), original)
        try FileManager.default.removeItem(at: marker)
        available = true
        session.retryRideStorage()
        XCTAssertEqual(session.savedID, id)
        XCTAssertEqual(session.hold, .pairing)
        XCTAssertEqual(session.lastReading, reading)
        XCTAssertFalse(session.lightsNeedConfirmation)
        XCTAssertEqual(session.prefs.profile, prior.profile)
        XCTAssertEqual(session.prefs.activeSetup?.name, "City")
        XCTAssertTrue(session.writable.isEmpty)
        session.prefs.reserve = 22
        XCTAssertEqual(BoardSession(defaults: defaults, ridesURL: url).prefs.boardName, "Weekend")
    }

    /// The first launch after installing: the alert flashed, then took the trip screen down with it.
    func testStorageThatOpensAMomentLaterRaisesNoAlert() throws {
        let (defaults, url) = try storage()
        var available = false
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { available })
        XCTAssertTrue(session.historyUnavailable)
        XCTAssertNil(session.message)
        session.beginRide()
        XCTAssertEqual(session.message?.title, "Ride history unavailable", "A rider who asks is told")
        available = true
        session.retryRideStorage()
        XCTAssertFalse(session.historyUnavailable)
        XCTAssertNil(session.message)
    }

    func testAfterFirstUnlockALockedLaunchOpensWithoutWaitingForTheScene() throws {
        let (defaults, url) = try storage()
        let marker = url.deletingLastPathComponent().appending(path: "Garage.open")
        let first = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        let id = UUID()
        first.simulateConnection(board: .demo, id: id)
        defaults.set(id.uuidString, forKey: "paired")
        first.prefs.profile.name = "Night"
        first.disconnect()
        let locked = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { false })
        XCTAssertEqual(locked.savedID, id)
        XCTAssertEqual(locked.prefs.boardName, "Night")
        XCTAssertTrue(locked.canConnectForRide)
        XCTAssertNil(locked.message)
    }

    func testUpdatingBeforeAMarkerExistsUsesReadableProtectedHistory() throws {
        let (defaults, url) = try storage()
        let marker = url.deletingLastPathComponent().appending(path: "Garage.open")
        var prefs = Preferences()
        let id = UUID()
        prefs.profile.peripheral = id
        prefs.profile.name = "Day"
        defaults.set(id.uuidString, forKey: "paired")
        defaults.set(try JSONEncoder().encode(prefs), forKey: "garage")
        let ride = try ride()
        try JSONEncoder().encode([ride]).write(to: url)
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { false })
        XCTAssertEqual(session.prefs.rides, [ride])
        XCTAssertEqual(session.prefs.boardName, "Day")
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    }

    func testDamagedButReadableMarkerProvesFirstUnlockAndIsRepaired() throws {
        let (defaults, url) = try storage()
        let marker = url.deletingLastPathComponent().appending(path: "Garage.open")
        try Data().write(to: marker)
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { false })
        XCTAssertNil(session.message)
        XCTAssertEqual(try Data(contentsOf: marker), Data([1]))
    }

    func testUnreadableMarkerCannotLockOutAnUnlockedPhone() throws {
        let (defaults, url) = try storage()
        let marker = url.deletingLastPathComponent().appending(path: "Garage.open")
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { true })
        XCTAssertNil(session.message)
        session.prefs.reserve = 20
        XCTAssertNotNil(defaults.data(forKey: "garage"))
    }

    func testLockedUpdateWithSavedBoardsButNoRidesOrMarker() throws {
        let (defaults, url) = try storage()
        var prefs = Preferences()
        let id = UUID()
        prefs.profile.peripheral = id
        prefs.profile.name = "Weekend"
        defaults.set(try JSONEncoder().encode(prefs), forKey: "garage")
        defaults.set(id.uuidString, forKey: "paired")
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { false })
        XCTAssertEqual(session.savedID, id)
        XCTAssertEqual(session.prefs.boardName, "Weekend")
    }

    func testFreshInstallWaitsWhenLockedAndWritesMarkerAfterOpening() throws {
        let (defaults, url) = try storage()
        let marker = url.deletingLastPathComponent().appending(path: "Garage.open")
        var unlocked = false
        let session = BoardSession(defaults: defaults, ridesURL: url, protectedDataAvailable: { unlocked })
        session.prefs.reserve = 18
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        XCTAssertNil(defaults.data(forKey: "garage"))
        unlocked = true
        session.becameActive()
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        session.prefs.reserve = 21
        XCTAssertEqual(BoardSession(defaults: defaults, ridesURL: url).prefs.reserve, 21)
    }

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: name + "-v1", withExtension: "json")))
    }

    func testOlderGarageKeepsSoundEntriesAndNoBrokenTrust() throws {
        let (defaults, url) = try storage()
        let original = try fixture("garage")
        defaults.set(original, forKey: "garage")
        let store = GarageStore(defaults: defaults, ridesURL: url)
        let prefs = store.load()
        XCTAssertEqual(prefs.profiles.map(\.name), ["Day", "Night"])
        XCTAssertEqual(prefs.reserve, 15)
        XCTAssertEqual(prefs.activeSetup?.name, "City")
        XCTAssertEqual(prefs.trips?.count, 1)
        XCTAssertTrue(prefs.controllerRecords.isEmpty)
        XCTAssertTrue(store.recoveryNeeded)
        try store.save(prefs)
        XCTAssertTrue(defaults.dictionaryRepresentation().contains { $0.key.hasPrefix("garageBackup-") && $0.value as? Data == original })
        let saved = try JSONSerialization.jsonObject(with: XCTUnwrap(defaults.data(forKey: "garage"))) as? [String: Any]
        XCTAssertEqual(saved?["version"] as? Int, 1)
    }

    func testEveryMissingIdentityFieldLocksTheBoardAndLights() throws {
        let (defaults, url) = try storage()
        let id = UUID().uuidString
        defaults.set(id, forKey: "paired")
        defaults.set([id], forKey: "confirmedBeamsPower")
        let encoded = try JSONEncoder().encode(XCTUnwrap(ControllerRecord(.demo)))
        let record = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for field in ["model", "modeCount", "firmware", "motorFirmware", "motorVersionBytes", "escVersionBytes", "motorID"] {
            var damaged = record
            damaged[field] = nil
            let data = try JSONSerialization.data(withJSONObject: ["controllerRecords": [id: damaged]])
            defaults.set(data, forKey: "garage")
            let session = BoardSession(defaults: defaults, ridesURL: url)
            XCTAssertNil(session.baseline, field)
            XCTAssertTrue(session.lightsNeedConfirmation, field)
            XCTAssertTrue(session.writable.isEmpty, field)
        }
    }

    func testOlderRides() throws {
        let rides = try JSONDecoder().decode([Ride].self, from: fixture("rides"))
        XCTAssertEqual(rides.first?.setup.calibration, 1)
        XCTAssertEqual(rides.first?.remaining, 91)
    }

    func testOlderRoute() throws {
        let route = try JSONDecoder().decode(RideRoute.self, from: fixture("route"))
        XCTAssertEqual(route.points.count, 1)
        XCTAssertTrue(route.partial)
    }

    func testOlderLog() throws {
        let log = try JSONDecoder().decode(RideLog.self, from: fixture("log"))
        XCTAssertEqual(log.board.compactMap(\.battery), [94])
        XCTAssertTrue(log.gps.isEmpty)
    }

    func testOlderTrip() throws {
        let trip = try JSONDecoder().decode(TripSnapshot.self, from: fixture("trip"))
        XCTAssertEqual(trip.leg, 0)
        XCTAssertEqual(trip.steps.count, 1)
        XCTAssertEqual(trip.navigator, .coast)
    }

    func testUnlockReloadsGarageAndCheckpointBeforeAnySave() throws {
        let (defaults, url) = try storage()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let session = BoardSession(defaults: defaults, ridesURL: url)
        var garage = Preferences()
        let board = UUID()
        garage.profile.peripheral = board
        garage.profile.name = "Weekend"
        garage.saveSetup(WheelSetup(name: "City", mm: 90, teeth: 66, color: .orange))
        let data = try JSONEncoder().encode(garage)
        defaults.set(data, forKey: "garage")
        defaults.set(board.uuidString, forKey: "paired")
        let last = LastReading(board: board, battery: 70, miles: 12, date: .now)
        defaults.set(try JSONEncoder().encode(last), forKey: "lastReading")
        let pending = try ride(), previous = try ride()
        defaults.set(try JSONEncoder().encode(pending), forKey: "inProgress")
        session.prefs.reserve = 33
        XCTAssertEqual(defaults.data(forKey: "garage"), data)
        try FileManager.default.removeItem(at: url)
        try JSONEncoder().encode([previous]).write(to: url)
        session.becameActive()
        XCTAssertNil(session.message)
        XCTAssertEqual(session.savedID, board)
        XCTAssertEqual(session.lastReading, last)
        XCTAssertEqual(session.prefs.boardName, "Weekend")
        XCTAssertEqual(session.prefs.activeSetup?.name, "City")
        XCTAssertEqual(session.prefs.rides.map(\.id), [pending.id, previous.id])
        XCTAssertNil(defaults.data(forKey: "inProgress"))
        XCTAssertEqual(BoardSession(defaults: defaults, ridesURL: url).prefs.profile, garage.profile)
    }

    func testBlockedHistoryRetainsTripReferencesAndReportsDamageOnRetry() throws {
        let (defaults, url) = try storage()
        let prior = TripRecord(id: UUID(), destination: "Park", start: .now)
        var prefs = Preferences()
        prefs.trips = [prior]
        try defaults.set(JSONEncoder().encode(prefs), forKey: "garage")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let session = BoardSession(defaults: defaults, ridesURL: url)
        session.saveTrip(TripRecord(id: UUID(), destination: "Beach", start: .now))
        session.deleteRide(UUID())
        XCTAssertTrue(session.prefs.trips?.contains(prior) == true)
        try FileManager.default.removeItem(at: url)
        try Data("[{".utf8).write(to: url)
        session.becameActive()
        XCTAssertEqual(session.message?.title, "Couldn’t open all saved data")
    }

    func testFailedRepairKeepsGoodEntriesAndOneOriginalForRetry() throws {
        let (defaults, url) = try storage()
        let good = try ride()
        let data = try JSONEncoder().encode([good, good])
        try data.write(to: url)
        var fail = true
        let store = GarageStore(defaults: defaults, ridesURL: url, writeFile: { data, url in
            if fail { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url, options: .atomic)
        })
        let prefs = store.load()
        XCTAssertEqual(prefs.rides, [good])
        XCTAssertThrowsError(try store.save(prefs))
        fail = false
        try store.save(prefs)
        XCTAssertEqual(try JSONDecoder().decode([Ride].self, from: Data(contentsOf: url)), [good])
        let files = try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(files.first { $0 != url })), data)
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
        XCTAssertNotNil(defaults.data(forKey: "inProgress"))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        session.endRide()
        let finished = try XCTUnwrap(session.prefs.rides.first)
        XCTAssertTrue(session.archivePending, "Nothing may say the ride is saved")
        session.prefs.profile.name = "Weekend"
        let settings = try XCTUnwrap(defaults.data(forKey: "garage"))
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: settings).boardName, "Weekend")
        XCTAssertEqual(try JSONDecoder().decode(Ride.self, from: XCTUnwrap(defaults.data(forKey: "inProgress"))), finished,
                       "The recovery copy is the finished ride, not an earlier checkpoint")
        try FileManager.default.removeItem(at: url)
        // Coastal quit before it could try again: the ride comes back whole, not as a partial one.
        let suite = UUID().uuidString
        let copy = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { copy.removePersistentDomain(forName: suite) }
        for key in ["garage", "paired", "inProgress", "inProgressEnded"] { copy.set(defaults.object(forKey: key), forKey: key) }
        let reopened = BoardSession(defaults: copy, ridesURL: url.deletingLastPathComponent().appending(path: "Reopened.json"))
        XCTAssertEqual(reopened.prefs.rides, [finished])
        XCTAssertFalse(reopened.archivePending)
        session.becameActive()
        XCTAssertFalse(session.archivePending)
        XCTAssertNil(defaults.data(forKey: "inProgress"))
        XCTAssertNil(defaults.object(forKey: "inProgressEnded"))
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

    // MARK: History and settings together (a transfer or an import)

    /// What a relaunch finds after a kill as soon as `file` was written: the disk and the settings at that moment.
    private func afterKill(onceWritten suffix: String, change: (inout Preferences) -> Void) throws -> (before: Preferences, wanted: Preferences, found: Preferences, url: URL) {
        let (defaults, url) = try storage(), (laterDefaults, laterURL) = try storage()
        var armed = false
        let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }) { data, file in
            try data.write(to: file, options: .atomic)
            guard armed, file.lastPathComponent == suffix else { return }
            armed = false
            for name in ["Rides.json", "Rides.json.next"] {
                let from = url.deletingLastPathComponent().appending(path: name)
                guard FileManager.default.fileExists(atPath: from.path) else { continue }
                try FileManager.default.copyItem(at: from, to: laterURL.deletingLastPathComponent().appending(path: name))
            }
            laterDefaults.set(defaults.data(forKey: "garage"), forKey: "garage")
        }
        var before = store.load()
        before.profile.name = "Before"
        before.rides = [try ride()]
        try store.save(before)
        var wanted = before
        change(&wanted)
        armed = true
        try store.save(wanted, requireHistory: true)
        XCTAssertFalse(armed, "The kill came during the save")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.appendingPathExtension("next").path))
        let found = GarageStore(defaults: laterDefaults, ridesURL: laterURL, protectedDataAvailable: { true }).load()
        return (before, wanted, found, laterURL)
    }

    func testAKillBetweenHistoryAndSettingsFinishesBothOnTheNextLaunch() throws {
        let added = try ride()
        for moment in ["Rides.json.next", "Rides.json"] {
            let result = try afterKill(onceWritten: moment) {
                $0.rides = [added] + $0.rides.map { var ride = $0; ride.source = "moved"; return ride }
                $0.profile.name = "After"
            }
            XCTAssertEqual(result.found.rides, result.wanted.rides, moment)
            XCTAssertEqual(result.found.profiles, result.wanted.profiles, moment)
            XCTAssertNotEqual(result.found.rides, result.before.rides)
            XCTAssertFalse(FileManager.default.fileExists(atPath: result.url.appendingPathExtension("next").path), moment)
        }
    }

    func testAFailedStepChangesNeitherHistoryNorSettings() throws {
        let (defaults, url) = try storage()
        var failing: String?
        let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }) { data, file in
            if file.lastPathComponent == failing { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: file, options: .atomic)
        }
        var before = store.load()
        before.profile.name = "Before"
        before.rides = [try ride()]
        try store.save(before)
        var after = before
        after.profile.name = "After"
        after.rides = []
        for name in ["Rides.json.next", "Rides.json"] {
            failing = name
            XCTAssertThrowsError(try store.save(after, requireHistory: true), name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.appendingPathExtension("next").path), name)
            let found = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
            XCTAssertEqual(found.rides, before.rides, name)
            XCTAssertEqual(found.boardName, "Before", name)
        }
        failing = nil
        try store.save(after, requireHistory: true)
        let found = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
        XCTAssertTrue(found.rides.isEmpty)
        XCTAssertEqual(found.boardName, "After")
    }

    /// The new history reached the disk and the write still failed. From then on the step's file decides, whichever
    /// write fails next.
    func testAFailureAfterTheHistoryWentInNeverLeavesHalfAChange() throws {
        enum Failure { case none, afterWriting, beforeWriting, step }
        for next in [Failure.none, .afterWriting, .beforeWriting, .step] {
            let (defaults, url) = try storage(), stepURL = url.appendingPathExtension("next")
            var failure = Failure.none
            let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }) { data, file in
                if failure == .step, file == stepURL { throw CocoaError(.fileWriteOutOfSpace) }
                if failure == .beforeWriting, file == url { throw CocoaError(.fileWriteOutOfSpace) }
                try data.write(to: file, options: .atomic)
                if failure == .afterWriting, file == url { throw CocoaError(.fileWriteUnknown) }
            }
            func relaunched() -> Preferences {
                GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }).load()
            }
            var prefs = store.load()
            prefs.profile.name = "Before"
            prefs.rides = [try ride()]
            try store.save(prefs)
            prefs.profile.name = "Moved"
            prefs.rides = [try ride(), try ride()]
            let moved = prefs.rides
            failure = .afterWriting
            try store.save(prefs, requireHistory: true)
            XCTAssertTrue(store.unfinished, "Saved in its file")

            failure = next
            prefs.profile.name = "Later"
            prefs.rides = []
            if next == .step { XCTAssertThrowsError(try store.save(prefs)) } else { try store.save(prefs) }
            XCTAssertEqual(store.unfinished, next != .none)
            let found = relaunched()
            XCTAssertEqual(found.boardName, next == .step ? "Moved" : "Later", "\(next)")
            XCTAssertEqual(found.rides, next == .step ? moved : [], "\(next)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: stepURL.path))
        }
    }

    func testAFirstVersionMoveThatFailsHalfwayFinishesNextTime() throws {
        let (defaults, url) = try storage()
        let first = try Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "first-garage", withExtension: "json")))
        defaults.set(first, forKey: "garage")
        var failing = true
        let store = GarageStore(defaults: defaults, ridesURL: url, protectedDataAvailable: { true }) { data, file in
            try data.write(to: file, options: .atomic)
            if failing, file == url { throw CocoaError(.fileWriteUnknown) }
        }
        XCTAssertThrowsError(try store.save(store.load()), "Nothing opens until both halves are in place")
        failing = false
        XCTAssertEqual(store.load().rides.count, 3)
        XCTAssertFalse(store.settingsUnavailable)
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

    /// A demo can end with Coastal closed. The next launch clears its photos and never the rider's own.
    func testDemoPhotosGoWhenTheDemoEnds() async throws {
        let (defaults, _) = try storage()
        let own = try await photo(), demo = UUID()
        addTeardownBlock { @MainActor in BoardPhoto.remove(demo) }
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).pngData { context in
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let saved = await BoardPhoto.set(picture, id: demo, temporary: true, defaults: defaults)
        XCTAssertTrue(saved)
        XCTAssertNotNil(BoardPhoto.image(demo))
        BoardPhoto.removeTemporary(in: defaults)
        XCTAssertNil(BoardPhoto.image(demo))
        XCTAssertNotNil(BoardPhoto.image(own))
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.allSatisfy { $0 != "temporaryBoardPhotos" })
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
