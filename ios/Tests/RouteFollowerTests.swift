import XCTest
@testable import Coastal

/// Synthetic routes in local meters east and north of a Williamsburg corner.
enum Grid {
    static let origin = Spot(lat: 40.7146, lon: -73.9681)

    static func spot(_ east: Double, _ north: Double) -> Spot {
        Spot(lat: origin.lat + north / 110_540, lon: origin.lon + east / (111_320 * cos(origin.lat * .pi / 180)))
    }

    static func path(_ points: [(Double, Double)]) -> [Spot] { points.map { spot($0.0, $0.1) } }

    /// A: east 100 m, left, north 100 m, right, east 100 m.
    static let routeA = FrozenRoute(
        path: path([(0, 0), (100, 0), (100, 100), (200, 100)]),
        steps: [
            FrozenStep(instructions: "", notice: nil, meters: 100, path: path([(0, 0), (100, 0)])),
            FrozenStep(instructions: "Turn left onto North St", notice: nil, meters: 100, path: path([(100, 0), (100, 100)])),
            FrozenStep(instructions: "Turn right onto Kent Ave", notice: nil, meters: 100, path: path([(100, 100), (200, 100)])),
            FrozenStep(instructions: "Arrive at the destination", notice: nil, meters: 0, path: path([(200, 100)])),
        ],
        mode: .cycling, meters: 300, notices: [])

    /// B: north 100 m, then east 200 m. Faster in the test, never chosen.
    static let routeB = FrozenRoute(
        path: path([(0, 0), (0, 100), (200, 100)]),
        steps: [
            FrozenStep(instructions: "", notice: nil, meters: 100, path: path([(0, 0), (0, 100)])),
            FrozenStep(instructions: "Turn right onto Kent Ave", notice: nil, meters: 200, path: path([(0, 100), (200, 100)])),
        ],
        mode: .cycling, meters: 300, notices: [])

    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// Accurate fixes at 5 m/s along the given points, so each fix's time follows the distance covered.
    static func fixes(_ points: [(Double, Double)], from time: Date = start, accuracy: Double = 5) -> [TripFix] {
        var clock = time, last: Spot?
        return points.map { point in
            let here = spot(point.0, point.1)
            if let last { clock += max(1, last.meters(to: here) / 5) }
            last = here
            return TripFix(spot: here, accuracy: accuracy, time: clock)
        }
    }
}

final class RouteFollowerTests: XCTestCase {
    private func feed(_ follower: inout RouteFollower, _ fixes: [TripFix]) -> [FollowEvent] {
        fixes.flatMap { follower.ingest($0, now: $0.time) }
    }

    private func cues(_ events: [FollowEvent]) -> [String] {
        events.compactMap { if case .cue(let cue, let stage) = $0 { "\(cue.turn.rawValue)/\(stage.rawValue)" } else { nil } }
    }

    func testCuesComeFromTheAcceptedStepsWithTurnsFromTheLine() {
        let follower = RouteFollower(route: Grid.routeA)
        XCTAssertEqual(follower.cues.map(\.turn), [.left, .right, .arrive])
        XCTAssertEqual(follower.cues.map(\.text), ["Turn left onto North St", "Turn right onto Kent Ave", "Arrive at the destination"])
        XCTAssertEqual(follower.cues[0].along, 100, accuracy: 1)
        XCTAssertEqual(follower.cues[1].along, 200, accuracy: 1)
        XCTAssertEqual(follower.cues[2].along, 300, accuracy: 1)
    }

