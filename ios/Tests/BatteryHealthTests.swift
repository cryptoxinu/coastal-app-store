import XCTest
@testable import Coastal

/// Battery health against the cases both apps share, and the iPhone's own inputs: weather and pack IDs.
final class BatteryHealthTests: XCTestCase {
    struct Vectors: Decodable {
        struct Readings: Decodable {
            let name: String
            let now: Double
            let doubt: Double
            /// Level, noise, day and points spent.
            let readings: [[Double]]
            let value: Double?
            let low: Double
            let high: Double
            let needs: Int
            let used: Int
            let changed: Double?
            let trend: [[Double]]
            let kg: Double?
        }
        struct RideRow: Decodable {
            let day: Double
            let mode: Int
            let initial: Int
            let spent: Int
            let miles: Double
        }
        struct Step: Decodable {
            let kind: String
            let miles: Double
            let change: Double
        }
        struct Rides: Decodable {
            let name: String
            let model: Int
            let pack: Int
            let mm: Int
            let teeth: Int
            let mode: Int
            let now: Double
            let rides: [RideRow]
            let value: Double?
            let low: Double
            let high: Double
            let needs: Int
            let counted: Int
            let steps: [Step]
            let kg: Double?
        }
        let tolerance: Double
        let readings: [Readings]
        let rideTolerance: Double
        let rides: [Rides]
    }

