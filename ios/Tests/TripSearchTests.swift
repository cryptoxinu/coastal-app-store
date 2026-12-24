import XCTest
@testable import Coastal

/// Which ways a rider is offered, on small timetables where the right answer is plain.
final class TripSearchTests: XCTestCase {
    typealias F = TransitFixtures
    typealias W = TimetableWriter
    private let friday: Int32 = 20261218

    /// One line east along a level street, stations 0.8 mi apart, every 10 minutes from 7.
    private func line() -> W {
        var w = W(part: .subway, firstDay: 20261217, dayCount: 10)
        for (index, id) in ["A", "B", "C", "D", "E"].enumerated() { w.stop(id, "\(id) St", 40.640, -73.990 + Double(index) * 0.015) }
        let route = w.route("Q"), days = w.service((17...26).map { 20261200 + $0 })
        w.patterns.append(W.Pattern(route: route, stops: [0, 1, 2, 3, 4], headsign: "E St", trips: stride(from: 7 * 3600, through: 10 * 3600, by: 600).map {
            W.trip($0, gaps: [120, 120, 120, 120], headsign: "E St", service: days)
        }))
        return w
    }

    // MARK: Where to get on and off

    func testBoardsAndLeavesTheSameTrainAtTheNearestStations() throws {
        let date = F.at(friday, "07:52"), map = try F.map([line()], at: date)
        // A tenth of a mile past B, with time to skate back to A for the same train. The door is just short of D.
        let options = TransitOptions.search(map, from: Spot(lat: 40.640, lon: -73.977), to: Spot(lat: 40.640, lon: -73.947), at: date, skateMPH: 12).options
        XCTAssertFalse(options.isEmpty)
        for option in options {
            XCTAssertEqual(option.draft.rides.first?.from.id, "B", "No skating back past B: \(option.id)")
            XCTAssertEqual(option.draft.rides.last?.to.id, "D", "No riding on past D: \(option.id)")
        }
    }

    func testSkatesOnToAStopWhereTheBusCanStillBeCaught() throws {
        var w = W(part: .bus, firstDay: 20261217, dayCount: 10)
        for (index, id) in ["S1", "S2", "S3"].enumerated() { w.stop(id, "\(id) AV", 40.640, -73.990 + Double(index) * 0.020, bus: true) }
        let route = w.route("B1", bus: true), days = w.service((17...26).map { 20261200 + $0 })
        w.patterns.append(W.Pattern(route: route, stops: [0, 1, 2], headsign: "S3", trips: ["08:00:45", "08:20"].map {
            W.trip(W.seconds($0), gaps: [300, 300], headsign: "S3", service: days)
        }))
        let date = F.at(friday, "08:00:30"), map = try F.map([w], at: date)
        // S1 is a little nearer, but its bus leaves in 15 seconds. S2 has the same bus five minutes on.
        let options = TransitOptions.search(map, from: Spot(lat: 40.640, lon: -73.9805), to: Spot(lat: 40.640, lon: -73.950), at: date, skateMPH: 12).options
        XCTAssertTrue(options.contains { $0.draft.rides.first?.from.id == "S2" && $0.draft.rides.first?.scheduledDeparts == F.at(friday, "08:05:45") },
                      "Not only the 08:20 from the nearest stop")
    }