    /// Right to the crosswalk, over it, then left: Apple gives the whole move in one sentence.
    func testTheArrowNeverPointsAgainstTheWords() {
        /// Three corners, then the end. The first two turns have an instruction each.
        func route(_ first: String, second: String, _ points: [(Double, Double)] = [(0, 0), (0, 100), (60, 100), (60, 300)],
                   turns: (Int, Int) = (1, 2)) -> FrozenRoute {
            let path = Grid.path(points), (one, two) = turns
            return FrozenRoute(path: path, steps: [
                FrozenStep(instructions: "", notice: nil, meters: 100, path: Array(path[0...one])),
                FrozenStep(instructions: first, notice: nil, meters: 60, path: Array(path[one...two])),
                FrozenStep(instructions: second, notice: nil, meters: 200, path: Array(path[two...])),
                FrozenStep(instructions: "Arrive at the destination", notice: nil, meters: 0, path: [path[path.count - 1]]),
            ], mode: .walking, meters: 360, notices: [])
        }
        let whole = "Dismount, use the crosswalk and turn left onto Grand Ave"
        let split = RouteFollower(route: route(whole, second: "Continue on Grand Ave")).cues
        XCTAssertEqual(split.map(\.turn), [.right, .left, .arrive])
        XCTAssertEqual(split.map(\.text).prefix(2), ["Dismount, use the crosswalk", "Turn left onto Grand Ave"], "No turn is lost")
        // The line goes right first, so the arrow does too, and the left is said where it is.
        let moved = RouteFollower(route: route("Turn left onto Grand Ave", second: "Continue on Grand Ave")).cues
        XCTAssertEqual(moved.map(\.turn), [.right, .left, .arrive])
        XCTAssertEqual(moved.map(\.text).prefix(2), ["Go right", "Turn left onto Grand Ave"])
        let twice = RouteFollower(route: route(whole, second: "Turn left onto Grand Ave")).cues
        XCTAssertEqual(twice.map(\.turn), [.right, .left, .arrive])
        XCTAssertEqual(twice.map(\.text).prefix(2), ["Dismount, use the crosswalk", "Turn left onto Grand Ave"], "Said once")
        // The next left has other words, but the line has no left before it: it is the same corner.
        let renamed = RouteFollower(route: route(whole, second: "Turn left onto the path")).cues
        XCTAssertEqual(renamed.map(\.turn), [.right, .left, .arrive], "The arrow follows the line")
        XCTAssertEqual(renamed.map(\.text).prefix(2), ["Dismount, use the crosswalk", "Turn left onto the path"])
        // The left has no cue near it, so the words say both moves in order.
        let far = RouteFollower(route: route(whole, second: "Turn left onto Bedford Ave", [(0, 0), (0, 100), (200, 100), (200, 300)])).cues
        XCTAssertEqual(far.map(\.turn), [.right, .left, .arrive])
        XCTAssertEqual(far[0].text, "Go right, dismount, use the crosswalk and turn left onto Grand Ave")
        // A jog right before the left that is meant, with another left after it: Grand Ave is not lost.
        let jog = RouteFollower(route: route("Turn left onto Grand Ave", second: "Turn left onto Bedford Ave",
                                             [(0, 0), (0, 100), (40, 100), (40, 180), (-100, 180)], turns: (1, 3))).cues
        XCTAssertEqual(jog.map(\.turn), [.left, .left, .arrive])
        XCTAssertEqual(jog.map(\.text).prefix(2), ["Turn left onto Grand Ave", "Turn left onto Bedford Ave"])
        // Straight over the crossing, and another street's left further on.
        let over = RouteFollower(route: route(whole, second: "Turn left onto Bedford Ave", [(0, 0), (0, 100), (0, 220), (-100, 220)])).cues
        XCTAssertEqual(over.map(\.turn), [.left, .left, .arrive])
        XCTAssertEqual(over[0].text, whole)
        // Words and line agree, or the words name no turn: nothing changes.
        XCTAssertEqual(RouteFollower(route: route("Turn right onto Bay Pl", second: "Turn left onto Grand Ave")).cues.map(\.turn), [.right, .left, .arrive])
        XCTAssertEqual(RouteFollower(route: route("Keep left", second: "Turn left onto Grand Ave")).cues[0].turn, .right)
    }

    func testTheSideAnInstructionNames() {
        XCTAssertEqual(TurnWords.side(in: "Turn left onto Right St"), .left)
        XCTAssertEqual(TurnWords.side(in: "Cross the road and turn sharp right"), .right)
        for text in ["Turn left, then turn right", "Continue onto Left Bank", "The destination is on your right", "Keep right", ""] {
            XCTAssertNil(TurnWords.side(in: text), text)
        }
    }

