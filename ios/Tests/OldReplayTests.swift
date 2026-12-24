import XCTest
@testable import Coastal

// Temporary: the follower as it was before this branch, to measure both on the same rides in one run. Removed next.
enum OldEngine {

// Matches location fixes to the frozen route: progress, the next cue, arrival, GPS gaps, detours and
// rejoining. A value type with no clock or radio of its own, so fake fix sequences drive it in tests.
// Distances are Coastal's first NYC choices; tune them on rides.

/// A turn or the arrival on the accepted route.
struct RouteCue: Codable, Equatable, Sendable {
    enum Turn: String, Codable, Sendable { case straight, slightLeft, left, sharpLeft, slightRight, right, sharpRight, uTurn, arrive }
    /// The Apple step it came from.
    let ordinal: Int
    /// Meters along the route where the maneuver is.
    let along: Double
    let turn: Turn
    /// Apple's instruction, kept as it was given.
    let text: String
}

enum CueStage: String, Codable, Sendable { case approach, now }

enum FollowEvent: Equatable, Sendable {
    case cue(RouteCue, CueStage)
    case offRoute, backOnRoute, uncertain, arrived
}

/// The route in local meters east and north of its first point, with distance along it at each vertex.
struct RouteIndex: Sendable {
    struct Match { let along: Double; let offset: Double }

    let path: [Spot]
    private let origin: Spot
    private let points: [SIMD2<Double>]
    private let cumulative: [Double]
    var length: Double { cumulative.last ?? 0 }

    init(_ path: [Spot]) {
        self.path = path
        origin = path.first ?? Spot(lat: 0, lon: 0)
        let scale = cos(origin.lat * .pi / 180)
        let origin = origin
        points = path.map { SIMD2(($0.lon - origin.lon) * 111_320 * scale, ($0.lat - origin.lat) * 110_540) }
        var total = 0.0, sums = [0.0]
        for (a, b) in zip(points, points.dropFirst()) {
            total += hypot(b.x - a.x, b.y - a.y)
            sums.append(total)
        }
        cumulative = sums
    }

    private func local(_ spot: Spot) -> SIMD2<Double> {
        SIMD2((spot.lon - origin.lon) * 111_320 * cos(origin.lat * .pi / 180), (spot.lat - origin.lat) * 110_540)
    }

    /// The nearest point of each segment between `low` and `high` meters along, nearest first.
    func matches(_ spot: Spot, from low: Double = 0, to high: Double = .infinity) -> [Match] {
        let p = local(spot)
        var found: [Match] = []
        for i in points.indices.dropLast() where cumulative[i + 1] >= low && cumulative[i] <= high {
            let a = points[i], b = points[i + 1], span = cumulative[i + 1] - cumulative[i]
            guard span > 0 else { continue }
            let d = b - a
            let t = min(1, max(0, ((p - a) * d).sum() / (span * span)))
            let along = min(high, max(low, cumulative[i] + t * span))
            let q = a + d * ((along - cumulative[i]) / span)
            found.append(Match(along: along, offset: hypot(p.x - q.x, p.y - q.y)))
        }
        return found.sorted { $0.offset < $1.offset }
    }

    func spot(at along: Double) -> Spot {
        guard let i = cumulative.indices.dropLast().last(where: { cumulative[$0] <= along }), i + 1 < path.count else {
            return along <= 0 ? path.first ?? origin : path.last ?? origin
        }
        let span = cumulative[i + 1] - cumulative[i]
        let t = span > 0 ? min(1, (along - cumulative[i]) / span) : 0
        let a = path[i], b = path[i + 1]
        return Spot(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
    }

    /// The line between two distances along it, for drawing the done and remaining parts.
    func slice(from low: Double, to high: Double) -> [Spot] {
        guard high > low else { return [] }
        let inside = path.indices.filter { cumulative[$0] > low && cumulative[$0] < high }.map { path[$0] }
        return [spot(at: low)] + inside + [spot(at: high)]
    }
}

struct RouteFollower: Sendable {
    enum Phase: Equatable, Sendable { case acquiring, following, uncertain, offRoute, arrived }

