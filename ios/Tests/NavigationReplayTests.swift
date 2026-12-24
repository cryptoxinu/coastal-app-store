import XCTest
@testable import Coastal

/// The measurements a navigator is judged on, over made-up rides. The table is in the test log, on lines that start
/// with REPLAY.
final class NavigationReplayTests: XCTestCase {
    func testMeasuresEveryReplay() {
        print(ReplayResult.heading)
        for ride in ReplayRide.all { print(ride.measure().row) }
    }
}