    func testARouteWithoutStepsStillArrives() {
        let bare = FrozenRoute(path: Grid.routeA.path, steps: [], mode: .walking, meters: 300, notices: [])
        XCTAssertEqual(RouteFollower(route: bare).cues.map(\.turn), [.arrive])
    }

    func testAStepThatDoesNotLieOnTheLineMakesNoCue() {
        var steps = Grid.routeA.steps
        steps[1] = FrozenStep(instructions: "Turn left onto Elsewhere", notice: nil, meters: 100, path: Grid.path([(500, 500)]))
        let route = FrozenRoute(path: Grid.routeA.path, steps: steps, mode: .cycling, meters: 300, notices: [])
        XCTAssertEqual(RouteFollower(route: route).cues.map(\.text), ["Turn right onto Kent Ave", "Arrive at the destination"])
    }

    /// Route A while B is faster: progress is measured on A, one approach and one turn cue, no repeats on jitter.
    func testFollowsTheAcceptedLineWithOneCueEach() {
        var follower = RouteFollower(route: Grid.routeA)
        var events = feed(&follower, Grid.fixes([(0, 0), (10, 0), (50, 0)]))
        XCTAssertEqual(follower.phase, .following)
        XCTAssertEqual(cues(events), ["left/approach"])
        let late = Grid.start + 18
        events = feed(&follower, [TripFix(spot: Grid.spot(90, 0), accuracy: 5, time: late),
                                  TripFix(spot: Grid.spot(88, 3), accuracy: 5, time: late + 1),
                                  TripFix(spot: Grid.spot(91, -2), accuracy: 5, time: late + 2)])
        XCTAssertEqual(cues(events), ["left/now"], "One turn cue, then jitter repeats nothing")
        events = feed(&follower, Grid.fixes([(100, 10), (100, 30)], from: late + 6))
        XCTAssertEqual(cues(events), [])
        XCTAssertEqual(follower.next?.turn, .right)
        XCTAssertEqual(follower.remaining, 170, accuracy: 2)
        XCTAssertEqual(follower.toNext ?? 0, 70, accuracy: 2)
    }

    func testTurnLeadTimeTracksBoardSpeedAtBothFixRates() {
        for hz in [1, 2] {
            for mph in [10.0, 24.0] {
                let speed = mph * 0.44704
                var follower = RouteFollower(route: Grid.routeA)
                var leads: [Double] = []
                for i in 0...Int(95 / speed * Double(hz)) {
                    let t = Double(i) / Double(hz)
                    let fix = TripFix(spot: Grid.spot(speed * t, 0), accuracy: 5, time: Grid.start + t)
                    if !cues(feed(&follower, [fix])).isEmpty { leads.append(100 / speed - t) }
                }
                XCTAssertEqual(follower.speed, speed, accuracy: 0.01)
                XCTAssertEqual(leads.count, 2)
                XCTAssertGreaterThan(leads.first ?? 0, 8)
                XCTAssertGreaterThanOrEqual(leads.last ?? 0, 3)
            }
        }
    }

    func testAWalkCuesCloserToTheTurn() {
        let walk = FrozenRoute(path: Grid.routeA.path, steps: Grid.routeA.steps, mode: .walking, meters: 300, notices: [])
        var follower = RouteFollower(route: walk)
        let events = feed(&follower, Grid.fixes([(0, 0), (10, 0), (50, 0), (70, 0)]))
        XCTAssertEqual(cues(events), ["left/approach"], "Walking approach is at most 35 m out")
    }

