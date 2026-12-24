import Foundation
@testable import Coastal

/// Replays made-up rides through the route follower and measures what a rider would notice. Every street here is
/// drawn by hand on a grid; no recorded ride is ever used. The noise comes from a seeded generator, so a run repeats.
struct ReplayRide {
    /// A stretch of the ride. `along` is where it starts on the route, nil when it isn't on the route.
    struct Part { let points: [(Double, Double)]; let along: Double? }

    let name: String
    let route: [(Double, Double)]
    var parts: [Part]
    /// Meters per second.
    let speed: Double
    var walking = false
    /// What the phone says its accuracy is. The error drawn matches it: 68% of fixes are inside.
    var accuracy = 5.0
    /// Seconds from, to, and the offset between tall buildings the phone doesn't own up to.
    var drift: [(ClosedRange<Double>, (Double, Double))] = []
    /// Seconds with no fix at all.
    var gaps: [ClosedRange<Double>] = []
    /// Seconds with fixes good to 35 m only.
    var rough: [ClosedRange<Double>] = []
    /// Meters along the route and seconds stopped there.
    var stops: [(Double, Double)] = []
    /// Seconds the course runs behind, as on phones that smooth it.
    var lag = 0

    static let city: [(Double, Double)] = [(0, 0), (400, 0), (400, 250), (490, 250), (490, 310), (990, 310), (990, 10)]

    /// Rides the whole route.
    static func along(_ name: String, _ speed: Double, on route: [(Double, Double)] = city, _ change: (inout ReplayRide) -> Void = { _ in }) -> ReplayRide {
        var ride = ReplayRide(name: name, route: route, parts: [Part(points: route, along: 0)], speed: speed)
        change(&ride)
        return ride
    }

    /// Rides the first street to 400 m, then straight on where the route turns left.
    static func missed(_ name: String, _ speed: Double, walking: Bool = false) -> ReplayRide {
        ReplayRide(name: name, route: city, parts: [Part(points: [(0, 0), (400, 0)], along: 0), Part(points: [(400, 0), (900, 0)], along: nil)],
                   speed: speed, walking: walking)
    }

    static let all: [ReplayRide] = [
        along("walk 3 mph", 1.35) { $0.walking = true },
        along("ride 5 mph", 2.24),
        along("ride 12 mph", 5.4),
        along("ride 24 mph", 10.7),
        along("late course 18 mph", 8.05) { $0.accuracy = 12; $0.lag = 3 },
        along("late course 24 mph", 10.7) { $0.accuracy = 12; $0.lag = 3 },
        along("tall buildings", 5.4) {
            $0.accuracy = 12
            $0.drift = [(30...52, (12, 42)), (130...152, (5, 45)), (215...240, (40, 5))]
        },
        along("weak GPS", 5.4) { $0.accuracy = 10; $0.rough = [60...85, 150...170] },
        along("dropouts at turns", 6.7) { $0.gaps = [49...55, 88...94, 178...184] },
        along("lights", 5.4) { $0.accuracy = 8; $0.stops = [(385, 40), (635, 45), (1050, 30), (1285, 40)] },
        along("tunnel", 5.4) { $0.gaps = [150...175] },
        along("bridge ramp", 4.5, on: [(0, 0), (300, 0), (312, 6), (312, 14), (300, 20), (0, 20), (0, 220)]) { $0.accuracy = 8 },
        along("out and back", 5.4, on: [(0, 0), (500, 0), (500, 7), (100, 7), (100, 200)]) { $0.accuracy = 8 },
        missed("missed on foot", 1.35, walking: true),
        missed("missed 5 mph", 2.24),
        missed("missed 12 mph", 5.4),
        missed("missed 24 mph", 10.7),
        ReplayRide(name: "parallel street", route: city, parts: [Part(points: [(0, 0), (150, 0)], along: 0),
                                                                 Part(points: [(150, 0), (150, 28), (390, 28)], along: nil)], speed: 5.4),
        ReplayRide(name: "U-turn", route: city, parts: [Part(points: [(0, 0), (300, 0)], along: 0),
                                                        Part(points: [(300, 0), (300, 4), (0, 4)], along: nil)], speed: 5.4),
        ReplayRide(name: "shortcut", route: city, parts: [Part(points: [(0, 0), (330, 0)], along: 0), Part(points: [(330, 0), (400, 70)], along: nil),
                                                          Part(points: [(400, 70)] + city[2...], along: 470)], speed: 5.4),
    ]

    var frozen: FrozenRoute {
        let path = Grid.path(route), index = RouteIndex(path)
        let steps = path.indices.map { i in
            FrozenStep(instructions: i == 0 ? "" : i == path.count - 1 ? "Arrive at the end" : "Turn onto Street \(i)", notice: nil,
                       meters: 0, path: Array(path[i..<min(i + 2, path.count)]))
        }
        return FrozenRoute(path: path, steps: steps, mode: walking ? .walking : .cycling, meters: index.length, notices: [])
    }
}