    private func vectors() throws -> Vectors {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "health", withExtension: "json"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    private func date(_ day: Double) -> Date { Date(timeIntervalSinceReferenceDate: day * 86400) }

    /// Twenty-minute rides on a demo board, as the shared cases describe them.
    private func history(_ rows: [Vectors.RideRow], model: BoardModel, setup: Setup, source: String = "deck",
                         celsius: Double? = nil) throws -> [Ride] {
        var board = Snapshot.demo
        board.ingest(.model, [UInt8(model.rawValue)])
        board.ingest(.modeCount, [UInt8(model.modeCount)])
        return try rows.map { row in
            board.ingest(.mode, [UInt8(row.mode)])
            board.ingest(.battery, [UInt8(row.initial)])
            var ride = try XCTUnwrap(Ride(board: board, source: source, setup: setup, at: date(row.day)))
            ride.ticks += UInt32(setup.ticks(miles: row.miles).rounded())
            ride.remaining = row.initial - row.spent
            ride.end = date(row.day).addingTimeInterval(1200)
            ride.celsius = celsius
            return ride
        }
    }

    private func report(_ rides: [Ride], model: BoardModel, setup: Setup, mode: Int = 2, pack: Int? = 2, now: Double,
                        source: String = "deck", kilograms: Double? = nil) throws -> BatteryHealthReport {
        try XCTUnwrap(RangeModel(history: rides, source: source, setup: setup, modes: model.modeCount, current: mode,
                                 model: model, pack: pack, now: date(now), kilograms: kilograms).wear)
    }

    func testSharedReadings() throws {
        let v = try vectors()
        XCTAssertFalse(v.readings.isEmpty)
        for row in v.readings {
            let readings = row.readings.map { BatteryHealth.Reading(level: $0[0], noise: $0[1], day: $0[2], spent: Int($0[3])) }
            let health = BatteryHealth(readings, now: row.now, doubt: row.doubt, kilograms: row.kg)
            XCTAssertEqual(health.value == nil, row.value == nil, row.name)
            if let value = health.value, let expected = row.value {
                XCTAssertEqual(value, expected, accuracy: v.tolerance, row.name)
                XCTAssertEqual(health.low, row.low, accuracy: v.tolerance, row.name)
                XCTAssertEqual(health.high, row.high, accuracy: v.tolerance, row.name)
                XCTAssertLessThanOrEqual(value, 1, row.name)
            }
            XCTAssertEqual(health.needs, row.needs, row.name)
            XCTAssertEqual(health.readings, row.used, row.name)
            XCTAssertEqual(health.changed, row.changed, row.name)
            let trend = BatteryHealth.trend(readings, now: row.now, doubt: row.doubt, kilograms: row.kg)
            XCTAssertEqual(trend.count, row.trend.count, row.name)
            for (point, expected) in zip(trend, row.trend) {
                XCTAssertEqual(point.day, expected[0], accuracy: v.tolerance, row.name)
                XCTAssertEqual(point.value, expected[1], accuracy: v.tolerance, row.name)
            }
        }
    }

    func testSharedRides() throws {
        let v = try vectors()
        XCTAssertFalse(v.rides.isEmpty)
        for row in v.rides {
            let model = try XCTUnwrap(BoardModel(rawValue: row.model))
            let setup = Setup(model: model, parts: Parts(mm: row.mm, teeth: row.teeth))
            let rides = try history(row.rides, model: model, setup: setup)
            let found = try report(rides, model: model, setup: setup, mode: row.mode, pack: row.pack, now: row.now, kilograms: row.kg)
            XCTAssertEqual(found.kilograms, row.kg, row.name)
            XCTAssertEqual(found.health.value == nil, row.value == nil, row.name)
            if let value = found.health.value, let expected = row.value {
                XCTAssertEqual(value, expected, accuracy: v.rideTolerance, row.name)
                XCTAssertEqual(found.health.low, row.low, accuracy: v.rideTolerance, row.name)
                XCTAssertEqual(found.health.high, row.high, accuracy: v.rideTolerance, row.name)
            }
            XCTAssertEqual(found.health.needs, row.needs, row.name)
            XCTAssertEqual(found.rides, row.counted, row.name)
            XCTAssertEqual(found.steps.map(\.kind.rawValue), row.steps.map(\.kind), row.name)
            for (step, expected) in zip(found.steps, row.steps) {
                XCTAssertEqual(step.miles, expected.miles, accuracy: 0.02, row.name)
                XCTAssertEqual(step.change, expected.change, accuracy: v.rideTolerance, row.name)
            }
        }
    }

    /// Typical riding on a pack with 75% of its range left: 3 miles a ride, every third day.
    private func rows(_ count: Int, model: BoardModel = .stealth, mode: Int = 2, extra: Double = 1, start: Double = 0) -> [Vectors.RideRow] {
        let rate = RangeModel.ratedRate(mode: mode, ratio: 2, top: model.topMPH[mode], factor: 1)
        return (0..<count).map { index in
            Vectors.RideRow(day: start + Double(index) * 3, mode: mode, initial: 98,
                            spent: Int((3 * rate * exp(0.2) / 0.75 * extra).rounded()), miles: 3)
        }
    }

    func testAColdWinterIsNotChargedToTheBattery() throws {
        let setup = Setup(model: .stealth)
        let mild = try report(history(rows(8), model: .stealth, setup: setup, celsius: 20), model: .stealth, setup: setup, now: 30)
        // At 0 °C the model expects a charge to give 13% fewer miles. These rides lost exactly that.
        let lost = RangeModel.coldLoss(0)
        let cold = try report(history(rows(8, extra: 1 / (1 - lost)), model: .stealth, setup: setup, celsius: 0),
                              model: .stealth, setup: setup, now: 30)
        let warm = try XCTUnwrap(mild.health.value), winter = try XCTUnwrap(cold.health.value)
        XCTAssertEqual(warm, 0.75, accuracy: 0.02)
        XCTAssertEqual(winter, warm, accuracy: 0.015, "The same pack in the cold reads the same health")
        XCTAssertEqual(mild.steps.map(\.kind), [.new, .riding, .battery])
        XCTAssertEqual(cold.steps.map(\.kind), [.new, .riding, .battery, .cold], "The cold has its own step")
        XCTAssertEqual(try XCTUnwrap(cold.steps.last).change, -lost, accuracy: 0.01)
        // The same rides with no temperature can't be told from wear, so the band is wider.
        let blind = try report(history(rows(8), model: .stealth, setup: setup), model: .stealth, setup: setup, now: 30)
        XCTAssertEqual(try XCTUnwrap(blind.health.value), warm, accuracy: 1e-9)
        XCTAssertLessThan(blind.health.low, mild.health.low)
    }

    func testAnotherPacksRidesDontCount() throws {
        let setup = Setup(model: .stealth)
        let rides = try history(rows(8), model: .stealth, setup: setup, source: "deck/old-pack")
        let fresh = try report(rides, model: .stealth, setup: setup, now: 30, source: "deck/new-pack")
        XCTAssertNil(fresh.health.value)
        XCTAssertEqual(fresh.health.needs, 4)
        XCTAssertEqual(fresh.steps.map(\.kind), [.new], "With no rides only the new pack's figure shows")
        XCTAssertNotNil(try report(rides, model: .stealth, setup: setup, now: 30, source: "deck/old-pack").health.value)
    }

    func testHealthNeedsAModelAndAPack() throws {
        let setup = Setup(model: .dualPlus)
        let rides = try history(rows(8, model: .dualPlus), model: .dualPlus, setup: setup)
        // A second-generation board came with either pack, so without a report there is no new figure to compare with.
        XCTAssertNil(RangeModel(history: rides, source: "deck", setup: setup, modes: 4, model: .dualPlus, pack: nil).wear)
        XCTAssertNil(RangeModel(history: rides, source: "deck", setup: setup, modes: 4, model: nil, pack: 2).wear)
        XCTAssertNotNil(RangeModel(history: rides, source: "deck", setup: setup, modes: 4, model: .dualPlus, pack: 2).wear)
        // The capacity count can say which pack it is. It never says how worn: half a new count reads the same.
        let half = try XCTUnwrap(RangeModel(history: rides, source: "deck", setup: setup, modes: 4, capacity: 2_000_000,
                                            model: .dualPlus, pack: 2, now: date(30)).wear)
        let full = try XCTUnwrap(RangeModel(history: rides, source: "deck", setup: setup, modes: 4, capacity: 4_000_000,
                                            model: .dualPlus, pack: 2, now: date(30)).wear)
        XCTAssertEqual(half, full)
    }

    func testAHeavierRidersPackReadsHealthierOnceTheWeightIsKnown() throws {
        let setup = Setup(model: .stealth)
        let rides = try history(rows(8), model: .stealth, setup: setup, celsius: 20)
        let plain = try report(rides, model: .stealth, setup: setup, now: 30)
        let heavy = try report(rides, model: .stealth, setup: setup, now: 30, kilograms: 105)
        let before = try XCTUnwrap(plain.health.value), after = try XCTUnwrap(heavy.health.value)
        XCTAssertGreaterThan(after, before + 0.05)
        XCTAssertLessThan(heavy.health.high / heavy.health.low, plain.health.high / plain.health.low, "The band narrows")
        XCTAssertEqual(heavy.kilograms, 105)
        XCTAssertEqual(try XCTUnwrap(heavy.trend.last).value, after, accuracy: 1e-9, "The trend uses the weight too")
        // A weight nobody could have is ignored, here and when settings are read back.
        let absurd = try report(rides, model: .stealth, setup: setup, now: 30, kilograms: 500)
        XCTAssertNil(absurd.kilograms)
        XCTAssertEqual(absurd.health, plain.health)
        XCTAssertNil(BatteryHealth.weight(29.9))
        XCTAssertNil(BatteryHealth.weight(.nan))
        XCTAssertEqual(BatteryHealth.weight(30), 30)
        XCTAssertEqual(BatteryHealth.weight(180), 180)
    }

    func testTheWeightIsSavedOnlyWhenItIsOneARiderCouldHave() throws {
        var prefs = Preferences()
        XCTAssertNil(prefs.riderKilograms, "Not set until the rider gives it")
        prefs.riderKilograms = 91
        XCTAssertEqual(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs)).riderKilograms, 91)
        prefs.riderKilograms = 900
        XCTAssertNil(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs)).riderKilograms)
    }

    func testPlansHillsUseTheRidersWeightOnlyWhenItIsSet() throws {
        let setup = Setup(model: .stealth)
        func hill(_ kilograms: Double?) throws -> Double {
            let model = RangeModel(history: [], source: "deck", setup: setup, modes: 5, model: .stealth, pack: 2, kilograms: kilograms)
            let flat = try XCTUnwrap(model.usage(miles: 3, mode: 2, conditions: .init())).percent
            let steep = try XCTUnwrap(model.usage(miles: 3, mode: 2, conditions: .init(climb: 150, descent: 0))).percent
            return steep - flat
        }
        let unset = try hill(nil)
        XCTAssertGreaterThan(unset, 0)
        // 77 kg is the rider Boosted's figure is for, so giving it changes nothing.
        XCTAssertEqual(try hill(77), unset, accuracy: 1e-9)
        XCTAssertEqual(try hill(110) / unset, (110 + 11) / 88, accuracy: 1e-6)
        XCTAssertEqual(try hill(55) / unset, (55 + 11) / 88, accuracy: 1e-6)
        XCTAssertEqual(try hill(500), unset, accuracy: 1e-9, "A weight nobody could have is ignored")
    }

    /// The session ages the model by the hour. A ride that ended this hour still counts at once.
    @MainActor func testARideThatJustEndedCounts() throws {
        let suite = "battery-health-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let session = BoardSession(defaults: store)
        session.simulateConnection(board: .demo, id: UUID())
        let now = RangeInputs.hour(.now).addingTimeInterval(1500), day = now.timeIntervalSinceReferenceDate / 86400
        session.clock = { now }
        // Each lasts 20 minutes: the last one ended a minute ago.
        let rows = [21.0 / 1440, 3, 6].map { Vectors.RideRow(day: day - $0, mode: 2, initial: 90, spent: 35, miles: 3) }
        session.prefs.rides = try history(rows, model: .miniX, setup: session.prefs.setup, source: session.source)
        let report = try XCTUnwrap(session.rangeModel.wear)
        XCTAssertEqual(report.rides, 3)
        XCTAssertNotNil(report.health.value)
    }

    /// The page states a change only when the rides show one. Four scattered rides on the same pack don't.
    func testTheTrendIsOnlyStatedWhenItIsClear() throws {
        func movement(_ levels: [Double]) -> Double {
            BatteryHealth.movement(levels.enumerated().map { .init(level: $1, noise: 0.0144, day: Double($0) * 10, spent: 30) },
                                   now: Double(levels.count) * 10)
        }
        XCTAssertEqual(movement([0.30, 0.36, 0.42, 0.47]), 0, "Ordinary scatter")
        XCTAssertEqual(movement([0.3, 0.9, 0.9]), 0, "Too few")
        XCTAssertGreaterThan(movement((0..<40).map { 0.3 + 0.006 * Double($0) }), 0, "A pack wearing out")
        XCTAssertGreaterThan(movement([Double](repeating: 0.3, count: 5) + [Double](repeating: 0.75, count: 5)), 0, "A cell group failed")
        let trend = [0.8, 0.74].enumerated().map { BatteryHealthReport.Point(date: date(Double($0) * 30), value: $1) }
        XCTAssertNil(BatteryHealthReport.change(trend, movement: 0))
        XCTAssertNil(BatteryHealthReport.change(trend, movement: -0.01), "The rides say the other way")
        XCTAssertEqual(try XCTUnwrap(BatteryHealthReport.change(trend, movement: 0.01)), -0.075, accuracy: 1e-9)
        XCTAssertEqual(BatteryHealthView.moved(trend, movement: 0.01), "80% to 74%", "The figures the line shows")
        XCTAssertEqual(BatteryHealthView.moved(trend, movement: 0), "No clear change")
    }

    func testAKnownBoardIsNotAskedToConnect() {
        XCTAssertTrue(BatteryHealthView.unknown(model: nil).hasPrefix("Connect or choose a model"))
        XCTAssertFalse(BatteryHealthView.unknown(model: .dualPlus).contains("Connect"))
    }

    func testWeightWords() {
        XCTAssertEqual(BatteryHealthView.weight(nil, metric: true), "Not set")
        XCTAssertEqual(BatteryHealthView.weight(82, metric: true), "82 kg")
        XCTAssertEqual(BatteryHealthView.weight(82, metric: false), "181 lb")
        // Every pound the stepper offers is a weight the estimate accepts, and comes back as the same pound.
        let pounds = BatteryHealthView.weights(metric: false)
        for shown in [pounds.lowerBound, 170, pounds.upperBound] {
            let kilograms = BatteryHealthView.kilograms(shown, metric: false)
            XCTAssertNotNil(BatteryHealth.weight(kilograms))
            XCTAssertEqual(BatteryHealthView.shown(kilograms, metric: false), shown)
        }
        XCTAssertEqual(BatteryHealthView.weights(metric: true), 30...180)
        for sentence in [BatteryHealthView.wide, BatteryHealthView.wideWeighed,
                         BatteryHealthView.sentence(.riding, mode: "Expert", weighed: true)] {
            XCTAssertLessThanOrEqual(sentence.split(separator: " ").count, 12, sentence)
        }
    }

    func testWords() {
        let rows = (0..<6).map { BatteryHealth.Reading(level: 0.45, noise: 0.012, day: Double($0), spent: 30) }
        let health = BatteryHealth(rows, now: 6)
        XCTAssertEqual(BatteryHealthView.figure(health), "≈78%")
        XCTAssertEqual(BatteryHealthView.band(health), "Likely 55 to 100%")
        let none = BatteryHealth([], now: 6)
        XCTAssertEqual(BatteryHealthView.figure(none), "4 more rides")
        XCTAssertEqual(BatteryHealthView.figure(BatteryHealth(Array(rows.prefix(2)), now: 6)), "1 more ride")
        XCTAssertEqual(BatteryHealthView.figure(nil), "Not yet")
        XCTAssertNil(BatteryHealthView.band(none))
        XCTAssertEqual(BatteryHealthView.needs(none), "Needs 4 more rides that use 10% or more.")
        XCTAssertEqual(BatteryHealthView.needs(BatteryHealth(Array(rows.prefix(2)), now: 6)), "Needs 1 more ride that uses 10% or more.")
        let ahead = BatteryHealth(rows.map { BatteryHealth.Reading(level: -0.4, noise: $0.noise, day: $0.day, spent: 30) }, now: 6)
        XCTAssertEqual(BatteryHealthView.figure(ahead), "≈100%")
        XCTAssertNil(BatteryHealthView.band(ahead), "Both ends at 100% say nothing more")
        XCTAssertEqual(BatteryHealthView.percent(-0.184), "−18%")
        XCTAssertEqual(BatteryHealthView.percent(0.031), "+3%")
        XCTAssertEqual(BatteryHealthView.percent(0.004), "0%")
        var prefs = Preferences()
        prefs.metric = false
        XCTAssertEqual(BatteryHealthView.value(.init(kind: .new, miles: 14, change: 0), prefs: prefs), "14.0 mi")
        XCTAssertEqual(BatteryHealthView.value(.init(kind: .battery, miles: 8.62, change: -0.22), prefs: prefs), "−22% · 8.6 mi")
        for kind in [BatteryHealthReport.Step.Kind.new, .wheels, .riding, .battery, .cold] {
            let sentence = BatteryHealthView.sentence(kind, mode: "Expert")
            XCTAssertLessThanOrEqual(sentence.split(separator: " ").count, 12, sentence)
            XCTAssertFalse(sentence.contains("—") || sentence.contains("!"), sentence)
        }
    }

    /// A trend can start more than a year ago, when a day and month alone would name the wrong year.
    func testATrendFromAnotherYearNamesIt() throws {
        let calendar = Calendar.current
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 11, day: 19, hour: 12)))
        let same = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 12, day: 25, hour: 12)))
        let later = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12)))
        XCTAssertFalse(BatteryHealthView.day(start, now: same).contains("2025"))
        XCTAssertTrue(BatteryHealthView.day(start, now: later).contains("2025"))
    }
}
