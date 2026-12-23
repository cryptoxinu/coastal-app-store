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
        var prefs = Preferences(board: .miniX)
        prefs.parts = Parts(mm: 90, teeth: 66)
        prefs.partsName = "Evenings"
        prefs.parts = nil
        prefs.parts = Parts(mm: 80, teeth: 56)
        XCTAssertFalse(prefs.setupTitle.contains("Evenings"))
    }

    func testAnotherBoardStartsWithItsOwnDefaults() throws {
        let session = BoardSession(defaults: try garage())
        session.simulateConnection(board: .demo, id: UUID())
        session.prefs.boardOverride = .stealth
        session.prefs.appearance.title = "Evenings"
        session.prefs.parts = Parts(mm: 90, teeth: 66)
        session.prefs.reserve = 33
        session.disconnect()
        session.simulateConnection(board: .demo, id: UUID())
        XCTAssertEqual(session.prefs.shownModel, .miniX)
        XCTAssertEqual(session.boardName, BoardModel.miniX.name)
        XCTAssertTrue(session.prefs.setup.stock)
        XCTAssertEqual(session.prefs.reserve, 15)
    }
}