    /// Fixes rougher than this can't tell one street from the next.
    static let worstAccuracy = 25.0
    /// Fixes older than this describe where the rider was, not where they are.
    static let oldest = 6.0
    /// No good fix for this long pauses turns, as in a tunnel or under a bridge deck.
    static let silence = 8.0
    /// Close enough to the line to join or rejoin it.
    static let joinMeters = 20.0
    /// Farther than this, or twice the fix's accuracy, is a stray (S22). Two strays at least 8 s apart, while
    /// moving faster than 1.5 m/s and not closing on the line, are off route. A stop at a light never is.
    static let strayMeters = 35.0
    static let strayFor = 8.0
    static let movingSpeed = 1.5
    /// A cue counts as passed this far beyond its maneuver.
    static let passMeters = 5.0

    let index: RouteIndex
    let cues: [RouteCue]
    let walking: Bool
    private(set) var phase = Phase.acquiring
    private(set) var along = 0.0
    /// The newest fix that matched, for the map's dot.
    private(set) var fix: TripFix?
    /// Meters per second along the line, over the last two seconds of matches.
    private(set) var speed = 0.0
    private var speedSamples: [(time: Date, along: Double)] = []
    private var confident = false
    private var lastTime: Date?
    private(set) var lastGood: Date?
    private var furthest = 0.0
    private var joining: RouteIndex.Match?
    private var strays: [(time: Date, offset: Double, spot: Spot)] = []
    private var arriving = 0
    private var said: Set<String> = []

    init(route: FrozenRoute) {
        index = RouteIndex(route.path)
        walking = route.walking
        cues = Self.cues(route, index)
    }

    var remaining: Double { max(0, index.length - along) }
    var progress: Double { index.length > 0 ? min(1, along / index.length) : 0 }
    var next: RouteCue? { phase == .arrived ? nil : cues.first { $0.along > along + Self.passMeters } }
    var toNext: Double? { next.map { $0.along - along } }
    /// Turn prompts and haptics are given only while matched.
    var guiding: Bool { phase == .following && confident && strays.isEmpty }

    /// Count from the fix, never delivery. A lost connection can't keep an arrow past the corner.
    var cueExpiry: Date? {
        guard guiding, let fix, let toNext else { return nil }
        return fix.time + (speed > 0 ? min(Self.silence, toNext / speed) : Self.silence)
    }

    func currentCue(at now: Date) -> RouteCue? {
        guard let cueExpiry, now < cueExpiry else { return nil }
        return next
    }

    /// A nearby destination only counts after the last maneuver and real progress on this leg.
    func onFinalStretch(at sample: TripFix) -> Bool {
        if phase == .arrived { return true }
        return guiding && fix?.time == sample.time && remaining <= TripMonitor.finalStretch &&
            along >= min(index.length / 2, TripMonitor.arriveMeters) &&
            !cues.contains { $0.turn != .arrive && $0.along > along }
    }

    // MARK: Fixes

    mutating func ingest(_ fix: TripFix, now: Date) -> [FollowEvent] {
        guard phase != .arrived else { return [] }
        let age = now.timeIntervalSince(fix.time)
        guard (-1...Self.oldest).contains(age), fix.time > lastTime ?? .distantPast else { return check(now: now) }
        if fix.time.timeIntervalSince(lastTime ?? .distantPast) >= Self.silence { arriving = 0 }
        lastTime = fix.time
        guard (0...Self.worstAccuracy).contains(fix.accuracy) else {
            confident = false
            arriving = 0
            strays = []
            joining = nil
            return check(now: now)
        }
        let elapsed = lastGood.map { fix.time.timeIntervalSince($0) } ?? 0
        switch phase {
        case .acquiring, .offRoute, .uncertain: return join(fix, elapsed: elapsed)
        case .following: return follow(fix, elapsed: elapsed)
        case .arrived: return []
        }
    }