/// A seeded generator (SplitMix64) with normal noise.
struct ReplayNoise {
    private var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 0xD1B5_4A32_D192_ED03 }

    private mutating func unit() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return (Double((z ^ (z >> 31)) >> 11) + 0.5) / 9_007_199_254_740_992
    }

    mutating func normal() -> Double { sqrt(-2 * log(unit())) * cos(2 * .pi * unit()) }
}

struct ReplayResult {
    var name = ""
    var seconds = 0.0, onRoute = 0.0
    /// Seconds a turn was shown more than 25 m from where it was, for the wrong turn, or off the route.
    var wrong = 0.0
    var paused = 0.0
    var falseOffRoute = 0, unnoticed = 0
    /// Seconds and meters from leaving the route to saying so.
    var noticed: [Double] = [], noticedMeters: [Double] = []
    /// Meters of progress taken back while riding forward, and times the distance shown grew.
    var backwards = 0.0, grew = 0
    /// Seconds to the turn when each prompt was given, by stage.
    var leads: [String: [Double]] = [:]
    var silent = 0, twice = 0, late = 0, whileStopped = 0
    /// Meters between the distance shown and the true one.
    var errors: [Double] = []
    /// Meters still to go when the follower called the end.
    var arrivals: [Double] = []
    /// Seconds that needed the phone's best accuracy.
    var best = 0.0
    var runs = 0.0

    private static func at(_ values: [Double], _ share: Double) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? .nan : sorted[min(sorted.count - 1, Int(share * Double(sorted.count)))]
    }
    static func median(_ values: [Double]) -> Double { at(values, 0.5) }
    static func most(_ values: [Double]) -> Double { values.max() ?? .nan }
    static func least(_ values: [Double]) -> Double { values.min() ?? .nan }
    static func p95(_ values: [Double]) -> Double { at(values, 0.95) }

    static let heading = "REPLAY | ride | wrong % | false off route | never noticed | noticed s (max) | noticed m | back m | grew | paused % | error m (p95)"
        + " | early s | ready s | turn s (least) | no prompt | twice | late | stopped | end m | best GPS %"

    var row: String {
        func number(_ value: Double) -> String { value.isNaN ? "-" : String(format: "%.1f", value) }
        func each(_ value: Int) -> String { String(format: "%.1f", Double(value) / runs) }
        let cells = [name, number(100 * wrong / seconds), each(falseOffRoute), each(unnoticed),
                     "\(number(Self.median(noticed))) (\(number(Self.most(noticed))))", number(Self.median(noticedMeters)),
                     number(backwards / runs), each(grew), number(100 * paused / max(1, onRoute)),
                     "\(number(errors.isEmpty ? .nan : errors.reduce(0, +) / Double(errors.count))) (\(number(Self.p95(errors))))",
                     number(Self.median(leads["early"] ?? [])), number(Self.median(leads["approach"] ?? [])),
                     "\(number(Self.median(leads["now"] ?? []))) (\(number(Self.least(leads["now"] ?? []))))",
                     each(silent), each(twice), each(late), each(whileStopped), number(Self.median(arrivals)), number(100 * best / seconds)]
        return "REPLAY | " + cells.joined(separator: " | ")
    }
}

extension ReplayRide {
    private struct Moment { let time: Double, spot: (Double, Double), along: Double?, moving: Bool, course: Double }