    func testNoWaySkatesAcrossTheRiver() throws {
        var w = W(part: .subway, firstDay: 20261217, dayCount: 10)
        w.stop("W1", "Bedford Av", 40.7177, -73.9571)
        w.stop("W2", "1 Av", 40.7309, -73.9817)
        w.stop("W3", "Union Sq", 40.7348, -73.9907)
        let through = w.route("L"), short = w.route("M"), days = w.service((17...26).map { 20261200 + $0 })
        w.patterns.append(W.Pattern(route: through, stops: [0, 1, 2], headsign: "Union Sq", trips: stride(from: 28_800, through: 36_000, by: 600).map {
            W.trip($0, gaps: [240, 90], headsign: "Union Sq", service: days)
        }))
        w.patterns.append(W.Pattern(route: short, stops: [1, 2], headsign: "Union Sq", trips: stride(from: 28_800, through: 36_000, by: 60).map {
            W.trip($0, gaps: [90], headsign: "Union Sq", service: days)
        }))
        let greenpoint = Spot(lat: 40.7323, lon: -73.9580), date = F.at(friday, "08:00")
        XCTAssertLessThan(greenpoint.miles(to: Spot(lat: 40.7309, lon: -73.9817)) * 1.3, TransitOptions.skateReach, "Near enough, but for the water")
        let options = TransitOptions.search(try F.map([w], at: date), from: greenpoint, to: Spot(lat: 40.7359, lon: -73.9911), at: date, skateMPH: 12).options
        XCTAssertFalse(options.isEmpty)
        for option in options { XCTAssertEqual(option.draft.rides.first?.from.id, "W1", option.id) }
    }

    // MARK: Live trains

    /// The 3 that leaves Franklin Av eastbound at `time`, `late` seconds behind.
    private func train(_ time: String, late: Double) -> LiveTrain {
        let leaves = F.at(friday, time) + late
        return LiveTrain(route: "3", calls: zip(["239", "248", "250"], [0.0, 120, 270]).map { stop, after in
            .init(stop: stop, arrives: leaves + after, departs: leaves + after)
        }, trip: F.key(W.seconds(time), "S", route: "3"), start: String(friday))
    }

    func testTheSearchRidesTrainsWhereTheFeedsPutThem() throws {
        let date = F.at(friday, "07:55"), map = try F.map([F.three()], at: date)
        var query = TransitQuery(from: F.franklin, to: try F.spot(map, "250"), date: date, skating: false, hops: false, mph: 3, reach: 0.2)
        query.maxRides = 1
        func boards(_ trains: [LiveTrain], cancelled: [LiveTrain] = []) throws -> Date? {
            var live = LiveTransit(schedule: map)
            live.set(SubwayFeed(updated: date, trains: trains, cancelled: cancelled), for: try XCTUnwrap(LiveTransit.feed("3")))
            return map.itineraries(query, live: try XCTUnwrap(live.runs(at: date))).last?.rides.first?.scheduledDeparts
        }
        XCTAssertEqual(map.itineraries(query).last?.rides.first?.scheduledDeparts, F.at(friday, "08:00"))
        XCTAssertEqual(try boards([train("08:00", late: 0), train("08:10", late: 0)]), F.at(friday, "08:00"))
        XCTAssertEqual(try boards([train("08:00", late: 1500), train("08:10", late: 0)]), F.at(friday, "08:10"), "The 08:00 comes at 08:25")
        XCTAssertEqual(try boards([train("08:10", late: 0)], cancelled: [train("08:00", late: 0)]), F.at(friday, "08:10"), "The 08:00 isn't coming")
        var live = LiveTransit(schedule: map)
        live.set(SubwayFeed(updated: date, trains: [train("08:00", late: 1500)]), for: try XCTUnwrap(LiveTransit.feed("3")))
        XCTAssertNil(live.runs(at: date + 1800), "An old feed moves nothing")
    }

    // MARK: The ways worth a row

