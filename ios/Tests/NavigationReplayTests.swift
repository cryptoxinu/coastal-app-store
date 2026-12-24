import XCTest
@testable import Coastal

/// The measurements a navigator is judged on, over made-up rides. The table is in the test log, on lines that start
/// with REPLAY.
final class NavigationReplayTests: XCTestCase {
    /// The most seconds a rider may ride on before the phone says they left the route.
    private static let notice: [String: Double] = ["missed on foot": 35, "missed 5 mph": 22, "missed 12 mph": 10, "missed 24 mph": 8,
                                                   "parallel street": 12, "U-turn": 8]

    private static let plain = ["walk 3 mph", "ride 5 mph", "ride 12 mph", "ride 24 mph", "late course 18 mph", "late course 24 mph"]

    /// The table, and the limits every ride has to stay inside.
    func testEveryReplayStaysInsideItsLimits() {
        print(ReplayResult.heading)
        for ride in ReplayRide.all {
            let result = ride.measure(), name = ride.name
            print(result.row)
            // Drift the phone doesn't own up to can still look like a turn now and then.
            XCTAssertLessThanOrEqual(result.falseOffRoute, name == "tall buildings" ? 4 : 0, "\(name): called off route while on it")
            XCTAssertEqual(result.unnoticed, 0, "\(name): never noticed")
            if let most = Self.notice[name] { XCTAssertLessThanOrEqual(ReplayResult.most(result.noticed), most, "\(name): noticed late") }
            XCTAssertLessThanOrEqual(100 * result.wrong / result.seconds, 5, "\(name): shown in the wrong place")
            XCTAssertLessThanOrEqual(result.backwards / result.runs, 5, "\(name): progress taken back")
            XCTAssertEqual(result.twice, 0, "\(name): said twice")
            XCTAssertEqual(result.late, 0, "\(name): said after the turn")
            XCTAssertEqual(result.whileStopped, 0, "\(name): said while standing")
            // Nothing in the way: every turn is said, in time to act on it.
            if Self.plain.contains(name) {
                XCTAssertEqual(result.silent, 0, "\(name): a turn never said")
                XCTAssertGreaterThanOrEqual(ReplayResult.median(result.leads["approach"] ?? []), 10, "\(name): told late to get ready")
                XCTAssertGreaterThanOrEqual(ReplayResult.least(result.leads["now"] ?? []), 1, "\(name): said too late to turn")
            }
        }
    }
}
