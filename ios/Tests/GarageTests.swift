import XCTest
@testable import Coastal

@MainActor
final class GarageTests: XCTestCase {
    private func garage() throws -> UserDefaults {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testLostLinkAfterModelReplyLeavesSavedBoardAlone() throws {
        let defaults = try garage()
        let id = UUID()
        defaults.set(id.uuidString, forKey: "paired")
        let session = BoardSession(defaults: defaults)
        session.simulateConnection(board: .demo, id: id)
        session.disconnect()
        session.simulateModelReply(.stealth, id: UUID())
        session.disconnect()
        XCTAssertEqual(session.prefs.shownModel, .miniX)
        XCTAssertEqual(BoardSession(defaults: defaults).prefs.shownModel, .miniX)
    }

    func testConflictingModelWaitsForAcceptance() throws {
        let session = BoardSession(defaults: try garage())
        let id = UUID()
        session.simulateConnection(board: .demo, id: id)
        session.disconnect()
        var changed = Snapshot.demo
        changed.ingest(.model, [4])
        session.simulateConnection(board: changed, id: id)
        XCTAssertTrue(session.boardChanged)
        XCTAssertEqual(session.prefs.setup.miles(ticks: 100000), 3.6128, accuracy: 1e-6)
        session.useNewDetails(on: session.linkID)
        XCTAssertEqual(session.prefs.shownModel, .stealth)
        XCTAssertFalse(session.trust.settingsAllowed)
    }

    func testStockCannotReuseAnOldNameOnNewParts() {
        var prefs = Preferences()
        prefs.profile.reported = .miniX
        let wheel = WheelSetup(name: "Evenings", mm: 90, teeth: 66, color: .orange)
        prefs.saveSetup(wheel)
        prefs.profile.activeSetup = nil
        XCTAssertEqual(prefs.setupTitle, "Stock · 80 mm · 56T")
        prefs.saveSetup(WheelSetup(name: "New", mm: 80, teeth: 56, color: .blue))
        XCTAssertEqual(prefs.setups.first, wheel)
        XCTAssertFalse(prefs.setupTitle.contains("Evenings"))
    }

    func testAnotherBoardStartsWithItsOwnDefaults() throws {
        let session = BoardSession(defaults: try garage())
        session.simulateConnection(board: .demo, id: UUID())
        session.prefs.setModel(.stealth, reported: false)
        session.prefs.profile.name = "Evenings"
        session.prefs.fit(Parts(mm: 90, teeth: 66))
        session.prefs.reserve = 33
        session.disconnect()
        session.simulateConnection(board: .demo, id: UUID())
        XCTAssertEqual(session.prefs.shownModel, .miniX)
        XCTAssertEqual(session.boardName, BoardModel.miniX.name)
        XCTAssertTrue(session.prefs.setup.stock)
        XCTAssertEqual(session.prefs.reserve, 15)
    }
}

extension GarageTests {
    func testSameDimensionsKeepSeparateTuningAndRangeOnEveryBoard() throws {
        let a = UUID(), b = UUID()
        var p = Preferences()
        GarageStore.scope(&p, to: a)
        p.profile.reported = .miniX
        var wheels = WheelSetup(name: "Day", mm: 90, teeth: 66, color: .orange)
        p.saveSetup(wheels)
        p.setup.calibration = 1.08
        p.choose(ChosenRange(miles: 9, mode: 2))
        let original = p.setup
        p.saveSetup(WheelSetup(name: "Night", mm: 90, teeth: 66, color: .blue))
        XCTAssertFalse(original.sameParts(as: p.setup))
        XCTAssertEqual(p.setup.calibration, 1)
        XCTAssertNil(p.chosenRange)
        wheels.color = .violet
        wheels.name = "Weekend"
        p.saveSetup(wheels)
        XCTAssertEqual(p.setup, original)
        XCTAssertEqual(p.chosenRange?.miles, 9)
        GarageStore.scope(&p, to: b)
        p.profile.reported = .plus
        p.profile.activeSetup = wheels.id
        XCTAssertEqual(p.setup.calibration, 1)
        XCTAssertNil(p.chosenRange)
        p.setup.calibration = 0.94
        wheels.teeth = 60
        p.saveSetup(wheels)
        XCTAssertEqual(p.setup.calibration, 1)
        XCTAssertFalse(original.sameParts(as: p.setup))
        GarageStore.scope(&p, to: a)
        XCTAssertEqual(p.setup.calibration, 1)
        XCTAssertNil(p.chosenRange)
        p.deleteSetup(wheels.id)
        XCTAssertTrue(p.setup.stock)
        GarageStore.scope(&p, to: b)
        XCTAssertTrue(p.setup.stock)
    }