    private let here = Spot(lat: 40.640, lon: -73.990), there = Spot(lat: 40.640, lon: -73.940)
    /// `boards` names another station on the same train.
    private func ride(_ route: String, minutes: Double, boards: String? = nil) -> TransitStep {
        func stop(_ id: String, _ spot: Spot) -> TransitStop { TransitStop(index: 0, id: id, name: id, spot: spot, accessible: true, bus: false) }
        var ride = TransitRide(route: route, toward: "", from: stop(boards ?? route + "1", here), to: stop(route + "2", there), path: [here, there],
                               scheduledWait: 3, scheduled: minutes, wait: 3, minutes: minutes)
        ride.run = RunKey(part: .subway, generation: "test", day: ServiceDay(value: friday), trip: 1, match: Timetable.fnv1a(route))
        return .ride(ride)
    }
    private func street(_ miles: Double, walking: Bool = false) -> TransitStep {
        .move(TransitMove(from: here, to: there, toward: "", miles: miles, minutes: 0, walking: walking))
    }
    private func way(_ id: String, _ steps: [TransitStep], live: LiveTransit = LiveTransit()) -> TripOption {
        TripOption(id: id, kind: steps.contains { if case .ride = $0 { true } else { false } } ? .transit : .skate, draft: Itinerary(steps: steps, extraFares: 0))
            .timed(PlanRider(mode: 2), mode: nil, live: live, at: F.at(friday, "08:00"))
    }
    private func shown(_ ways: [TripOption]) -> Set<String> {
        Set(TripScore.distinct(TripScore.ranked(ways, TripContext()), keeping: []).map(\.id))
    }

    func testAWayAnotherBeatsOnEverythingIsHidden() {
        let direct = way("direct", [street(0.3), ride("L", minutes: 15)])
        XCTAssertEqual(shown([direct, way("detour", [street(0.3), ride("L", minutes: 9), ride("G", minutes: 12)])]), ["direct"])
        XCTAssertEqual(shown([direct, way("easier", [street(0.05), ride("J", minutes: 19)])]), ["direct", "easier"], "Slower, but less skating")
        XCTAssertEqual(shown([direct, way("slower", [street(0.3), ride("F", minutes: 22)])]), ["direct", "slower"], "Few ways, so another line shows")
    }

    func testTheSameTrainsAreShownOnce() {
        let near = way("near", [street(0.2), ride("L", minutes: 15)])
        XCTAssertEqual(shown([near, way("far", [street(0.4), ride("L", minutes: 14, boards: "L0")])]).count, 1)
        XCTAssertEqual(shown([near, way("quick", [street(1.2), ride("L", minutes: 6, boards: "L0")])]).count, 2, "A mile more skating is another choice")
    }

    func testATrainThatHardlySavesSkatingIsHidden() {
        let skate = way("skate", [street(2)]), good = way("good", [street(0.2), ride("L", minutes: 20)])
        let bad = way("bad", [street(1.4), ride("B", minutes: 4)])
        XCTAssertEqual(shown([skate, good, bad]), ["skate", "good"])
        XCTAssertEqual(shown([skate, bad]), ["skate", "bad"], "One train or bus always shows")
    }

    func testALongWalkCostsMoreThanItsMinutes() throws {
        let short = way("short", [street(0.3, walking: true), ride("L", minutes: 30)]), long = way("long", [street(1.5, walking: true), ride("L", minutes: 6)])
        XCTAssertEqual(short.minutes, long.minutes, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(TripScore.cost(long, TripContext())) - XCTUnwrap(TripScore.cost(short, TripContext())), 6, accuracy: 0.01,
                       "Twenty minutes past the easy ten")
    }

    func testATightChangeCountsTheTrainItMayMiss() {
        let eight = F.at(friday, "08:00")
        func run(_ route: String, _ departs: Double, _ arrives: Double) -> RideDeparture {
            RideDeparture(departs: eight + departs * 60, arrives: eight + arrives * 60, source: .scheduled, route: route, toward: "", run: nil, calls: [], fetched: nil)
        }
        func risk(_ change: Double) -> Double {
            let live = LiveTransit(schedule: FixedSchedule([run("L", 3, 10), run("G", 10 + change, 25), run("G", 40 + change, 55)]))
            return way("change", [ride("L", minutes: 7), ride("G", minutes: 10)], live: live).risk
        }
        XCTAssertEqual(risk(1), 6, accuracy: 0.01, "One time in five it costs the half hour to the next")
        XCTAssertEqual(risk(5), 0)
    }
}

/// Plans for later: leaving at a time, or being there by one.
final class TripWhenTests: XCTestCase {
    typealias F = TransitFixtures
    private let friday: Int32 = 20261218