    /// Call when time passes without fixes. Says once that the line is uncertain.
    mutating func check(now: Date) -> [FollowEvent] {
        guard phase == .following, let lastGood else { return [] }
        if now.timeIntervalSince(lastGood) < Self.silence {
            if let cueExpiry, now >= cueExpiry { confident = false }
            return []
        }
        phase = .uncertain
        joining = nil
        strays = []
        return [.uncertain]
    }

    /// Two consistent fixes near the line join it. After a gap the search stays near where the rider was.
    private mutating func join(_ fix: TripFix, elapsed: Double) -> [FollowEvent] {
        let local = phase == .uncertain
        let window = local ? (along - 50, along + reach(elapsed, fix)) : (0, index.length)
        guard let best = pick(index.matches(fix.spot, from: window.0, to: window.1), near: local ? along : nil),
              best.offset <= max(Self.joinMeters, fix.accuracy) else {
            joining = nil
            // After a gap the rider may be on a different street. Check against the whole line
            // before declaring a detour, without moving the last matched search window.
            if local, let nearest = index.matches(fix.spot).first, nearest.offset > max(Self.strayMeters, 2 * fix.accuracy) {
                return stray(fix, offset: nearest.offset)
            }
            strays = []
            return []
        }
        strays = []
        // Two in a row, moving forward along the line, so one lucky fix near a crossing doesn't count.
        guard let first = joining, best.along >= first.along - Self.passMeters, best.along - first.along <= reach(elapsed, fix) else {
            speedSamples = [(fix.time, best.along)]
            joining = best
            return []
        }
        let was = phase
        joining = nil
        phase = .following
        settle(best, fix)
        furthest = along
        // Turns behind the rider are passed, never spoken late.
        for cue in cues where cue.along <= along + Self.passMeters { said.formUnion(["\(cue.ordinal)a", "\(cue.ordinal)n"]) }
        return (was == .offRoute ? [.backOnRoute] : []) + cueEvents() + arrival(fix)
    }

    private mutating func follow(_ fix: TripFix, elapsed: Double) -> [FollowEvent] {
        let found = index.matches(fix.spot, from: max(0, along - 30), to: along + reach(elapsed, fix))
        guard let best = pick(found, near: along) else { return [] }
        if best.offset > max(Self.strayMeters, 2 * fix.accuracy) {
            lastGood = fix.time
            return stray(fix, offset: best.offset)
        }
        strays = []
        settle(best, fix)
        if along < furthest - Self.strayMeters { return leave() }
        furthest = max(furthest, along)
        return cueEvents() + arrival(fix)
    }

    /// Require displacement as well as speed. Jitter at a light can look fast between individual fixes.
    private mutating func stray(_ fix: TripFix, offset: Double) -> [FollowEvent] {
        speedSamples = []
        arriving = 0
        if let previous = strays.last, offset < previous.offset - Self.passMeters ||
            fix.time.timeIntervalSince(previous.time) > Self.silence { strays = [] }
        strays.append((fix.time, offset, fix.spot))
        while strays.count > 1, fix.time.timeIntervalSince(strays[1].time) >= Self.strayFor { strays.removeFirst() }
        guard let first = strays.first else { return [] }
        let duration = fix.time.timeIntervalSince(first.time)
        guard duration >= Self.strayFor, fix.speed < 0 || fix.speed > Self.movingSpeed,
              fix.spot.meters(to: first.spot) > Self.movingSpeed * duration,
              offset >= first.offset - Self.passMeters else { return [] }
        return leave()
    }

    private mutating func leave() -> [FollowEvent] {
        phase = .offRoute
        strays = []
        joining = nil
        arriving = 0
        return [.offRoute]
    }

