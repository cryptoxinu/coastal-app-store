import Foundation
@testable import Coastal

/// The clocks of the New York places most fixtures use. Times on screen follow the trip, whatever zone the tests run in.
let newYorkZone = RegionPack.bundled.timeZone
func newYorkTime(_ date: Date) -> String { RegionClock.time(date, in: newYorkZone) }