    private struct Streets: RouteSource {
        func routes(from: Spot, to: Spot, walking: Bool) async throws -> [PlannedRoute] {
            [PlannedRoute(path: [from, to], miles: from.miles(to: to) * 1.3, notices: [])]
        }
        func transitArrival(from: Spot, to: Spot, leaving: Date) async throws -> Date { throw URLError(.notConnectedToInternet) }
    }
    private struct NoForecast: ForecastSource {
        func hours(at spot: Spot, around date: Date) async throws -> ([WeatherHour], WeatherCredit) { throw URLError(.notConnectedToInternet) }
    }
    private actor Feeds: LiveSource {
        private(set) var asked = 0
        func update(_ live: LiveTransit, for rides: [TransitRide], at now: Date) async -> LiveTransit {
            asked += 1
            return live.scheduledOnly(at: now)
        }
    }

    private func data(at date: Date) throws -> PlanData {
        PlanData(streets: nil, terrain: nil, transit: try F.map([F.three(), F.b46(validThrough: 20270102)], at: date), subwayExpired: false, busExpired: false)
    }
    private func plan(_ when: TripWhen, now: Date, feeds: Feeds = Feeds()) async throws -> TripPlan {
        var planner = TripPlanner(routes: Streets(), forecast: NoForecast(), live: feeds)
        planner.maps = MapsPause()
        return try await planner.plan(from: F.franklin, to: F.kingsPlaza, rider: PlanRider(mode: 2), data: try data(at: now), at: now, when: when)
    }
    private func ways(_ plan: TripPlan) -> [TripOption] { plan.options.filter { $0.kind != .apple } }

    func testLeavingLaterIsTimedFromThenByTheTimetable() async throws {
        let now = F.at(friday, "06:00"), leave = F.at(friday, "07:55"), feeds = Feeds()
        let plan = try await plan(.leave(leave), now: now, feeds: feeds)
        XCTAssertEqual(plan.updated, leave)
        XCTAssertEqual(plan.created, now)
        XCTAssertTrue(plan.isLater(at: now))
        XCTAssertFalse(plan.isNear(at: now))
        XCTAssertTrue(ways(plan).contains { $0.kind == .transit })
        for option in ways(plan) {
            XCTAssertEqual(option.start, leave)
            for ride in option.rides {
                XCTAssertNil(ride.departs, "Nothing two hours off is live")
                XCTAssertGreaterThan(try XCTUnwrap(ride.scheduledDeparts), leave)
            }
        }
        let asked = await feeds.asked
        XCTAssertEqual(asked, 0, "Feeds and alerts say nothing about a trip two hours off")
    }

    func testFeedsAreAskedWhenTheStartIsNear() async throws {
        let feeds = Feeds()
        _ = try await plan(.leave(F.at(friday, "08:00")), now: F.at(friday, "07:40"), feeds: feeds)
        let asked = await feeds.asked
        XCTAssertEqual(asked, 1)
    }

    func testALeaveTimeGoneByMeansNow() async throws {
        let now = F.at(friday, "07:55"), plan = try await plan(.leave(now - 600), now: now)
        XCTAssertEqual(plan.updated, now)
        XCTAssertFalse(plan.isLater(at: now))
    }

    func testArrivingByATimeGetsThereAndLeavesAsLateAsItCan() async throws {
        let now = F.at(friday, "07:00"), deadline = F.at(friday, "08:45")
        let plan = try await plan(.arrive(deadline), now: now)
        XCTAssertFalse(plan.tooLate)
        XCTAssertFalse(ways(plan).isEmpty)
        for option in ways(plan) {
            XCTAssertTrue(option.inTime, option.id)
            XCTAssertLessThanOrEqual(try XCTUnwrap(option.arrives), deadline, option.id)
            XCTAssertGreaterThan(try XCTUnwrap(option.start), now, option.id)
        }
        let skate = try XCTUnwrap(ways(plan).first { $0.kind == .skate })
        XCTAssertEqual(try XCTUnwrap(skate.arrives).timeIntervalSince(deadline), 0, accuracy: 1.5, "Skating is timed to the minute")
        // The last bus that makes it leaves Utica Av at 08:06, and the next one is too late.
        let bus = try XCTUnwrap(ways(plan).first { $0.kind == .transit }), last = try XCTUnwrap(bus.rides.last)
        XCTAssertEqual(last.line, "B46")
        XCTAssertLessThan(try XCTUnwrap(last.scheduledDeparts), F.at(friday, "08:26"))
        XCTAssertGreaterThan(try XCTUnwrap(bus.start), F.at(friday, "07:35"), "Not an hour early for the 08:06")
        XCTAssertEqual(plan.updated, plan.recommended?.start)
    }

