import XCTest
@testable import Coastal

final class BoardReadingTests: XCTestCase {
    @MainActor
    func testUnofferedFirmwareAndCountAreNotFaultsAndDoNotUnlock() throws {
        for field in [Field.firmware, .modeCount] {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            var board = Snapshot.demo
            let now = Date.now
            let session = BoardSession(defaults: defaults)
            session.runsClock = false
            session.clock = { now }
            board.ingest(field, [])
            session.simulateConnection(board: board, id: UUID())
            for seconds in [1.0, 22, 29] { session.tick(at: now + seconds) }
            XCTAssertEqual(session.status, .live)
            XCTAssertTrue(session.firstConnection)
            XCTAssertTrue(session.discoveryComplete)
            XCTAssertTrue(board.report(access: session.access, simulated: false, discoveryComplete: true).contains("Not offered"))
            XCTAssertNotNil(session.missingReading, "The display must not clear the underlying lock")
            XCTAssertTrue(session.writable.isEmpty)
            XCTAssertEqual(session.trust, .inspection)
            XCTAssertNil(session.baseline)
        }
    }

    func testFindingsUseReportedModelAndNeverGuessAMissingPackOrBeams() {
        var board = Snapshot.demo
        board.ingest(.model, [3])
        board.ingest(.packModel, [])
        board.ingest(.packFirmware, [])
        board.ingest(.lights, [])
        board.ingest(.firmware, [])
        let findings = BoardFindings(board: board, discovered: Set(board.values.keys))
        XCTAssertEqual(findings.rows.map(\.value), ["Boosted Plus", nil, "3", nil, nil])
        XCTAssertEqual(board.fewerModes, "This board usually has 4 modes but reports 3. Coastal uses the 3 it reports.")
        board.ingest(.modeCount, [5])
        XCTAssertNil(board.fewerModes)
        board.ingest(.modeCount, [])
        XCTAssertNil(board.fewerModes)
    }

    func testRecallUsesTheReportedDualPlusAndNeverReliesOnAssumedCapacity() {
        var board = Snapshot.demo
        board.ingest(.model, [2])
        XCTAssertFalse(board.needsRecallCheck)
        board.ingest(.packFirmware, [])
        board.ingest(.packModel, Array("B2SR".utf8))
        XCTAssertTrue(board.needsRecallCheck)
        board.ingest(.packModel, [])
        board.ingest(.capacity, [0, 9, 61, 0])
        XCTAssertTrue(board.needsRecallCheck)
        board.ingest(.model, [1])
        XCTAssertFalse(board.needsRecallCheck)
    }

    func testARecallCheckHoldsForThePackTheRiderLookedAt() throws {
        var board = Snapshot.demo, profile = BoardProfile(id: UUID())
        board.ingest(.packID, [])
        XCTAssertFalse(profile.recallChecked(board))
        profile.checkRecall(board)
        XCTAssertTrue(profile.recallChecked(board))
        board.ingest(.packID, [1, 0, 0, 0])
        XCTAssertFalse(profile.recallChecked(board), "A pack that reports itself later gets its own check")
        profile.checkRecall(board)
        profile = try JSONDecoder().decode(BoardProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertTrue(profile.recallChecked(board))
        board.ingest(.packID, [2, 0, 0, 0])
        XCTAssertFalse(profile.recallChecked(board), "A swapped pack asks again")
    }

    func testRemoteChargeClockCountsOnlyRecordedTimeAfterTheTap() throws {
        var prefs = Preferences()
        let now = Date.now
        let setup = Setup(model: .miniX)
        func ride(_ start: Double, _ end: Double) throws -> Ride {
            var ride = try XCTUnwrap(Ride(board: .demo, source: "deck", setup: setup, at: now + start))
            ride.end = now + end
            return ride
        }
        prefs.rides = try [ride(-7200, -3600), ride(-300, 600), ride(3600, 4200)]
        XCTAssertNil(prefs.remoteRideTime(active: nil))
        prefs.remoteChargedAt = now
        let stored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(stored.remoteChargedAt, now)
        XCTAssertEqual(prefs.remoteRideTime(active: nil), 1200)
        XCTAssertEqual(prefs.remoteRideTime(active: try ride(5000, 5300)), 1500)
        prefs.remoteChargedAt = now + 5400
        XCTAssertEqual(prefs.remoteRideTime(active: nil), 0)
    }
}