    /// Nearest match, unless another part of the line far along it is about as near: two decks, a hairpin or
    /// parallel streets. Then the one nearest where the rider was, or none at all when there's nowhere to start.
    private func pick(_ found: [RouteIndex.Match], near: Double?) -> RouteIndex.Match? {
        guard let best = found.first else { return nil }
        let rivals = found.filter { $0.offset <= best.offset + 8 && abs($0.along - best.along) > 40 }
        guard !rivals.isEmpty else { return best }
        guard let near else { return found.filter { $0.offset <= best.offset + 8 }.min { $0.along < $1.along } }
        return ([best] + rivals).min { abs($0.along - near) < abs($1.along - near) }
    }

    /// How far along the line the rider could plausibly have gone since the last good fix.
    private func reach(_ elapsed: Double, _ fix: TripFix) -> Double {
        30 + max(0, elapsed) * (walking ? 4 : 13) + fix.accuracy
    }

    private mutating func settle(_ match: RouteIndex.Match, _ fix: TripFix) {
        // Keep one anchor just outside the window for sparse fixes.
        while speedSamples.count > 1, fix.time.timeIntervalSince(speedSamples[1].time) >= 2 { speedSamples.removeFirst() }
        if let anchor = speedSamples.first {
            speed = max(0, match.along - anchor.along) / fix.time.timeIntervalSince(anchor.time)
        } else {
            speed = max(0, fix.speed)
        }
        speedSamples.append((fix.time, match.along))
        confident = match.offset <= max(Self.joinMeters, fix.accuracy)
        along = match.along
        self.fix = fix
        lastGood = fix.time
    }

    // MARK: Cues

    /// About twelve seconds out, within limits that suit a board or a walk. Then once more at the corner.
    private var approachMeters: Double { walking ? min(35, max(12, speed * 12)) : min(130, max(30, speed * 12)) }
    private var nowMeters: Double { walking ? 8 : min(44, max(15, speed * 4)) }

    private mutating func cueEvents() -> [FollowEvent] {
        guard guiding else { return [] }
        for cue in cues where cue.along <= along + Self.passMeters { said.formUnion(["\(cue.ordinal)a", "\(cue.ordinal)n"]) }
        guard let cue = next else { return [] }
        let distance = cue.along - along
        // Arrival has its own event, so the arrive cue is said once, on approach.
        if distance <= nowMeters, cue.turn != .arrive, said.insert("\(cue.ordinal)n").inserted {
            said.insert("\(cue.ordinal)a")
            return [.cue(cue, .now)]
        }
        if distance <= approachMeters, said.insert("\(cue.ordinal)a").inserted { return [.cue(cue, .approach)] }
        return []
    }

    /// Two good fixes on the last stretch, near the routed end.
    private mutating func arrival(_ fix: TripFix) -> [FollowEvent] {
        guard onFinalStretch(at: fix), remaining <= 20, fix.spot.meters(to: index.spot(at: index.length)) <= 25 else {
            arriving = 0
            return []
        }
        arriving += 1
        guard arriving >= 2 else { return [] }
        phase = .arrived
        return [.arrived]
    }

    // MARK: Building

    /// Each Apple step starts at its maneuver. Its first point is found on the line in order; a step that
    /// can't be placed makes no cue rather than a guessed one. The turn comes from the line's own bend there.
    static func cues(_ route: FrozenRoute, _ index: RouteIndex) -> [RouteCue] {
        var result: [RouteCue] = [], after = 0.0
        for (ordinal, step) in route.steps.enumerated() where ordinal > 0 && !step.instructions.isEmpty {
            guard let start = step.path.first,
                  let match = index.matches(start, from: after).filter({ $0.offset <= 15 }).min(by: { $0.along < $1.along }) else { continue }
            after = match.along
            let last = ordinal == route.steps.count - 1 && match.along >= index.length - 30
            result.append(RouteCue(ordinal: ordinal, along: match.along, turn: last ? .arrive : turn(index, at: match.along),
                                   text: step.instructions))
        }
        if result.last?.turn != .arrive {
            result.append(RouteCue(ordinal: route.steps.count, along: index.length, turn: .arrive, text: "Arrive"))
        }
        return result
    }