    /// To be there by a time, the list runs from the way that lets the rider leave last.
    func testTheListForAnArrivalTimeRunsByWhenToLeave() throws {
        let now = F.at(friday, "07:00")
        func skating(_ id: String, _ miles: Double) -> TripOption {
            let street = TransitMove(from: F.franklin, to: F.kingsPlaza, toward: "", miles: miles, minutes: 0)
            return TripOption(id: id, kind: .skate, draft: Itinerary(steps: [.move(street)], extraFares: 0))
        }
        var plan = TripPlan(detailed: [skating("skate", 2), skating("long", 6), skating("longer", 9), skating("middle", 4)], compared: [],
                            window: TripWindow(hours: [], start: F.franklin, end: F.kingsPlaza, estimate: 600), credit: nil, created: now,
                            subwayExpired: false, busExpired: false, when: .arrive(F.at(friday, "08:45")))
        plan.update(PlanRider(mode: 2), mode: nil, live: LiveTransit(), at: now)
        let rest = PlanView.listed(plan).filter { $0.id != plan.best }
        XCTAssertEqual(rest.count, 3)
        let starts = try rest.map { (try XCTUnwrap($0.start).timeIntervalSinceReferenceDate / 60).rounded() }
        XCTAssertEqual(starts, starts.sorted(by: >))
    }

    func testTheTimeButtonSaysWhatWasChosen() {
        let now = F.at(friday, "07:02"), zone = newYorkZone
        func title(_ when: TripWhen) -> String { when.title(at: now, in: zone).replacingOccurrences(of: "\u{202F}", with: " ") }
        XCTAssertEqual(title(.now), "Leave now")
        XCTAssertEqual(title(.leave(now - 60)), "Leave now", "A time gone by means now")
        XCTAssertEqual(title(.leave(F.at(friday, "08:30"))), "Leave 8:30 AM")
        XCTAssertEqual(title(.arrive(F.at(friday, "17:00"))), "Arrive by 5:00 PM")
        XCTAssertEqual(TripWhen.suggested(arriving: false, at: now), F.at(friday, "07:05"))
        XCTAssertEqual(TripWhen.suggested(arriving: true, at: now), F.at(friday, "08:05"))
    }

    func testWhenNothingMakesItTheSoonestWaysLeaveNow() async throws {
        let now = F.at(friday, "07:55"), plan = try await plan(.arrive(now + 300), now: now)
        XCTAssertTrue(plan.tooLate)
        XCTAssertTrue(ways(plan).contains { $0.kind == .transit })
        for option in ways(plan) {
            XCTAssertFalse(option.inTime, option.id)
            XCTAssertEqual(option.start, now, option.id)
        }
    }

    func testATripPastTheTimetablesEndDoesntUseIt() async throws {
        let now = F.at(friday, "08:00"), today = try data(at: now)
        XCTAssertFalse(today.serving(now).busExpired)
        let then = today.serving(F.at(20270104, "08:00"))
        XCTAssertTrue(then.busExpired)
        XCTAssertFalse(then.subwayExpired)
        XCTAssertEqual(then.transit?.infos.map(\.part), [.subway])
        let plan = try await plan(.leave(F.at(20270104, "08:00")), now: now)
        XCTAssertTrue(plan.busExpired)
        XCTAssertFalse(ways(plan).contains { $0.rides.contains(where: \.bus) })
    }
}
