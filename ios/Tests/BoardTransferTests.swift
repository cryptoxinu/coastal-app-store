import XCTest
@testable import Coastal

@MainActor
final class BoardTransferTests: XCTestCase {
    private func storage() throws -> (UserDefaults, URL) {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try FileManager.default.removeItem(at: root)
        }
        return (defaults, root.appending(path: "Rides.json"))
    }

    private var board: Snapshot {
        var board = Snapshot.demo
        board.ingest(.motorID, [1, 2, 3, 4])
        board.ingest(.motorFirmware, [2, 1, 0])
        return board
    }

    func testMatchMovesHistoryOnlyAfterConfirmationAndLeavesControlsLocked() throws {
        let (defaults, url) = try storage()
        let old = UUID(), new = UUID()
        defaults.set([old.uuidString], forKey: "confirmedBeamsPower")
        defaults.set(old.uuidString, forKey: "paired")
        var original = Preferences()
        GarageStore.scope(&original, to: old)
        original.profile.name = "Harbor"
        original.profile.reported = .miniX
        original.profile.look = .finish(.orangeCamo)
        original.reserve = 25
        original.saveSetup(WheelSetup(name: "Town", mm: 90, teeth: 62, color: .orange))
        original.setup.calibration = 1.04
        original.choose(ChosenRange(miles: 6, mode: 1))
        original.controllerRecords[old.uuidString] = ControllerRecord(board)
        let ride = try XCTUnwrap(Ride(board: board, source: old.uuidString + "/pack", setup: original.setup, at: .now))
        defaults.set(try JSONEncoder().encode(original), forKey: "garage")
        try JSONEncoder().encode([ride]).write(to: url)
        let session = BoardSession(defaults: defaults, ridesURL: url)
        session.simulateConnection(board: board, id: new)
        let match = try XCTUnwrap(session.matchingBoard)
        XCTAssertEqual(match.id, original.selected)
        XCTAssertEqual(session.prefs.profiles.count, 2)
        XCTAssertTrue(session.ownRides.isEmpty)
        XCTAssertFalse(session.transferBoard(match.id, on: UUID()))
        XCTAssertTrue(session.transferBoard(match.id, on: session.linkID))
        XCTAssertEqual(session.prefs.profiles.count, 1)
        XCTAssertEqual(session.prefs.selected, original.selected)
        XCTAssertEqual(session.prefs.boardName, "Harbor")
        XCTAssertEqual(session.prefs.profile.look, .finish(.orangeCamo))
        XCTAssertEqual(session.prefs.setup, original.setup)
        XCTAssertEqual(session.prefs.chosenRange, original.chosenRange)
        XCTAssertEqual(session.prefs.reserve, 25)
        XCTAssertEqual(session.ownRides.map(\.id), [ride.id])
        XCTAssertEqual(session.ownRides.first?.source, new.uuidString + "/pack")
        XCTAssertTrue(session.prefs.controllerRecords.isEmpty)
        XCTAssertTrue(session.lightsNeedConfirmation)
        XCTAssertTrue(session.writable.isEmpty)
        XCTAssertFalse(session.trust.settingsAllowed)
        XCTAssertTrue(session.canConnectForRide, "Recording a ride only reads, so it doesn't wait for controls")
        XCTAssertEqual(defaults.stringArray(forKey: "confirmedBeamsPower"), [])
        defaults.set(new.uuidString, forKey: "paired")
        let again = BoardSession(defaults: defaults, ridesURL: url)
        XCTAssertEqual(again.ownRides.map(\.id), [ride.id])
        XCTAssertEqual(again.prefs.selected, original.selected)
        XCTAssertNil(again.baseline)
        XCTAssertTrue(again.lightsNeedConfirmation)
    }

    func testDeclinePersistsForThisPairUntilForgetAndManualTransferStillWorks() throws {
        let (defaults, url) = try storage()
        let first = BoardSession(defaults: defaults, ridesURL: url)
        let old = UUID(), new = UUID()
        first.simulateConnection(board: board, id: old)
        let profile = first.prefs.selected
        first.disconnect()
        first.simulateConnection(board: board, id: new)
        XCTAssertEqual(first.matchingBoard?.id, profile)
        first.declineTransfer(profile, on: first.linkID)
        defaults.set(new.uuidString, forKey: "paired")
        let again = BoardSession(defaults: defaults, ridesURL: url)
        again.prefs.controllerRecords[new.uuidString] = nil
        again.simulateConnection(board: board, id: new)
        XCTAssertNil(again.matchingBoard)
        XCTAssertTrue(again.transferCandidates.contains { $0.id == profile })
        again.disconnect()
        again.selectBoard(old)
        again.disconnect(forget: true)
        XCTAssertFalse(again.prefs.profiles.contains { $0.declinedMatches.contains(profile) })
    }

    func testNoMotorIdentityNeverSuggestsAMatchAndManualTransferRejectsAnActiveRide() throws {
        let (defaults, url) = try storage()
        let session = BoardSession(defaults: defaults, ridesURL: url)
        session.simulateConnection(board: .demo, id: UUID())
        let old = session.prefs.selected
        session.disconnect()
        session.simulateConnection(board: .demo, id: UUID())
        XCTAssertNil(session.matchingBoard)
        session.beginRide()
        XCTAssertNotNil(session.active)
        XCTAssertFalse(session.transferBoard(old, on: session.linkID))
        session.endRide()
        XCTAssertTrue(session.transferBoard(old, on: session.linkID))
        XCTAssertTrue(session.writable.isEmpty)
    }

    /// Plan learns the rider's pace and keeps the last charge per board. Both belong to the board, not its Bluetooth address.
    func testAMovedBoardTakesPlansPaceAndChecksWithIt() throws {
        let (defaults, url) = try storage()
        let old = UUID(), new = UUID()
        let session = BoardSession(defaults: defaults, ridesURL: url)
        session.simulateConnection(board: board, id: old)
        let profile = session.prefs.selected
        session.disconnect()
        session.simulateConnection(board: board, id: new)
        func check(_ actual: Double) -> TimingCheck {
            TimingCheck(base: 600, exposure: 60, actual: actual, predicted: 660, date: Date(timeIntervalSince1970: 1_800_000_000 + actual),
                        setup: Setup(model: .miniX))
        }
        defaults.set(try JSONEncoder().encode([check(700), check(710)]), forKey: "plan.timing." + old.uuidString)
        defaults.set(try JSONEncoder().encode([check(720)]), forKey: "plan.timing." + new.uuidString)
        defaults.set(try JSONEncoder().encode(ChargeReading(percent: 80, date: .now)), forKey: "plan.charge." + old.uuidString)
        _ = TripCheckStore.add(TripCheck(expected: 10, used: 12, board: old.uuidString), board: old.uuidString, in: defaults)
        let plan = PlanModel(planner: .forArguments(["-plan-sample"]), defaults: defaults)
        session.forgetsPlanLearning(in: plan)
        XCTAssertTrue(session.transferBoard(profile, on: session.linkID))
        XCTAssertEqual(plan.timing(for: new.uuidString).map(\.actual), [700, 710, 720])
        XCTAssertEqual(plan.checks.map(\.board), [new.uuidString])
        XCTAssertTrue(plan.timing(for: old.uuidString).isEmpty)
        // The old address stays nowhere.
        XCTAssertNil(defaults.data(forKey: "plan.timing." + old.uuidString))
        XCTAssertNil(defaults.data(forKey: "plan.charge." + old.uuidString))
    }
}
