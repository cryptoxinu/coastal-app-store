import Foundation

// The bench compiles the real timetable reader, router, live matching, timing and ranking. What those files take from
// the rest of the app (maps, weather, battery, storage) pulls in MapKit and UIKit, so it is stood in for here with the
// least that compiles. Nothing here decides a trip: the rider has no battery reading, weather is unknown, streets have
// no data, and a board skates at one speed.

struct FrozenRoute: Equatable, Sendable {}
struct Setup: Equatable, Sendable {}
struct RangeModel: Equatable, Sendable {}
struct LegTiming: Equatable, Sendable { var climb: Double? }
struct LegSeconds: Equatable, Sendable {
    let base: Double
    var hill = 0.0
    var total: Double { base + hill }
    var minutes: Double { total / 60 }
}
struct LegPrediction: Equatable, Sendable {
    let miles: Double, base: Double, exposure: Double, predicted: Double
    let mode: Int
    let setup: Setup
}
struct SkatePace: Equatable, Sendable {
    var speed = 12.0
    var scale = 1.0
    func mph(mode: Int) -> Double { speed }
    func seconds(miles: Double, quality: RouteQuality?, timing: LegTiming?, mode: Int) -> LegSeconds { LegSeconds(base: miles / speed * 3600) }
}
struct TripConditions: Equatable, Sendable { var celsius: Double? }
struct TripUsage: Equatable, Sendable {}
enum Reach: Equatable, Sendable { case ok, tight, short }
struct Arrival: Equatable, Sendable { let reach: Reach }
struct ModePlan: Equatable, Sendable {
    let mode: Int
    let oneWay: Arrival, roundTrip: Arrival
    static func all(_ energy: RangeModel, miles: Double, conditions: TripConditions, charge: Int, reserve: Int, modes: [Int]?) -> [ModePlan] { [] }
    static func pick(_ plans: [ModePlan], current: Int?) -> ModePlan? { nil }
}
struct ChargeReading: Equatable, Sendable {
    let percent: Int
    let date: Date
    func isCurrent(at now: Date) -> Bool { false }
}
enum FullBatteryWarning {
    static let threshold = 95, title = ""
}
struct PlanRider: Equatable, Sendable {
    var charge: ChargeReading?
    var reserve = 15
    var mode: Int?
    var modes: [Int]?
    var energy: RangeModel?
    var pace = SkatePace()
}
struct RideWeather: Equatable, Sendable {
    enum Road: Equatable, Sendable { case dry, wet, rain(Date), ice }
    let road: Road
    static func when(_ date: Date, now: Date, in zone: TimeZone) -> String { "" }
}
enum TripPlanner { static let walkingPath = "" }
enum TripLeg { static let streetRouteMiles = 0.05 }
enum TripTiming {
    static func firstRide(_ option: TripOption) -> (ride: TransitRide, minutes: Double)? {
        var minutes = 0.0
        for step in option.itinerary.steps {
            switch step {
            case .move(let move): minutes += move.minutes + move.station
            case .ride(let ride): return (ride, minutes)
            }
        }
        return nil
    }
    static func leaveBy(_ departure: Date, minutesToPlatform: Double) -> Date { departure - minutesToPlatform * 60 - LiveTransit.margin }
}

actor TimetableStore {
    static let shared = TimetableStore()
    static let configured: URL? = nil
    func refreshIfDue(base: URL, at now: Date) -> Bool { false }
    func timetables(at date: Date) -> [Timetable] { [] }
}
struct RegionPack: Sendable {
    let timeZone: TimeZone
    var store: TimetableStore { .shared }
    var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = timeZone
        return result
    }
    static let bundled = RegionPack(timeZone: TimeZone(identifier: "America/New_York")!)
    static let sanFrancisco = RegionPack(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
    static func zone(at spot: Spot) -> TimeZone { spot.lon < -100 ? sanFrancisco.timeZone : bundled.timeZone }
}