    func testADetourAlertsOnceAndRejoiningReplaysNothing() {
        var follower = RouteFollower(route: Grid.routeA)
        var events = feed(&follower, Grid.fixes([(0, 0), (30, 0), (60, 0), (90, 0), (100, 0)]))
        XCTAssertEqual(cues(events), ["left/approach", "left/now"])
        // Carries straight on past the left turn.
        events = feed(&follower, Grid.fixes([(140, 0), (150, 0), (160, 0), (170, 0), (180, 0), (190, 0)], from: Grid.start + 30))
        XCTAssertEqual(events.filter { $0 == .offRoute }.count, 1)
        XCTAssertEqual(follower.phase, .offRoute)
        XCTAssertEqual(cues(events), [])
        XCTAssertFalse(events.contains(.arrived))
        // Comes back the same way and turns.
        events = feed(&follower, Grid.fixes([(150, 0), (110, 0), (100, 0), (100, 10), (100, 20)], from: Grid.start + 60))
        XCTAssertEqual(events.filter { $0 == .backOnRoute }.count, 1)
        XCTAssertEqual(follower.phase, .following)
        XCTAssertEqual(cues(events), [], "The missed left is never spoken again")
        XCTAssertEqual(follower.next?.turn, .right)
    }

    /// The turn was said, then the rider left the route before it. Back on the route short of it, it is said again.
    func testATurnStillAheadIsGivenAgainAfterADetour() {
        var follower = RouteFollower(route: Grid.routeA)
        var events = feed(&follower, Grid.fixes([(0, 0), (30, 0), (60, 0), (70, 0), (80, 0), (90, 0)]))
        XCTAssertTrue(cues(events).contains("left/now"), "\(cues(events))")
        events = feed(&follower, Grid.fixes([(90, -20), (85, -45), (75, -60), (60, -70), (40, -70)], from: Grid.start + 20))
        XCTAssertEqual(events.filter { $0 == .offRoute }.count, 1)
        events = feed(&follower, Grid.fixes([(20, -30), (30, -5), (40, 0), (50, 0), (60, 0), (70, 0), (80, 0), (90, 0)], from: Grid.start + 60))
        XCTAssertEqual(events.filter { $0 == .backOnRoute }.count, 1)
        XCTAssertTrue(cues(events).contains("left/now"), "\(cues(events))")
        XCTAssertEqual(Set(cues(events)).count, cues(events).count, "Each once")
    }

    func testOneStrayOrInaccurateFixIsNotADetour() {
        var follower = RouteFollower(route: Grid.routeA)
        _ = feed(&follower, Grid.fixes([(0, 0), (10, 0), (20, 0)]))
        var events = follower.ingest(TripFix(spot: Grid.spot(30, 60), accuracy: 5, time: Grid.start + 6), now: Grid.start + 6)
        events += follower.ingest(TripFix(spot: Grid.spot(40, 80), accuracy: 60, time: Grid.start + 8), now: Grid.start + 8)
        events += feed(&follower, Grid.fixes([(40, 0), (50, 0)], from: Grid.start + 10))
        XCTAssertFalse(events.contains(.offRoute))
        XCTAssertEqual(follower.phase, .following)
    }

    func testGoingTheWrongWayIsOffRoute() {
        var follower = RouteFollower(route: Grid.routeA)
        _ = feed(&follower, Grid.fixes([(0, 0), (20, 0), (50, 0), (80, 0)]))
        let events = feed(&follower, Grid.fixes([(60, 0), (40, 0), (30, 0)], from: Grid.start + 20))
        XCTAssertEqual(events.filter { $0 == .offRoute }.count, 1)
    }

    func testArrivalTakesTwoFixesOnTheLastStretch() {
        var follower = RouteFollower(route: Grid.routeA)
        _ = feed(&follower, Grid.fixes([(100, 80), (100, 100)]))
        var events = feed(&follower, Grid.fixes([(160, 100), (185, 100)], from: Grid.start + 10))
        XCTAssertFalse(events.contains(.arrived))
        events = follower.ingest(TripFix(spot: Grid.spot(195, 100), accuracy: 5, time: Grid.start + 20), now: Grid.start + 20)
        XCTAssertEqual(events.filter { $0 == .arrived }.count, 1)
        XCTAssertEqual(follower.phase, .arrived)
        XCTAssertTrue(follower.ingest(TripFix(spot: Grid.spot(199, 100), accuracy: 5, time: Grid.start + 21), now: Grid.start + 21).isEmpty)
    }

