import CoreLocation
import XCTest
@testable import Coastal

/// What the replay found, each as the smallest case that shows it, through the follower, the trip and location.
@MainActor
final class NavigationEngineTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private let clock = TestClock()
    private var rides: FollowRides!
    private var location: FakeLocation!
    private var speech: FakeSpeech!
    private var watch: FakeWatch!
    private var host: FakeTripHost!
    private var reroutes: FakeReroutes!
    private var trips: TripSession!

    override func setUp() async throws {
        suite = "navigation-engine-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        clock.now = Grid.start
        rides = FollowRides()
        location = FakeLocation()
        speech = FakeSpeech()
        watch = FakeWatch()
        host = FakeTripHost()
        reroutes = FakeReroutes()
        let clock = clock
        trips = TripSession(location: location, voice: TurnVoice(output: speech, defaults: defaults),
                            activity: TripActivity(host: host, ride: nil), watch: watch, store: TripStore(url: nil), routes: reroutes,
                            defaults: defaults, alerts: FakeAlerts(), clock: { clock.now })
        trips.maps = MapsPause()
    }

    override func tearDown() async throws {
        trips.close()
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Trips and rides

    private func route(_ points: [(Double, Double)], walking: Bool = false) -> FrozenRoute {
        ReplayRide(name: "", route: points, parts: [], speed: 1, walking: walking).frozen
    }

    private func start(_ route: FrozenRoute) {
        let from = route.path[0], to = route.path[route.path.count - 1]
        let move = TransitMove(from: from, to: to, toward: "", miles: route.miles, minutes: 20, walking: route.walking)
        let option = TripOption(id: "one", kind: route.walking ? .walk : .skate, draft: Itinerary(steps: [.move(move)], extraFares: 0))
        trips.start(guide(option), routes: [0: route], navigator: .coast)
    }

    private func guide(_ option: TripOption) -> TripGuide {
        let clock = clock
        return TripGuide(option: option, alternatives: [], destination: "Kent Ave", live: LiveTransit(), control: rides,
                         source: NoLiveTimes(), clock: { clock.now })
    }

    /// A walk or a skate to a station, a train or bus, and a skate from it.
    private func stationTrip(bus: Bool, skating: Bool = false) -> (option: TripOption, walk: FrozenRoute) {
        let from = TransitStop(index: 0, id: "A", name: "First Av", spot: Grid.spot(200, 0), accessible: true, bus: bus)
        let to = TransitStop(index: 1, id: "B", name: "Last Av", spot: Grid.spot(3000, 0), accessible: true, bus: bus)
        let ride = TransitRide(route: bus ? "B62" : "L", toward: "Last Av", from: from, to: to, path: [from.spot, to.spot],
                               scheduledWait: 3, scheduled: 6, wait: 3, minutes: 6)
        let walk = TransitMove(from: Grid.spot(0, 0), to: from.spot, toward: "First Av", miles: 200 / 1609.344, minutes: 3, walking: !skating)
        let skate = TransitMove(from: to.spot, to: Grid.spot(3500, 0), toward: "", miles: 500 / 1609.344, minutes: 2)
        return (TripOption(id: "mixed", kind: .transit, draft: Itinerary(steps: [.move(walk), .ride(ride), .move(skate)], extraFares: 0)),
                route([(0, 0), (200, 0)], walking: !skating))
    }

    /// The prompts these fixes bring, as "1 approach".
    private func prompts(_ follower: inout RouteFollower, _ fixes: [TripFix]) -> [String] {
        var said: [String] = []
        for fix in fixes {
            for event in follower.ingest(fix, now: fix.time) {
                if case .cue(let cue, let stage) = event { said.append("\(cue.ordinal) \(stage.rawValue)") }
            }
        }
        return said
    }

    private func at(_ x: Double, _ y: Double, _ t: Double, speed: Double = -1, course: Double = -1) -> TripFix {
        TripFix(spot: Grid.spot(x, y), accuracy: 5, time: Grid.start + t, speed: speed, course: course)
    }

    /// One fix a second from `a` for `seconds`, at `speed` toward `course`.
    private func ride(from a: (Double, Double), course: Double, speed: Double, t: Double, seconds: Int) -> [TripFix] {
        (0...seconds).map { i in
            let gone = speed * Double(i), way = course * .pi / 180
            return at(a.0 + sin(way) * gone, a.1 + cos(way) * gone, t + Double(i), speed: speed, course: course)
        }
    }

    private func feed(_ fixes: [TripFix]) {
        for fix in fixes {
            clock.now = fix.time
            location.onFixes?([fix])
        }
    }

    private func settle() async {
        for _ in 0..<200 where trips.recovery.state == .loading { try? await Task.sleep(for: .milliseconds(5)) }
    }

    // MARK: Prompts

    /// Early by voice alone, then in time to get ready, then at the turn. The wrist taps for the last two.
    func testATurnIsSaidEarlyThenReadyThenNow() {
        start(route([(0, 0), (600, 0), (600, 400)]))
        feed(ride(from: (0, 0), course: 90, speed: 6, t: 0, seconds: 99))
        let turns = speech.said.filter { $0.lowercased().contains("street 1") }
        XCTAssertEqual(turns.count, 3, "\(turns)")
        XCTAssertEqual(turns.last, "Turn onto Street 1")
        XCTAssertEqual(watch.taps.map(\.id).filter { $0.contains(".1.") }.count, 2, "The early one doesn't tap")
    }

    func testTwoCloseTurnsAreSaidTogether() {
        start(route([(0, 0), (300, 0), (300, 25), (700, 25)]))
        feed(ride(from: (0, 0), course: 90, speed: 6, t: 0, seconds: 45))
        XCTAssertTrue(speech.said.contains { $0.hasPrefix("In ") && $0.hasSuffix("turn onto Street 1, then turn onto Street 2") }, "\(speech.said)")
        feed([at(300, 5, 51, speed: 5, course: 0), at(300, 10, 52, speed: 5, course: 0), at(300, 15, 53, speed: 5, course: 0)])
        XCTAssertEqual(speech.said.last, "Turn onto Street 2", "Then the second at its own corner")
        XCTAssertEqual(speech.said.filter { $0.contains("turn onto Street 2") }.count, 1, "Not announced again on its own")
    }

    /// A left, then a right 40 m on, at 24 mph. The right was said 4 m before the left's corner. It waits until the rider
    /// is around that corner.
    func testTheSecondOfTwoTurnsWaitsForTheFirst() {
        var follower = RouteFollower(route: route([(0, 0), (400, 0), (400, 40), (900, 40)]))
        XCTAssertEqual(prompts(&follower, ride(from: (0, 0), course: 90, speed: 10.7, t: 0, seconds: 37)), ["1 early", "1 approach", "1 now"])
        XCTAssertEqual(follower.next?.ordinal, 1, "4 m short of the corner, the left is still next")
        XCTAssertEqual(prompts(&follower, ride(from: (400, 6), course: 0, speed: 10.7, t: 38, seconds: 1)), ["2 now"])
    }

    /// Straight on where the route turns: the turn after it is never said as if the first was made, not at a corner nor
    /// at a fork.
    func testMissingATurnNeverSaysTheNextOne() {
        let corner: [(Double, Double)] = [(0, 0), (400, 0), (400, 40), (900, 40)]
        let fork: [(Double, Double)] = [(0, 0), (400, 0), (470, 35), (470, 400)]
        for points in [corner, fork] {
            var follower = RouteFollower(route: route(points))
            let given = prompts(&follower, ride(from: (0, 0), course: 90, speed: 10.7, t: 0, seconds: 50))
            XCTAssertEqual(given, ["1 early", "1 approach", "1 now"])
            XCTAssertEqual(follower.phase, .offRoute)
        }
    }

    /// Route points for a fork: 400 m east, then off by `bend` degrees for 110 m, then north.
    private func forked(_ bend: Double) -> [(Double, Double)] {
        let turn = bend * .pi / 180, end = (400 + 110 * cos(turn), 110 * sin(turn))
        return [(0, 0), (400, 0), end, (end.0, end.1 + 400)]
    }

    /// A fix a second along `points` as a phone gives them: positions that wander, a course that wavers by 5 degrees.
    private func wander(_ points: [(Double, Double)], speed: Double, seed: Int) -> [TripFix] {
        var noise = ReplayNoise(seed), east = 0.0, north = 0.0, fixes: [TripFix] = [], start = 0.0
        for (a, b) in zip(points, points.dropFirst()) {
            let length = hypot(b.0 - a.0, b.1 - a.1), way = atan2(b.0 - a.0, b.1 - a.1)
            var gone = start
            while gone < length {
                east = 0.9 * east + 0.436 * noise.normal()
                north = 0.9 * north + 0.436 * noise.normal()
                let x = a.0 + sin(way) * gone + east * 5 / 1.5, y = a.1 + cos(way) * gone + north * 5 / 1.5
                let course = (way * 180 / .pi + 5 * noise.normal() + 360).truncatingRemainder(dividingBy: 360)
                fixes.append(at(x, y, Double(fixes.count), speed: max(0, speed + 0.3 * noise.normal()), course: course))
                gone += speed
            }
            start = gone - length
        }
        return fixes
    }

    /// At a slight fork one fix can agree with the other way by chance. Riders who go straight on never hear the turn
    /// after it, and those who take it always do.
    func testASlightForkIsNotTakenOnOneFix() {
        for bend in [20.0, 25, 30] {
            for speed in [5.4, 10.7] {
                for seed in 0..<30 {
                    let line = route(forked(bend)), name = "\(bend) degrees, \(speed) m/s, seed \(seed)"
                    var missed = RouteFollower(route: line), taken = RouteFollower(route: line)
                    let wrong = prompts(&missed, wander([(0, 0), (1000, 0)], speed: speed, seed: seed))
                    XCTAssertFalse(wrong.contains { $0.hasPrefix("2 ") }, name)
                    let right = prompts(&taken, wander(forked(bend), speed: speed, seed: seed))
                    XCTAssertTrue(right.contains("2 now"), name)
                }
            }
        }
    }

    /// Without a course only the position can tell, and on a step that runs straight on it always does.
    func testAStepStraightOnDoesntSilenceTheNextTurn() {
        var follower = RouteFollower(route: route([(0, 0), (150, 0), (400, 0), (400, 300)]))
        let given = prompts(&follower, (0..<78).map { at(Double($0) * 5, 0, Double($0)) })
        XCTAssertEqual(given.filter { $0.hasPrefix("2 ") }, ["2 early", "2 approach", "2 now"])
    }

    /// Joining 25 m short of a left with a right 40 m after it, at 8 m/s: "then turn right" would be cut off at the corner.
    /// The left is said alone, and the right is still told on its own.
    func testTheSecondTurnIsNamedOnlyWithTimeToSayBoth() {
        var follower = RouteFollower(route: route([(0, 0), (100, 0), (100, 40), (500, 40)]))
        XCTAssertEqual(prompts(&follower, ride(from: (67, 0), course: 90, speed: 8, t: 0, seconds: 1)), ["1 now"])
        XCTAssertNil(follower.also)
        XCTAssertEqual(prompts(&follower, ride(from: (100, 3), course: 0, speed: 8, t: 5, seconds: 1)), ["2 approach", "2 now"])
    }

    /// The phone hands over a good fix at the turn and a rough one after it together. The turn is still said.
    func testATurnThenARoughFixInOneDeliveryIsStillSaid() {
        start(route([(0, 0), (600, 0), (600, 400)]))
        feed(ride(from: (0, 0), course: 90, speed: 6, t: 0, seconds: 95))
        XCTAssertNotEqual(speech.said.last, "Turn onto Street 1")
        clock.now = Grid.start + 97
        location.onFixes?([at(576, 0, 96, speed: 6, course: 90),
                           TripFix(spot: Grid.spot(582, 10), accuracy: 60, time: Grid.start + 97, speed: 6, course: 90)])
        XCTAssertFalse(trips.follower?.guiding ?? true)
        XCTAssertEqual(speech.said.last, "Turn onto Street 1")
    }

    /// Joining 8 m before a corner at 8 m/s: words would end after it. The arrow shows, and nothing is said or tapped.
    func testNothingIsSaidTooLateToTurn() {
        start(route([(0, 0), (100, 0), (100, 300), (400, 300)]))
        let spoken = speech.said.count
        feed([at(84, 0, 0, speed: 8, course: 90), at(92, 0, 1, speed: 8, course: 90)])
        XCTAssertEqual(trips.state.phase, .turn)
        XCTAssertEqual(trips.state.symbol, "arrow.turn.up.left")
        XCTAssertEqual(speech.said.count, spoken)
        XCTAssertEqual(watch.taps.count, 0)
    }

    /// With the voice off, the wrist and the Lock Screen tell of the second of two close turns too.
    func testTheWatchAndLockScreenShowTheSecondOfTwoCloseTurns() {
        start(route([(0, 0), (300, 0), (300, 25), (700, 25)]))
        trips.voice.set(on: false)
        feed(ride(from: (0, 0), course: 90, speed: 6, t: 0, seconds: 45))
        XCTAssertEqual(watch.sent.last?.symbol, "arrow.turn.up.left")
        XCTAssertEqual(watch.sent.last?.thenSymbol, "arrow.turn.up.right")
        XCTAssertEqual(host.alertBodies.last, "Turn onto Street 1, then turn onto Street 2")
        // Waiting at a light doesn't take it away again.
        feed((46...52).map { at(270, 0, Double($0), speed: 0) })
        XCTAssertEqual(watch.sent.last?.thenSymbol, "arrow.turn.up.right")
        feed([at(300, 5, 58, speed: 5, course: 0), at(300, 10, 59, speed: 5, course: 0)])
        XCTAssertEqual(watch.sent.last?.symbol, "arrow.turn.up.right")
        XCTAssertNil(watch.sent.last?.thenSymbol, "The end is far")
    }

    /// One rough fix while the turn is being said doesn't cut it off. Going by the corner does.
    func testARoughFixDoesntCutOffATurnBeingSaid() {
        start(route([(0, 0), (600, 0), (600, 400)]))
        feed(ride(from: (0, 0), course: 90, speed: 6, t: 0, seconds: 96))
        XCTAssertEqual(speech.said.last, "Turn onto Street 1")
        let stops = speech.stops
        feed([TripFix(spot: Grid.spot(582, 10), accuracy: 60, time: Grid.start + 97, speed: 6, course: 90)])
        XCTAssertFalse(trips.follower?.guiding ?? true)
        XCTAssertEqual(speech.stops, stops)
        feed([at(588, 0, 98, speed: 6, course: 90), at(594, 0, 99, speed: 6, course: 90), at(600, 5, 100, speed: 6, course: 0)])
        XCTAssertGreaterThan(speech.stops, stops)
    }

    /// Stopped at a light just inside the distance of a prompt: it waits until the rider moves off.
    func testNoPromptWhileStanding() {
        var follower = RouteFollower(route: route([(0, 0), (600, 0), (600, 400)]))
        for fix in ride(from: (470, 0), course: 90, speed: 6, t: 0, seconds: 6) { _ = follower.ingest(fix, now: fix.time) }
        var events: [FollowEvent] = []
        for i in 7...40 {
            let fix = at(506 + (i.isMultiple(of: 2) ? 14 : 24), 3, Double(i), speed: 0.1)
            events += follower.ingest(fix, now: fix.time)
        }
        XCTAssertEqual(events, [])
        for fix in ride(from: (530, 0), course: 90, speed: 4, t: 41, seconds: 10) { events += follower.ingest(fix, now: fix.time) }
        XCTAssertFalse(events.isEmpty, "Said on moving off")
    }

    /// The signal drops for 5 s right before a corner. The prompt comes on time from the last speed.
    func testAPromptDueInAShortGapIsStillGiven() throws {
        start(route([(0, 0), (600, 0), (600, 400)]))
        feed(ride(from: (400, 0), course: 90, speed: 6, t: 0, seconds: 27))
        XCTAssertFalse(speech.said.contains("Turn onto Street 1"))
        let due = try XCTUnwrap(trips.wakeAt)
        XCTAssertLessThan(due.timeIntervalSince(Grid.start), 31)
        clock.now = due
        trips.wakeUp()
        XCTAssertEqual(speech.said.last, "Turn onto Street 1")
        XCTAssertGreaterThan(Grid.start + 200.0 / 6, clock.now, "Before the corner")
        let expiry = try XCTUnwrap(trips.follower?.cueExpiry)
        clock.now = expiry
        trips.wakeUp()
        XCTAssertEqual(trips.state.phase, .paused, "And it still expires when the rider passes the corner unseen")
    }

    // MARK: Matching

    /// Positions pushed 45 m sideways while the rider's speed and course say straight on: tall buildings, not a turn.
    func testAJumpTheRiderDidntMakeIsNotOffRoute() {
        var follower = RouteFollower(route: route([(0, 0), (1000, 0)]))
        var events: [FollowEvent] = []
        for i in 0...60 {
            let pushed = (20...38).contains(i) ? min(45, Double(min(i - 19, 39 - i)) * 15) : 0
            let fix = at(Double(i) * 6, pushed, Double(i), speed: 6, course: 90)
            events += follower.ingest(fix, now: fix.time)
        }
        XCTAssertFalse(events.contains(.offRoute))
        XCTAssertEqual(follower.along, 360, accuracy: 10)
    }

    /// With no fix that fits for long, speed and course alone stop being enough: turns pause rather than claim a place.
    func testReckoningAloneLapses() {
        var follower = RouteFollower(route: route([(0, 0), (1000, 0)]))
        for i in 0...10 { let fix = at(Double(i) * 6, 0, Double(i), speed: 6, course: 90); _ = follower.ingest(fix, now: fix.time) }
        for i in 11...16 { let fix = at(Double(i) * 6, 60, Double(i), speed: 6, course: 90); _ = follower.ingest(fix, now: fix.time) }
        XCTAssertTrue(follower.guiding)
        XCTAssertTrue(follower.reckoned)
        XCTAssertFalse(follower.onFinalStretch(at: at(96, 60, 16)), "Never enough for arriving")
        for i in 17...26 { let fix = at(Double(i) * 6, 60, Double(i), speed: 6, course: 90); _ = follower.ingest(fix, now: fix.time) }
        XCTAssertFalse(follower.guiding)
    }

    /// A street 28 m over, reached by turning off early: inside the old 35 m, so it was never noticed.
    func testAParallelStreetIsNoticed() {
        var follower = RouteFollower(route: route([(0, 0), (1000, 0)]))
        var events: [FollowEvent] = []
        for fix in ride(from: (0, 0), course: 90, speed: 5, t: 0, seconds: 20) + ride(from: (100, 5), course: 0, speed: 5, t: 21, seconds: 4)
            + ride(from: (105, 28), course: 90, speed: 5, t: 26, seconds: 20) { events += follower.ingest(fix, now: fix.time) }
        XCTAssertEqual(events.filter { $0 == .offRoute }.count, 1)
    }

    /// A phone at rest often knows no speed. Staying in place says the same.
    func testWaitingByTheStopNeedsNoSpeed() {
        let (option, walk) = stationTrip(bus: true)
        trips.start(guide(option), routes: [0: walk], navigator: .coast)
        feed(ride(from: (0, 0), course: 90, speed: 1.4, t: 0, seconds: 121))
        feed((122...175).map { at(170, 3, Double($0)) })
        XCTAssertEqual(trips.guide?.index, 1)
    }

    /// One fix far back along the line, with no course, is a jump. Two seconds of them are the rider going back.
    func testOneFixFarBackIsNotOffRoute() {
        var follower = RouteFollower(route: route([(0, 0), (1000, 0)]))
        for i in 0...20 { let fix = at(Double(i) * 6, 0, Double(i)); _ = follower.ingest(fix, now: fix.time) }
        var events: [FollowEvent] = []
        for fix in [at(75, 0, 21), at(132, 0, 22), at(138, 0, 23)] { events += follower.ingest(fix, now: fix.time) }
        XCTAssertFalse(events.contains(.offRoute))
        XCTAssertEqual(follower.along, 138, accuracy: 10)
        // Two jumps some seconds apart, with only rough fixes between them, are still two jumps.
        for fix in [at(90, 0, 24), TripFix(spot: Grid.spot(150, 0), accuracy: 60, time: Grid.start + 26), at(95, 0, 28)] {
            events += follower.ingest(fix, now: fix.time)
        }
        XCTAssertFalse(events.contains(.offRoute))
        for i in 29...32 { let fix = at(90, 0, Double(i)); events += follower.ingest(fix, now: fix.time) }
        XCTAssertTrue(events.contains(.offRoute))
    }

    /// Riding across the route at a crossing isn't back on it.
    func testCrossingTheRouteIsNotBackOnIt() {
        var follower = RouteFollower(route: Grid.routeA)
        for fix in ride(from: (0, 0), course: 90, speed: 5, t: 0, seconds: 32) { _ = follower.ingest(fix, now: fix.time) }
        XCTAssertEqual(follower.phase, .offRoute)
        var events: [FollowEvent] = []
        for fix in ride(from: (150, 60), course: 0, speed: 5, t: 40, seconds: 16) { events += follower.ingest(fix, now: fix.time) }
        XCTAssertFalse(events.contains(.backOnRoute))
    }

    // MARK: Reroutes

    /// The new route starts by turning around and the rider rides on. They were told to head to the route for good; now
    /// Coastal asks again from where they are.
    func testRidingAwayFromANewRouteAsksAgain() async {
        reroutes.answers = { here, end in [[here, Grid.spot(200, 0), Grid.spot(200, 1500), end]] }
        start(route([(0, 0), (300, 0), (300, 1500)]))
        feed(ride(from: (0, 0), course: 90, speed: 8, t: 0, seconds: 48))
        await settle()
        XCTAssertEqual(reroutes.requests.count, 1)
        feed(ride(from: (392, 0), course: 90, speed: 8, t: 49, seconds: 30))
        await settle()
        XCTAssertEqual(reroutes.requests.count, 2)
    }

    /// Two ways about as quick: the one that carries on is taken, not the one back past what was just ridden.
    func testAWayForwardBeatsTurningBack() async {
        reroutes.answers = { here, end in
            let east = (here.lon - Grid.origin.lon) * 111_320 * cos(Grid.origin.lat * .pi / 180)
            return [[here, Grid.spot(300, 0), end], [here, Grid.spot(east + 20, 0), Grid.spot(east + 20, 1500), end]]
        }
        start(route([(0, 0), (300, 0), (300, 1500)]))
        feed(ride(from: (0, 0), course: 90, speed: 8, t: 0, seconds: 48))
        await settle()
        XCTAssertEqual(reroutes.requests.count, 1)
        XCTAssertGreaterThan(trips.routes[0]?.path[1].lon ?? 0, reroutes.requests[0].lon, "Straight on")
        XCTAssertEqual(trips.routes[0]?.path.last, Grid.spot(300, 1500), "To the same end")
    }

    func testTurningBackIsTakenWhenClearlyQuicker() {
        let back = route([(400, 0), (300, 0), (300, 500)]), on = route([(400, 0), (3000, 0), (3000, 500), (300, 500)])
        XCTAssertEqual(RerouteRanking().best([on, back], start: Grid.start, course: 90), back)
        XCTAssertEqual(RerouteRanking().best([on, back], start: Grid.start, course: nil), back)
    }

    /// A rider who keeps their own way gets new routes less and less often, until they take one up.
    func testNewRoutesNobodyTakesComeLessOften() throws {
        var gate = RerouteGate()
        for i in 0..<4 {
            gate.request(at: Grid.start + Double(i) * 500)
            gate.landed()
        }
        let last = Grid.start + 1500
        XCTAssertEqual(gate.decide(now: last + 79), .pointer)
        XCTAssertEqual(gate.decide(now: last + 80), .reroute)
        gate.takenUp()
        XCTAssertEqual(gate.decide(now: last + 20), .reroute)
        let old = try JSONDecoder().decode(RerouteGate.self, from: Data(#"{"asked":3,"failures":0}"#.utf8))
        XCTAssertEqual(old.asked, 3, "A trip saved before this still resumes")
    }

    /// Every new route shares the rider's street for a block or two, so each is joined and left again. That doesn't count
    /// as taking it up: at one request every 20 s, the trip's twelve would be gone in four minutes.
    func testSharingABlockWithNewRoutesDoesntUseUpTheRequests() async {
        reroutes.answers = { here, end in
            let east = (here.lon - Grid.origin.lon) * 111_320 * cos(Grid.origin.lat * .pi / 180)
            return [[here, Grid.spot(east + 20, 0), Grid.spot(east + 120, 0), Grid.spot(east + 120, 1500), end]]
        }
        start(route([(0, 0), (300, 0), (300, 1500)]))
        for fix in ride(from: (0, 0), course: 90, speed: 8, t: 0, seconds: 200) {
            feed([fix])
            await settle()
        }
        XCTAssertGreaterThanOrEqual(reroutes.requests.count, 3)
        XCTAssertLessThanOrEqual(reroutes.requests.count, 5)
    }

    /// A long way along a new route, or a turn made on it, is taking it up. A step that runs straight on isn't a turn.
    func testARouteIsTakenUpAfterALongWayOrATurn() {
        var follower = RouteFollower(route: route([(0, 0), (40, 0), (900, 0), (900, 300)]), rerouted: true)
        _ = prompts(&follower, ride(from: (0, 0), course: 90, speed: 6, t: 0, seconds: 60))
        XCTAssertEqual(follower.phase, .following)
        XCTAssertEqual(follower.next?.ordinal, 2, "Past the step straight on")
        XCTAssertFalse(follower.takenUp)
        _ = prompts(&follower, ride(from: (366, 0), course: 90, speed: 6, t: 61, seconds: 10))
        XCTAssertTrue(follower.takenUp)
        follower = RouteFollower(route: route([(0, 0), (40, 0), (40, 300)]), rerouted: true)
        _ = prompts(&follower, ride(from: (0, 0), course: 90, speed: 6, t: 0, seconds: 6))
        XCTAssertFalse(follower.takenUp)
        _ = prompts(&follower, ride(from: (40, 4), course: 0, speed: 6, t: 7, seconds: 2))
        XCTAssertTrue(follower.takenUp)
    }

    /// Setting off away from the route's start asks for a way from here instead of "Head to the route" for good.
    func testSettingOffTheOtherWayAsksForARoute() async {
        start(route([(0, 0), (1000, 0)]))
        feed(ride(from: (-40, 0), course: 270, speed: 5, t: 1, seconds: 25))
        await settle()
        XCTAssertEqual(reroutes.requests.count, 1)
    }

    // MARK: Stations

    /// The signal goes at a subway entrance and stays gone: the trip moves on to the train. The ride recording since the
    /// start isn't finished by a guess.
    func testLosingTheSignalAtASubwayEntranceMovesOnToTheTrain() {
        let (option, skate) = stationTrip(bus: false, skating: true)
        trips.start(guide(option), routes: [0: skate], navigator: .coast)
        XCTAssertEqual(rides.boundaries, [.start], "Recording")
        feed(ride(from: (0, 0), course: 90, speed: 5, t: 0, seconds: 34))
        XCTAssertEqual(trips.guide?.index, 0)
        wakeUntilTheTrain()
        XCTAssertEqual(trips.guide?.index, 1)
        XCTAssertEqual(clock.now.timeIntervalSince(Grid.start), 54, accuracy: 1)
        XCTAssertEqual(rides.boundaries, [.start], "Left for the rider to finish")
        XCTAssertNotNil(rides.recording)
    }

    /// Under elevated tracks fixes stay rough but keep coming. That isn't a lost signal, so the trip waits.
    func testRoughFixesAtAStationAreNotALostSignal() {
        let (option, skate) = stationTrip(bus: false, skating: true)
        trips.start(guide(option), routes: [0: skate], navigator: .coast)
        feed(ride(from: (0, 0), course: 90, speed: 5, t: 0, seconds: 34))
        for second in 35...80 {
            feed([TripFix(spot: Grid.spot(172, 8), accuracy: 70, time: Grid.start + Double(second), speed: 0)])
            trips.wakeUp()
        }
        XCTAssertEqual(trips.guide?.index, 0)
        wakeUntilTheTrain()
        XCTAssertEqual(trips.guide?.index, 1, "Then it goes")
        XCTAssertEqual(clock.now.timeIntervalSince(Grid.start), 100, accuracy: 1)
    }

    private func wakeUntilTheTrain() {
        for _ in 0..<12 where trips.guide?.index == 0 {
            clock.now = max(clock.now, trips.wakeAt ?? clock.now)
            trips.wakeUp()
        }
    }

    func testLosingTheSignalAtABusStopOrFarFromTheStationSaysNothing() {
        for (bus, seconds) in [(true, 125), (false, 80)] {
            clock.now = Grid.start
            let (option, walk) = stationTrip(bus: bus)
            trips.start(guide(option), routes: [0: walk], navigator: .coast)
            feed(ride(from: (0, 0), course: 90, speed: 1.4, t: 0, seconds: seconds))
            clock.now += 60
            trips.wakeUp()
            XCTAssertEqual(trips.guide?.index, 0)
            trips.close()
        }
    }

    /// A train still running into the station hasn't arrived. One that has stopped, or a rider on the street, has.
    func testAMovingTrainNearTheStopIsStillARide() {
        let legs = TripLeg.build(stationTrip(bus: false).option, destination: "Kent Ave")
        XCTAssertEqual(TripProgress.check(legs, at: 1, fix: at(2800, 0, 0, speed: 14, course: 90), now: Grid.start), .stay)
        XCTAssertEqual(TripProgress.check(legs, at: 1, fix: at(2990, 0, 0, speed: 0), now: Grid.start), .advance)
        // Without a speed, two fixes near the stop say it.
        XCTAssertEqual(TripProgress.check(legs, at: 1, fix: at(2990, 0, 0), now: Grid.start), .stay, "Maybe still running in")
        XCTAssertEqual(TripProgress.check(legs, at: 1, fix: at(2900, 0, 0), after: at(2830, 0, -5), now: Grid.start), .stay, "14 m/s")
        XCTAssertEqual(TripProgress.check(legs, at: 1, fix: at(2990, 0, 0), after: at(2985, 0, -5), now: Grid.start), .advance)
    }

    /// A red light a block before the stop isn't the stop. A train's exits can be that far away, so its rule stays wide.
    func testABusAtALightBeforeTheStopIsStillARide() {
        let bus = TripLeg.build(stationTrip(bus: true).option, destination: "Kent Ave")
        let train = TripLeg.build(stationTrip(bus: false).option, destination: "Kent Ave")
        let light = at(2850, 0, 0, speed: 0)
        XCTAssertEqual(TripProgress.check(bus, at: 1, fix: light, now: Grid.start), .stay)
        XCTAssertEqual(TripProgress.check(train, at: 1, fix: light, now: Grid.start), .advance)
        XCTAssertEqual(TripProgress.check(bus, at: 1, fix: at(2980, 0, 0, speed: 0), now: Grid.start), .advance)
        // Nor does a rough position widen the stop by a block.
        let rough = TripFix(spot: Grid.spot(2910, 0), accuracy: 45, time: Grid.start, speed: 0)
        XCTAssertEqual(TripProgress.check(bus, at: 1, fix: rough, now: Grid.start), .stay)
    }

    /// Under the shelter 30 m short of the route's end, the trip moves on to the bus. A short stop on the way doesn't.
    func testWaitingByTheStopMovesOnToTheBus() {
        let (option, walk) = stationTrip(bus: true)
        trips.start(guide(option), routes: [0: walk], navigator: .coast)
        feed(ride(from: (0, 0), course: 90, speed: 1.4, t: 0, seconds: 121))
        feed((122...150).map { at(170, 3, Double($0), speed: 0) })
        XCTAssertEqual(trips.guide?.index, 0, "It could be a light")
        feed((151...175).map { at(170, 3, Double($0), speed: 0) })
        XCTAssertEqual(trips.guide?.index, 1)
    }

    /// Standing with the last turn still to make may be a long red light at that corner, so it takes twice as long.
    func testALongLightBeforeTheLastTurnIsntTheStop() {
        let (option, _) = stationTrip(bus: true)
        trips.start(guide(option), routes: [0: route([(0, 40), (200, 40), (200, 0)], walking: true)], navigator: .coast)
        feed(ride(from: (0, 40), course: 90, speed: 1.4, t: 0, seconds: 121))
        feed((122...175).map { at(170, 40, Double($0), speed: 0) })
        XCTAssertEqual(trips.guide?.index, 0, "A light can stay red this long")
        feed((176...225).map { at(170, 40, Double($0), speed: 0) })
        XCTAssertEqual(trips.guide?.index, 1)
    }

    /// Off one stop early, then skating along the next street: no fix comes near the planned stop, and the trip moves on.
    /// A bus crawling toward the stop makes no progress along that street, even if the way on runs back along the bus's.
    func testSkatingOnFromAnotherStopEndsTheBusRide() {
        func board(then next: [(Double, Double)]) {
            clock.now = Grid.start
            let (option, walk) = stationTrip(bus: true)
            trips.start(guide(option), routes: [0: walk, 2: route(next)], navigator: .coast)
            feed(ride(from: (0, 0), course: 90, speed: 1.4, t: 0, seconds: 121))
            feed((122...175).map { at(170, 3, Double($0), speed: 0) })
            XCTAssertEqual(trips.guide?.index, 1)
        }
        board(then: [(3000, 0), (3000, 500)])
        feed((0...20).map { at(2700 + 11 * Double($0), 0, 600 + 4 * Double($0), speed: 3, course: 90) })
        XCTAssertEqual(trips.guide?.index, 1, "Still 80 m short of the stop")
        feed((0...8).map { at(3000, 120 + 20 * Double($0), 700 + 4 * Double($0), speed: 5, course: 0) })
        XCTAssertEqual(trips.guide?.index, 2)
        trips.close()
        board(then: [(3000, 0), (2500, 0)])
        feed((0...20).map { at(2700 + 11 * Double($0), 0, 600 + 4 * Double($0), speed: 3, course: 90) })
        XCTAssertEqual(trips.guide?.index, 1, "Toward the stop, not on from it")
        trips.close()
    }

    /// An elevated train with fixes good to 20 m all the way: from standing to 14 m/s, a stop halfway, and in to the
    /// last. The step may end as it brakes at the platform, not blocks before, nor at the stop halfway.
    func testATrainRideEndsAtThePlatform() {
        let legs = TripLeg.build(stationTrip(bus: false).option, destination: "Kent Ave")
        var ends: [Double] = []
        for seed in 0..<12 {
            var noise = ReplayNoise(seed), x = 200.0, speed = 0.0, seconds = 0.0, dwell = 0.0, stops = [1600.0, 3000.0]
            while let stop = stops.first {
                let accuracy = 20.0
                let fix = TripFix(spot: Grid.spot(x + accuracy / 1.5 * noise.normal(), accuracy / 1.5 * noise.normal()), accuracy: accuracy,
                                  time: Grid.start + seconds, speed: max(0, speed + 0.5 * noise.normal()), course: 90)
                if TripProgress.check(legs, at: 1, fix: fix, now: fix.time) == .advance {
                    ends.append(3000 - x)
                    break
                }
                seconds += 1
                if dwell > 0 { dwell -= 1; continue }
                // Brakes at 1 m/s² for the stop.
                speed = min(14, speed + 1, (2 * max(0, stop - x)).squareRoot())
                x += speed
                if stop - x < 1 { x = stop; speed = 0; dwell = 25; stops.removeFirst() }
            }
        }
        print("REPLAY | train ride, step ended with meters to go | median \(ReplayResult.median(ends)) | most \(ReplayResult.most(ends))")
        XCTAssertEqual(ends.count, 12, "Every ride ends by itself")
        XCTAssertLessThan(ReplayResult.most(ends), 60)
    }

    // MARK: Arriving

    /// On foot, 40 m from the door is half a minute early.
    func testAWalkArrivesAtTheDoorNotHalfABlockShort() {
        start(route([(0, 0), (200, 0)], walking: true))
        feed(ride(from: (0, 0), course: 90, speed: 1.4, t: 0, seconds: 121))
        XCTAssertEqual(trips.guide?.state, .active, "30 m short")
        feed(ride(from: (170.8, 0), course: 90, speed: 1.4, t: 122, seconds: 20))
        XCTAssertEqual(trips.guide?.state, .arrived)
    }

    // MARK: Battery

    func testLongStretchesUseLessLocationPowerUntilTheTurnNears() {
        start(route([(0, 0), (1200, 0), (1200, 400)]))
        XCTAssertEqual(location.starts, [.street])
        feed(ride(from: (0, 0), course: 90, speed: 6, t: 0, seconds: 100))
        XCTAssertEqual(location.starts, [.street, .cruise], "Asked once")
        feed(ride(from: (606, 0), course: 90, speed: 6, t: 101, seconds: 75))
        XCTAssertEqual(location.starts, [.street, .cruise, .street], "Best again before the turn")
        XCTAssertGreaterThan(trips.follower?.toNext ?? 0, 100)
    }

    func testTheCheaperAccuracyStillNeedsPreciseLocationAndNeverRecordsARide() {
        let manager = StubManager()
        let location = TripLocation(makeManager: { manager })
        location.start(.street)
        XCTAssertEqual(manager.desiredAccuracy, kCLLocationAccuracyBest)
        location.start(.cruise)
        XCTAssertEqual(manager.desiredAccuracy, kCLLocationAccuracyNearestTenMeters)
        XCTAssertEqual(manager.distanceFilter, kCLDistanceFilterNone)
        // A ride begun with the phone locked records with the trip's fixes, and counts only good ones.
        let gps = RideGPS(makeManager: { StubManager() })
        location.lend(to: gps)
        gps.start(at: .now - 5, foreground: false)
        location.start(.cruise)
        XCTAssertEqual(manager.desiredAccuracy, kCLLocationAccuracyBest)
    }
}
