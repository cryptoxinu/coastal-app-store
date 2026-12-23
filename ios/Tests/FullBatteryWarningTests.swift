import XCTest
@testable import Coastal

final class FullBatteryWarningTests: XCTestCase {
    private struct Safety: Decodable {
        struct Row: Decodable {
            let percent: UInt8
            let charging, warn: Bool
        }
        let fullBatteryPercent: Int
        let cases: [Row]
    }

    func testDownhillWarningNeedsFreshBatteryAndCharger() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "safety", withExtension: "json"))
        let vectors = try JSONDecoder().decode(Safety.self, from: Data(contentsOf: url))
        XCTAssertEqual(FullBatteryWarning.threshold, vectors.fullBatteryPercent)
        let now = Date.now
        var board = Snapshot.demo
        for row in vectors.cases {
            board.ingest(.battery, [row.percent], at: now)
            board.ingest(.charging, [row.charging ? 1 : 0], at: now)
            XCTAssertEqual(FullBatteryWarning.applies(to: board, at: now), row.warn)
        }
        board.ingest(.charging, [0], at: now)
        XCTAssertFalse(FullBatteryWarning.applies(to: board, at: now + 26))
        board.ingest(.charging, [0], at: now + 36)
        XCTAssertFalse(FullBatteryWarning.applies(to: board, at: now + 36))
        board.ingest(.battery, [100], at: now)
        board.ingest(.charging, [], at: now)
        XCTAssertFalse(FullBatteryWarning.applies(to: board, at: now))
    }

    func testDismissalStaysWithThisBoardAndCharge() throws {
        var profile = BoardProfile(id: UUID())
        profile.fullChargeDismissed = true
        profile = try JSONDecoder().decode(BoardProfile.self, from: JSONEncoder().encode(profile))
        let now = Date.now
        var board = Snapshot.demo
        board.ingest(.battery, [98], at: now)
        board.ingest(.charging, [0], at: now)
        XCTAssertFalse(profile.showFullBatteryWarning(board, at: now))
        XCTAssertTrue(BoardProfile(id: UUID()).showFullBatteryWarning(board, at: now))
        board.ingest(.battery, [94], at: now)
        XCTAssertFalse(profile.shouldResetWarning(board, at: now))
        board.ingest(.charging, [1], at: now)
        XCTAssertTrue(profile.shouldResetWarning(board, at: now))
    }
}