    /// A loop that starts 10 m from where it ends doesn't finish at the start.
    func testPassingNearTheEndEarlyIsNotArrival() {
        let loop = FrozenRoute(path: Grid.path([(0, 0), (100, 0), (100, 100), (0, 100), (0, 10)]), steps: [], mode: .walking,
                               meters: 390, notices: [])
        var follower = RouteFollower(route: loop)
        let events = feed(&follower, Grid.fixes([(0, 0), (3, 0), (8, 0), (5, 2)]))
        XCTAssertFalse(events.contains(.arrived))
        XCTAssertLessThan(follower.along, 20)
    }

    func testAGPSGapPausesTurnsThenFreshFixesPickUpWhereItWas() {
        var follower = RouteFollower(route: Grid.routeA)
        _ = feed(&follower, Grid.fixes([(0, 0), (20, 0), (40, 0)]))
        let lastGood = Grid.start + 8
        XCTAssertTrue(follower.check(now: lastGood + 5).isEmpty)
        XCTAssertEqual(follower.check(now: lastGood + 45), [.uncertain])
        XCTAssertEqual(follower.check(now: lastGood + 50), [], "Said once")
        XCTAssertEqual(follower.phase, .uncertain)
        // A queued batch from before the gap, delivered late, is too old to use.
        var events = follower.ingest(TripFix(spot: Grid.spot(60, 0), accuracy: 5, time: lastGood + 4), now: lastGood + 46)
        XCTAssertEqual(follower.phase, .uncertain)
        XCTAssertTrue(events.isEmpty)
        // Out of a tunnel: two fresh fixes further on, near the turn already passed.
        events = follower.ingest(TripFix(spot: Grid.spot(100, 40), accuracy: 8, time: lastGood + 47), now: lastGood + 47)
        events += follower.ingest(TripFix(spot: Grid.spot(100, 50), accuracy: 8, time: lastGood + 49), now: lastGood + 49)
        XCTAssertEqual(follower.phase, .following)
        XCTAssertFalse(cues(events).contains { $0.hasPrefix("left") }, "No late cue for the left that was passed in the gap")
        XCTAssertEqual(follower.along, 150, accuracy: 3)
    }

    func testFixesOutOfOrderOrFromTheFutureAreIgnored() {
        var follower = RouteFollower(route: Grid.routeA)
        _ = feed(&follower, Grid.fixes([(0, 0), (20, 0), (40, 0)]))
        let along = follower.along
        _ = follower.ingest(TripFix(spot: Grid.spot(80, 0), accuracy: 5, time: Grid.start + 2), now: Grid.start + 10)
        _ = follower.ingest(TripFix(spot: Grid.spot(80, 0), accuracy: 5, time: Grid.start + 60), now: Grid.start + 10)
        XCTAssertEqual(follower.along, along)
    }

    /// Two decks or parallel streets the same distance away: the follower doesn't jump between them.
    func testItDoesNotJumpToAFarPartOfTheLineThatPassesClose() {
        let hairpin = FrozenRoute(path: Grid.path([(0, 0), (200, 0), (200, 6), (0, 6)]), steps: [], mode: .walking, meters: 406, notices: [])
        var follower = RouteFollower(route: hairpin)
        _ = feed(&follower, Grid.fixes([(0, 0), (20, 0), (40, 3)]))
        XCTAssertLessThan(follower.along, 60, "Stays on the first stretch, never the return 6 m away")
    }

    func testProgressAndAcquiringBeforeTheFirstGoodFixes() {
        var follower = RouteFollower(route: Grid.routeA)
        XCTAssertEqual(follower.phase, .acquiring)
        _ = follower.ingest(TripFix(spot: Grid.spot(0, 0), accuracy: 40, time: Grid.start), now: Grid.start)
        XCTAssertEqual(follower.phase, .acquiring, "Too rough to match")
        _ = feed(&follower, Grid.fixes([(100, 40), (100, 50)], from: Grid.start + 2))
        XCTAssertEqual(follower.phase, .following, "Joins mid-route")
        XCTAssertEqual(follower.progress, 0.5, accuracy: 0.02)
    }
}