    private func moments() -> [Moment] {
        let lines = parts.map { RouteIndex(Grid.path($0.points)) }
        func place(_ line: RouteIndex, _ distance: Double) -> (Double, Double) {
            let spot = line.spot(at: distance)
            return ((spot.lon - Grid.origin.lon) * 111_320 * cos(Grid.origin.lat * .pi / 180), (spot.lat - Grid.origin.lat) * 110_540)
        }
        var found: [Moment] = [], part = 0, done = 0.0, time = 0.0, hold = 0.0, waiting = stops
        while true {
            let line = lines[part], on = parts[part].along
            let before = place(line, max(0, done - 0.5)), after = place(line, min(line.length, done + 0.5))
            let course = (atan2(after.0 - before.0, after.1 - before.1) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
            found.append(Moment(time: time, spot: place(line, done), along: on.map { $0 + done }, moving: hold <= 0, course: course))
            time += 1
            if hold > 0 { hold -= 1; continue }
            done += speed
            if let on, let stop = waiting.first, on + done >= stop.0 { hold = stop.1; waiting.removeFirst() }
            guard done >= line.length else { continue }
            guard part + 1 < parts.count else { break }
            done -= line.length
            part += 1
        }
        // A few seconds at the end, standing still.
        let end = parts[parts.count - 1], line = lines[lines.count - 1]
        for _ in 0..<6 {
            found.append(Moment(time: time, spot: place(line, line.length), along: end.along.map { $0 + line.length }, moving: false, course: -1))
            time += 1
        }
        return found
    }

    /// `easy` says when the phone may use its cheaper accuracy: fixes are then half as rough again.
    func measure(seeds: Int = 12, easy: (RouteFollower) -> Bool = { $0.easy }) -> ReplayResult {
        var result = ReplayResult(name: name)
        let ride = moments(), route = frozen, cues = RouteFollower(route: route).cues
        let left = ride.first { $0.along == nil }?.time
        var passed: [Int: Double] = [:]
        for (a, b) in zip(ride, ride.dropFirst()) {
            guard let from = a.along, let to = b.along, to > from else { continue }
            for cue in cues where cue.along > from && cue.along <= to { passed[cue.ordinal] = a.time + (cue.along - from) / (to - from) }
        }
        for seed in 0..<seeds {
            result.runs += 1
            var noise = ReplayNoise(seed), follower = RouteFollower(route: route), relaxed = false
            var east = 0.0, north = 0.0, last = 0.0, notice: Double?, shown: (ordinal: Int, tens: Int)?
            var heard: [String: [(time: Double, moving: Bool)]] = [:], courses: [Double] = []
            for moment in ride {
                let now = Grid.start + moment.time
                let rough = rough.contains { $0.contains(moment.time) }
                let accuracy = rough ? 35 : max(accuracy, relaxed ? 10 : 0), spread = accuracy / 1.5
                // Errors last: each second keeps most of the one before.
                east = 0.9 * east + 0.436 * noise.normal()
                north = 0.9 * north + 0.436 * noise.normal()
                var offset = (east * spread, north * spread)
                for (range, by) in drift where range.contains(moment.time) {
                    let share = min(1, (moment.time - range.lowerBound) / 4, (range.upperBound - moment.time) / 4)
                    offset.0 += by.0 * share
                    offset.1 += by.1 * share
                }
                let measured = moment.moving ? max(0, speed + 0.3 * noise.normal()) : abs(0.15 * noise.normal())
                courses.append(moment.moving ? (moment.course + 5 * noise.normal() + 360).truncatingRemainder(dividingBy: 360) : -1)
                let course = moment.moving ? courses[max(0, courses.count - 1 - lag)] : -1
                let fix = TripFix(spot: Grid.spot(moment.spot.0 + offset.0, moment.spot.1 + offset.1), accuracy: accuracy, time: now,
                                  speed: measured, course: course)
                let events = gaps.contains { $0.contains(moment.time) } ? follower.check(now: now) : follower.ingest(fix, now: now)
                result.seconds += 1
                if !relaxed { result.best += 1 }
                relaxed = easy(follower)
                for event in events {
                    switch event {
                    case .offRoute:
                        if moment.along != nil, left.map({ moment.time < $0 }) ?? true {
                            result.falseOffRoute += 1
                        } else if let left, notice == nil {
                            notice = moment.time - left
                        }
                    case .cue(let cue, let stage):
                        heard["\(cue.ordinal).\(stage.rawValue)", default: []].append((moment.time, moment.moving))
                        if !moment.moving { result.whileStopped += 1 }
                    case .arrived:
                        if let along = moment.along { result.arrivals.append(follower.index.length - along) }
                    case .backOnRoute, .uncertain: break
                    }
                }
                let current = follower.currentCue(at: now), distance = follower.toNext(at: now)
                guard let along = moment.along else {
                    let place = Grid.spot(moment.spot.0, moment.spot.1)
                    if current != nil, follower.index.spot(at: follower.along).meters(to: place) > 25 { result.wrong += 1 }
                    continue
                }
                result.onRoute += 1
                if follower.phase == .following { result.backwards += max(0, last - follower.along - 1) }
                last = follower.along
                guard let current, let distance else {
                    if follower.phase != .arrived { result.paused += 1 }
                    shown = nil
                    continue
                }
                let error = abs((current.along - distance) - along)
                if error > 25 { result.wrong += 1 }
                result.errors.append(error)
                let tens = Int((distance * 0.328084).rounded())
                if let shown, shown.ordinal == current.ordinal, tens > shown.tens { result.grew += 1 }
                shown = (current.ordinal, tens)
            }
            if let left {
                if let notice {
                    result.noticed.append(notice)
                    result.noticedMeters.append(notice * speed)
                } else if left < ride[ride.count - 1].time, parts.count == 2 { result.unnoticed += 1 }
            }
            for cue in cues where cue.turn != .arrive {
                guard let at = passed[cue.ordinal] else { continue }
                var any = false
                for stage in ["early", "approach", "now"] {
                    let given = heard["\(cue.ordinal).\(stage)"] ?? []
                    any = any || !given.isEmpty
                    result.twice += max(0, given.count - 1)
                    result.late += given.filter { $0.time > at }.count
                    result.leads[stage, default: []] += given.map { at - $0.time }
                }
                // A turn said together with the one before it was said.
                if !any, !follower.paired.contains(cue.ordinal) { result.silent += 1 }
            }
        }
        return result
    }
}