    static func turn(_ index: RouteIndex, at along: Double) -> RouteCue.Turn {
        let here = index.spot(at: along)
        let before = index.spot(at: max(0, along - 20)), after = index.spot(at: min(index.length, along + 20))
        guard before != here, after != here else { return .straight }
        var change = here.bearing(to: after) - before.bearing(to: here)
        if change > 180 { change -= 360 } else if change < -180 { change += 360 }
        switch abs(change) {
        case ..<20: return .straight
        case ..<45: return change > 0 ? .slightRight : .slightLeft
        case ..<135: return change > 0 ? .right : .left
        case ..<170: return change > 0 ? .sharpRight : .sharpLeft
        default: return .uTurn
        }
    }
}
}

extension ReplayRide {
    private struct OldMoment { let time: Double, spot: (Double, Double), along: Double?, moving: Bool, course: Double }

    private func oldMoments() -> [OldMoment] {
        let lines = parts.map { RouteIndex(Grid.path($0.points)) }
        func place(_ line: RouteIndex, _ distance: Double) -> (Double, Double) {
            let spot = line.spot(at: distance)
            return ((spot.lon - Grid.origin.lon) * 111_320 * cos(Grid.origin.lat * .pi / 180), (spot.lat - Grid.origin.lat) * 110_540)
        }
        var found: [OldMoment] = [], part = 0, done = 0.0, time = 0.0, hold = 0.0, waiting = stops
        while true {
            let line = lines[part], on = parts[part].along
            let before = place(line, max(0, done - 0.5)), after = place(line, min(line.length, done + 0.5))
            let course = (atan2(after.0 - before.0, after.1 - before.1) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
            found.append(OldMoment(time: time, spot: place(line, done), along: on.map { $0 + done }, moving: hold <= 0, course: course))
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
            found.append(OldMoment(time: time, spot: place(line, line.length), along: end.along.map { $0 + line.length }, moving: false, course: -1))
            time += 1
        }
        return found
    }

    /// `easy` says when the phone may use its cheaper accuracy: fixes are then half as rough again.
    func measureOld(seeds: Int = 12, easy: (OldEngine.RouteFollower) -> Bool = { _ in false }) -> ReplayResult {
        var result = ReplayResult(name: name)
        let ride = oldMoments(), route = frozen, cues = OldEngine.RouteFollower(route: route).cues
        let left = ride.first { $0.along == nil }?.time
        var passed: [Int: Double] = [:]
        for (a, b) in zip(ride, ride.dropFirst()) {
            guard let from = a.along, let to = b.along, to > from else { continue }
            for cue in cues where cue.along > from && cue.along <= to { passed[cue.ordinal] = a.time + (cue.along - from) / (to - from) }
        }
        for seed in 0..<seeds {
            result.runs += 1
            var noise = ReplayNoise(seed), follower = OldEngine.RouteFollower(route: route), relaxed = false
            var east = 0.0, north = 0.0, last = 0.0, notice: Double?, shown: (ordinal: Int, tens: Int)?
            var heard: [String: [(time: Double, moving: Bool)]] = [:]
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
                let course = moment.moving ? (moment.course + 5 * noise.normal() + 360).truncatingRemainder(dividingBy: 360) : -1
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
                let current = follower.currentCue(at: now), distance = follower.toNext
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
                if !any { result.silent += 1 }
            }
        }
        return result
    }
}

final class OldReplayTests: XCTestCase {
    func testMeasuresTheOldEngine() {
        for ride in ReplayRide.all { print("OLD " + ride.measureOld().row) }
    }
}