    func testRideFileSurvivesDeletionAndSettingsEdits() throws {
        let defaults = try garage()
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "history")
        let session = BoardSession(defaults: defaults, ridesURL: url)
        let id = UUID()
        defaults.set(id.uuidString, forKey: "paired")
        session.simulateConnection(board: .demo, id: id)
        let wheels = WheelSetup(name: "Day", mm: 90, teeth: 66, color: .teal)
        session.prefs.saveSetup(wheels)
        let snapshot = session.prefs.setup
        session.beginRide()
        XCTAssertEqual(session.watchPacket(at: .now).setup, "Day")
        session.endRide()
        let before = try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber
        session.prefs.deleteSetup(wheels.id)
        session.prefs.profile.name = "My board"
        let after = try FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? NSNumber
        XCTAssertEqual(try XCTUnwrap(before), after)
        let restored = BoardSession(defaults: defaults, ridesURL: url)
        XCTAssertTrue(restored.prefs.setup.stock)
        XCTAssertEqual(restored.prefs.rides.first?.setup, snapshot)
        XCTAssertEqual(restored.prefs.rides.first?.setupName, "Day")
        XCTAssertEqual(restored.boardName, "My board")
    }

    func testUnreadableHistoryIsSetAsideBeforeAnotherSave() throws {
        let defaults = try garage()
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "history")
        let broken = Data("[{".utf8)
        try broken.write(to: url)
        let session = BoardSession(defaults: defaults, ridesURL: url)
        XCTAssertNotNil(session.message)
        session.prefs.reserve = 22
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        XCTAssertNotEqual(files.first, url)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(files.first)), broken)
    }
}

extension GarageTests {
    func testSwitchRestoresProfileAndBlocksDuringRide() throws {
        let defaults = try garage()
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "history")
        let session = BoardSession(defaults: defaults, ridesURL: url)
        let a = UUID(), b = UUID()
        session.simulateConnection(board: .demo, id: a)
        // This test switches offline. RadioReplay covers auto-connecting on selection.
        session.autoConnect = false
        session.prefs.profile.name = "Evenings"
        session.prefs.profile.look = .finish(.orangeCamo)
        session.prefs.reserve = 30
        session.prefs.choose(ChosenRange(miles: 12, mode: 2))
        session.disconnect()
        session.simulateConnection(board: .demo, id: b)
        session.autoConnect = false
        XCTAssertEqual(session.prefs.profile.look, .stock)
        XCTAssertNil(session.prefs.chosenRange)
        session.beginRide()
        XCTAssertNotNil(session.active)
        session.selectBoard(a)
        XCTAssertEqual(session.savedID, b)
        session.endRide()
        session.selectBoard(a)
        XCTAssertFalse(session.connected)
        XCTAssertEqual(session.savedID, a)
        XCTAssertEqual(session.boardName, "Evenings")
        XCTAssertEqual(session.prefs.chosenRange?.miles, 12)
        let restored = BoardSession(defaults: defaults, ridesURL: url)
        XCTAssertEqual(restored.prefs.reserve, 30)
        XCTAssertEqual(restored.prefs.profile.look, .finish(.orangeCamo))
        restored.selectBoard(b)
        XCTAssertEqual(restored.prefs.reserve, 15)
        XCTAssertNil(restored.prefs.chosenRange)
    }

    func testWidgetKeepsRangeOnRenameButDropsItOnSameSizeSwitch() throws {
        let session = BoardSession(defaults: try garage())
        session.simulateConnection(board: .demo, id: UUID())
        var wheels = WheelSetup(name: "Day", mm: 90, teeth: 66, color: .blue)
        session.prefs.saveSetup(wheels)
        func snapshot(_ previous: WidgetSnapshot?) -> WidgetSnapshot {
            WidgetSnapshot(session, packet: session.watchPacket(at: .now), previous: previous)
        }
        let first = snapshot(nil)
        XCTAssertNotNil(first.range)
        session.disconnect()
        wheels.name = "Evening"
        session.prefs.saveSetup(wheels)
        let renamed = snapshot(first)
        XCTAssertEqual(renamed.range, first.range)
        session.prefs.saveSetup(WheelSetup(name: "Evening", mm: 90, teeth: 66, color: .blue))
        let other = snapshot(renamed)
        XCTAssertNotEqual(other.setupID, renamed.setupID)
        XCTAssertNil(other.range)
    }
}
