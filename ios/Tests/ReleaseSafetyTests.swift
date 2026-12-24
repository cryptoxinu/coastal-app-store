import XCTest
@testable import Coastal

final class ReleaseSafetyTests: XCTestCase {
    /// The App Store refuses an app whose widgets carry another version or build.
    func testWidgetsCarryTheAppsVersion() throws {
        func version(_ bundle: Bundle) throws -> [String] {
            try ["CFBundleShortVersionString", "CFBundleVersion"].map { key in
                try XCTUnwrap(bundle.object(forInfoDictionaryKey: key) as? String, key)
            }
        }
        let app = try version(.main)
        XCTAssertNotNil(app[0].wholeMatch(of: /\d+\.\d+\.\d+/), app[0])
        XCTAssertGreaterThan(try XCTUnwrap(Int(app[1])), 0)
        let folder = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let extensions = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "appex" }
        XCTAssertFalse(extensions.isEmpty)
        for url in extensions {
            XCTAssertEqual(try version(try XCTUnwrap(Bundle(url: url))), app, url.lastPathComponent)
        }
    }

    func testFirmwareMustBeExactForBeamsAndModes() {
        var board = Snapshot.demo
        let now = Date.now
        board.ingest(.speed, [0, 0], at: now.addingTimeInterval(-2))
        board.ingest(.speed, [0, 0], at: now)
        for raw in ["2.7.+1", "2.7.01", "2.7.-0", "2.7.2\0custom", " 2.7.1", "v2.7.2\n", "2.7.3"] {
            board.ingest(.firmware, Array(raw.utf8))
            XCTAssertFalse(board.permits(.lights, [0]))
            XCTAssertNil(ModeRequest(board, target: 1, baseline: ControllerRecord(board), at: now))
        }
        for raw in ["2.7.0", "v2.7.1", "V2.7.2\0\0"] {
            board.ingest(.firmware, Array(raw.utf8))
            XCTAssertTrue(board.permits(.lights, [0]))
            XCTAssertNotNil(ModeRequest(board, target: 1, baseline: ControllerRecord(board), at: now))
        }
    }

    func testFourthMotorVersionByteIsPartOfComparison() throws {
        var board = Snapshot.demo
        board.ingest(.motorFirmware, [2, 7, 1, 4])
        let saved = try XCTUnwrap(ControllerRecord(board))
        board.ingest(.motorFirmware, [2, 7, 1, 5])
        XCTAssertTrue(saved.conflicts(with: board))
        XCTAssertNotEqual(saved, ControllerRecord(board))
        XCTAssertEqual(saved.differences(from: try XCTUnwrap(ControllerRecord(board))), ["motor firmware"])
    }
}

extension ReleaseSafetyTests {
    func testOnlyAVerifiedLinkGainsWriteOrSubscriptionAccess() {
        for trust in LinkTrust.allCases {
            XCTAssertEqual(trust.settingsAllowed, trust == .verified)
            XCTAssertEqual(trust.subscriptionsAllowed, trust == .verified)
            guard trust != .verified else { continue }
            for field in Field.allCases {
                for recording in [true, false] {
                    for readable in [true, false] {
                        XCTAssertFalse(SubscriptionPlan(trust: trust, recording: recording, inspecting: true)
                            .wants(field, readable: readable))
                    }
                }
            }
        }
    }

    /// A reply and a notification arrive through the same callback, so nothing a command reads may notify.
    func testParkedSubscriptionsNeverCoverCommandInputs() {
        let parked = SubscriptionPlan(trust: .verified, recording: false, inspecting: true)
        XCTAssertEqual(Set(Field.allCases.filter { parked.wants($0, readable: true) }), [.battery, .odometer])
        let recording = SubscriptionPlan(trust: .verified, recording: true)
        XCTAssertEqual(Set(Field.allCases.filter { recording.wants($0, readable: true) }),
                       [.battery, .odometer, .speed, .charging, .mode, .power])
    }

    func testExcludedFieldsAreNeverSettable() {
        XCTAssertEqual(Field.settable, [.mode, .lights, .startup, .brightness, .pattern])
        for prefix in ["7DC55DEC", "7DC5BB39", "7DC5C19D", "7DC56BFC"] {
            XCTAssertFalse(Field.settable.contains { $0.uuid.hasPrefix(prefix) })
        }
        XCTAssertFalse(Field.allCases.contains { $0.uuid.hasPrefix("5885652") || $0.service.hasPrefix("5885652") })
        XCTAssertFalse(BoardServices.supported.contains { $0.hasPrefix("5885652") })
    }

    func testLostReadingsAreNeverPendingForever() {
        let now = Date.now
        var reads = ReadSchedule()
        reads.begin(.speed, at: now)
        XCTAssertFalse(reads.mayStart(.speed, at: now))
        XCTAssertTrue(reads.stalled(at: now.addingTimeInterval(12)).isEmpty)
        XCTAssertEqual(reads.stalled(at: now.addingTimeInterval(13)), [.speed])
        XCTAssertTrue(reads.finish(.speed))
        XCTAssertFalse(reads.finish(.speed))
        reads.record(.speed, succeeded: false, at: now)
        XCTAssertFalse(reads.mayStart(.speed, at: now.addingTimeInterval(1)))
        XCTAssertTrue(reads.mayStart(.speed, at: now.addingTimeInterval(2)))
    }
}

#if DEBUG && targetEnvironment(simulator)
extension ReleaseSafetyTests {
    @MainActor
    func testReplacementRecordRequiresANewReadOnlyConnection() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = BoardSession(defaults: defaults)
        let id = UUID()
        session.simulateConnection(board: .demo, id: id)
        XCTAssertTrue(session.recordMatches)
        session.disconnect()
        let miles = session.lastMileage
        XCTAssertNotNil(miles)
        var changed = Snapshot.demo
        changed.ingest(.motorFirmware, [2, 7, 1, 9])
        session.simulateConnection(board: changed, id: id)
        XCTAssertFalse(session.recordMatches)
        XCTAssertNil(session.currentMileage, "A changed board can't add mileage")
        session.beginRide()
        XCTAssertNil(session.active)
        XCTAssertEqual(session.lastMileage, miles)
        session.removeBaseline()
        session.saveBaseline()
        XCTAssertEqual(session.state, .offline)
        XCTAssertNil(session.baseline)
        XCTAssertFalse(session.recordMatches)
        XCTAssertTrue(session.writable.isEmpty)
        XCTAssertEqual(session.hold, .disconnected)
        guard session.state == .offline else { return }
        session.simulateConnection(board: changed, id: id)
        XCTAssertTrue(session.recordMatches)
        XCTAssertEqual(session.trust, .recorded)
        XCTAssertTrue(session.writable.isEmpty)
    }

    /// Another motor starts its own distance. With the old record gone, only this moment can tell them apart.
    @MainActor
    func testRemovingTheRecordOfAnotherMotorAlsoEndsItsMileage() throws {
        for (swapped, offline) in [(false, false), (false, true), (true, false), (true, true)] {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let session = BoardSession(defaults: defaults)
            let id = UUID()
            var board = Snapshot.demo
            board.ingest(.motorID, [1, 2, 3, 4])
            session.simulateConnection(board: board, id: id)
            session.disconnect()
            XCTAssertNotNil(session.lastMileage)
            board.ingest(swapped ? .motorID : .motorFirmware, swapped ? [5, 6, 7, 8] : [2, 7, 1, 9])
            session.simulateConnection(board: board, id: id)
            if offline { session.disconnect() }
            session.removeBaseline()
            XCTAssertEqual(session.lastMileage == nil, swapped, "swapped \(swapped), offline \(offline)")
        }
    }

    /// One bad reading of the motor ID is taken back by the next good one, even while something else still differs.
    @MainActor
    func testAMotorThatAnswersAsItselfAgainKeepsItsMileage() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = BoardSession(defaults: defaults)
        let id = UUID()
        var board = Snapshot.demo
        board.ingest(.motorID, [1, 2, 3, 4])
        session.simulateConnection(board: board, id: id)
        session.disconnect()
        board.ingest(.motorID, [5, 6, 7, 8])
        session.simulateConnection(board: board, id: id)
        session.disconnect()
        board.ingest(.motorID, [1, 2, 3, 4])
        board.ingest(.motorFirmware, [2, 7, 1, 9])
        session.simulateConnection(board: board, id: id)
        XCTAssertTrue(session.boardChanged)
        session.removeBaseline()
        XCTAssertNotNil(session.lastMileage)
    }
}
#endif

extension ReleaseSafetyTests {
    func testRideRefreshHasOneDeadlineAndRecoversOnlyWithCurrentReadings() {
        let now = Date()
        var refresh = RideRefresh()
        XCTAssertEqual(refresh.evaluate(ready: false, at: now), .refresh)
        XCTAssertEqual(refresh.evaluate(ready: false, at: now.addingTimeInterval(8)), .waiting)
        XCTAssertEqual(refresh.evaluate(ready: true, at: now.addingTimeInterval(9)), .current)
        XCTAssertEqual(refresh.evaluate(ready: false, at: now.addingTimeInterval(20)), .refresh)
        XCTAssertEqual(refresh.evaluate(ready: false, at: now.addingTimeInterval(31)), .waiting)
        XCTAssertEqual(refresh.evaluate(ready: false, at: now.addingTimeInterval(32)), .interrupted)
        XCTAssertEqual(refresh.evaluate(ready: true, at: now.addingTimeInterval(33)), .interrupted)
    }
}

#if DEBUG && targetEnvironment(simulator)
extension ReleaseSafetyTests {
    @MainActor
    func testFailedRideEncodingPreservesRecoveryUntilSuccessfulSave() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = BoardSession(defaults: defaults)
        session.simulateConnection(board: .demo, id: UUID())
        session.beginRide()
        session.prefs.profile.tuning["invalid"] = .nan
        session.endRide()
        let saved = try JSONDecoder().decode(Ride.self, from: XCTUnwrap(defaults.data(forKey: "inProgress")))
        XCTAssertEqual(saved, session.prefs.rides.first)
        session.beginRide()
        XCTAssertNil(session.active)
        session.prefs.profile.tuning["invalid"] = nil
        XCTAssertNil(defaults.data(forKey: "inProgress"))
        let restored = BoardSession(defaults: defaults)
        XCTAssertEqual(restored.prefs.rides.count, 1)
        session.beginRide()
        session.prefs.profile.tuning["invalid"] = .nan
        session.endRide()
        session.prefs.rides.removeFirst()
        session.prefs.profile.tuning["invalid"] = nil
        XCTAssertNil(defaults.data(forKey: "inProgress"))
        XCTAssertEqual(BoardSession(defaults: defaults).prefs.rides.count, 1)
        session.beginRide()
        XCTAssertNotNil(session.active)
    }
}
#endif
