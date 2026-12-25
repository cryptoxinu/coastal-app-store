import Foundation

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

/// `early` is said well ahead, `approach` in time to get ready and `now` at the turn.
enum CueStage: String, Codable, Sendable { case early, approach, now }

enum FollowEvent: Equatable, Sendable {
    case cue(RouteCue, CueStage)
    case offRoute, backOnRoute, uncertain, arrived
}

/// The route in local meters east and north of its first point, with distance along it at each vertex.
struct RouteIndex: Sendable {
    /// `heading` is the way the line runs there, in degrees from north.
    struct Match { let along: Double; let offset: Double; let heading: Double }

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

    func local(_ spot: Spot) -> SIMD2<Double> {
        SIMD2((spot.lon - origin.lon) * 111_320 * cos(origin.lat * .pi / 180), (spot.lat - origin.lat) * 110_540)
    }

    /// The nearest point of each segment between `low` and `high` meters along, nearest first.
    func matches(_ spot: Spot, from low: Double = 0, to high: Double = .infinity) -> [Match] {
        matches(local(spot), from: low, to: high)
    }

    func matches(_ p: SIMD2<Double>, from low: Double = 0, to high: Double = .infinity) -> [Match] {
        var found: [Match] = []
        for i in points.indices.dropLast() where cumulative[i + 1] >= low && cumulative[i] <= high {
            let a = points[i], b = points[i + 1], span = cumulative[i + 1] - cumulative[i]
            guard span > 0 else { continue }
            let d = b - a
            let t = min(1, max(0, ((p - a) * d).sum() / (span * span)))
            let along = min(high, max(low, cumulative[i] + t * span))
            let q = a + d * ((along - cumulative[i]) / span)
            found.append(Match(along: along, offset: hypot(p.x - q.x, p.y - q.y), heading: Self.heading(d)))
        }
        return found.sorted { $0.offset < $1.offset }
    }

    private static func heading(_ d: SIMD2<Double>) -> Double {
        (atan2(d.x, d.y) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// The way the line runs at `along`, in degrees from north.
    func heading(at along: Double) -> Double {
        guard let i = cumulative.indices.dropLast().last(where: { cumulative[$0] <= max(0, along) }) else { return 0 }
        return Self.heading(points[i + 1] - points[i])
    }

    func spot(_ point: SIMD2<Double>) -> Spot {
        Spot(lat: origin.lat + point.y / 110_540, lon: origin.lon + point.x / (111_320 * cos(origin.lat * .pi / 180)))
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
    /// Up to here a fix still backs up what the rider's speed and course say, for a while.
    static let roughAccuracy = 50.0
    /// Fixes older than this describe where the rider was, not where they are.
    static let oldest = 6.0
    /// No good fix for this long pauses turns, as in a tunnel or under a bridge deck.
    static let silence = 8.0
    /// Speed and course alone carry the turns this long after the last fix that fitted the route. Then they pause.
    static let reckonFor = 12.0
    /// Close enough to the line to join or rejoin it.
    static let joinMeters = 20.0
    /// Farther than this after a gap, or twice the fix's accuracy, is a stray (S22).
    static let strayMeters = 35.0
    /// How long strays must last to be off route: when speed and course agree the rider left, when only positions say
    /// so, and after a gap, when the first positions are often wrong. All while moving and not closing on the line, so
    /// a stop at a light never is.
    static let strayAgreed = 3.0
    static let strayAlone = 5.0
    static let strayAfterGap = 8.0
    /// And how far the rider must have gone meanwhile.
    static let strayTravel = 15.0
    /// Seconds between the first and last fix that put the rider far back along the line.
    static let farBackFor = 1.5
    /// Farther apart than this, two such fixes are two jumps.
    static let farBackGap = 3.0
    /// A position may slip back this far without meaning anything.
    static let wobble = 5.0
    /// A prompt with fewer seconds than this to the turn would end after it. The arrow alone shows it.
    static let leastLead = 1.8
    /// The arrow holds this long after a fix even when the corner is closer: fixes come a second apart, and without
    /// this turns would pause for a moment at every corner.
    static let beat = 1.5
    /// A prompt names the turn after its own only with this many seconds to go, so both are heard before the corner.
    static let leadForTwo = 4.0
    /// This far along a route, or one turn made on it, and the rider has taken it up. New routes often share a block or
    /// two of the rider's own way first, so it is a long way.
    static let takenUpAfter = 400.0

    let index: RouteIndex
    let cues: [RouteCue]
    let walking: Bool
    /// A route asked for on the way: the rider is moving, and may already be past its start.
    let rerouted: Bool
    private(set) var phase = Phase.acquiring
    /// The rider has been on this route, so `along` means something.
    private(set) var joined = false
    private(set) var along = 0.0
    /// The newest fix that matched, for the map's dot.
    private(set) var fix: TripFix?
    /// Meters per second along the line: the phone's own speed when it gives one, else from the last matches.
    private(set) var speed = 0.0
    /// The position is carried on by speed and course: enough for a turn, never for arriving.
    private(set) var reckoned = false
    /// The next turn is far and everything fits, so the phone can use less power on location.
    private(set) var easy = false
    private var speedSamples: [(time: Date, along: Double)] = []
    /// How unsure `along` is, in square meters.
    private var doubt = 0.0
    private var confident = false
    /// The last fix delivered, however rough.
    private(set) var lastTime: Date?
    private(set) var lastGood: Date?
    /// The last fix whose own position fitted the route.
    private var lastSolid: Date?
    /// Since when nothing has been out of place.
    private var steadySince: Date?
    private var reckoning = RouteReckoning()
    private var joining: (match: RouteIndex.Match, point: SIMD2<Double>)?
    private var strays: [(time: Date, offset: Double, point: SIMD2<Double>)] = []
    /// Fixes in a row that ride the other way along the line.
    private var turnedBack: [(time: Date, point: SIMD2<Double>)] = []
    /// The first and the last of the fixes that put the rider far back along the line.
    private var farBack: (first: Date, last: Date)?
    /// Before joining: the nearest the rider has been to the line.
    private var nearest: (time: Date, offset: Double)?
    private var arriving = 0
    private var said: Set<String> = []
    /// The last turn the rider went by, until a fix of its own shows they took it. Riding straight on looks the same
    /// for a few seconds, so nothing is said about the turn after it meanwhile.
    private var untaken: RouteCue?
    /// Fixes in a row that ride the way the route goes after `untaken`.
    private var agreeing = 0
    /// Where the rider last joined, and whether they made a turn since.
    private var joinedAt = 0.0
    private var tookTurn = false
    /// The second turn said with the last prompt, when it follows closely and wasn't said before.
    private(set) var also: RouteCue?
    /// Turns announced with the one before them.
    private(set) var paired: Set<Int> = []

    init(route: FrozenRoute, rerouted: Bool = false) {
        index = RouteIndex(route.path)
        walking = route.walking
        self.rerouted = rerouted
        cues = Self.cues(route, index)
    }

    var remaining: Double { max(0, index.length - along) }
    var progress: Double { index.length > 0 ? min(1, along / index.length) : 0 }
    var next: RouteCue? { phase == .arrived ? nil : cues.first { $0.along > along } }
    var toNext: Double? { next.map { $0.along - along } }
    /// Turn prompts and haptics are given only while matched.
    var guiding: Bool { phase == .following && confident && strays.isEmpty }
    /// The rider is riding this route, not just crossing it or sharing its first blocks.
    var takenUp: Bool { phase == .following && (tookTurn || along - joinedAt >= Self.takenUpAfter) }

    /// Meters to the next turn at `now`, carried on at the last speed since the fix.
    func toNext(at now: Date) -> Double? {
        guard let toNext, let fix else { return toNext }
        return max(0, toNext - speed * max(0, now.timeIntervalSince(fix.time)))
    }

    /// Count from the fix, never delivery. A lost connection can't keep an arrow past the corner by more than a beat.
    var cueExpiry: Date? {
        guard guiding, let fix, let toNext else { return nil }
        return fix.time + (speed > 0 ? min(Self.silence, max(Self.beat, toNext / speed)) : Self.silence)
    }

    func currentCue(at now: Date) -> RouteCue? {
        guard let cueExpiry, now < cueExpiry else { return nil }
        return next
    }

    /// Meters to `cue` while it is still the next turn on a route the rider follows, also when the newest fix was too
    /// rough to show it. For words that are due: they won't be given again.
    func ahead(_ cue: RouteCue, at now: Date) -> Double? {
        guard phase == .following, strays.isEmpty, next == cue, let fix, now.timeIntervalSince(fix.time) < Self.silence,
              let meters = toNext(at: now), meters > 0 else { return nil }
        return meters
    }

    /// A nearby destination only counts after the last maneuver and real progress on this leg.
    func onFinalStretch(at sample: TripFix) -> Bool {
        if phase == .arrived { return true }
        return guiding && !reckoned && fix?.time == sample.time && remaining <= TripMonitor.finalStretch &&
            along >= min(index.length / 2, TripMonitor.arriveMeters) &&
            !turnAhead
    }

    /// Whether a turn other than the arrival is still to come.
    var turnAhead: Bool { cues.contains { $0.turn != .arrive && $0.along > along } }

    // MARK: Fixes

    mutating func ingest(_ fix: TripFix, now: Date) -> [FollowEvent] {
        guard phase != .arrived else { return [] }
        let age = now.timeIntervalSince(fix.time)
        guard (-1...Self.oldest).contains(age), fix.time > lastTime ?? .distantPast else { return check(now: now) }
        if fix.time.timeIntervalSince(lastTime ?? .distantPast) >= Self.silence { arriving = 0 }
        lastTime = fix.time
        reckoning.move(to: fix)
        defer { easy = eases(at: fix.time) }
        guard (0...Self.worstAccuracy).contains(fix.accuracy) else {
            arriving = 0
            joining = nil
            if guiding, (0...Self.roughAccuracy).contains(fix.accuracy), canReckon(at: fix.time) { return reckon(fix, now: now) }
            unsettle(at: fix.time)
            strays = []
            return check(now: now)
        }
        let elapsed = lastGood.map { fix.time.timeIntervalSince($0) } ?? 0
        switch phase {
        case .acquiring, .offRoute, .uncertain: return join(fix, elapsed: elapsed, now: now)
        case .following: return follow(fix, elapsed: elapsed, now: now)
        case .arrived: return []
        }
    }

    /// Call when time passes without fixes. Says once that the line is uncertain. A prompt that falls due in a short
    /// gap is given on the last speed.
    mutating func check(now: Date) -> [FollowEvent] {
        guard phase == .following, let lastGood else { return [] }
        if now.timeIntervalSince(lastGood) < Self.silence {
            if let cueExpiry, now >= cueExpiry {
                confident = false
                return []
            }
            return cueEvents(at: now)
        }
        phase = .uncertain
        easy = false
        joining = nil
        strays = []
        turnedBack = []
        return [.uncertain]
    }

    /// Two consistent fixes near the line join it. After a gap the search stays near where the rider was.
    private mutating func join(_ fix: TripFix, elapsed: Double, now: Date) -> [FollowEvent] {
        let local = phase == .uncertain, point = index.local(fix.spot)
        let window = local ? (along - 50, along + reach(elapsed, fix)) : (0, index.length)
        let best = pick(index.matches(point, from: window.0, to: window.1), fix, near: local ? along : nil, spread: 60)
        guard let best, best.offset <= max(Self.joinMeters, fix.accuracy), !veers(fix, best, by: 60) else {
            joining = nil
            // After a gap the rider may be on a different street. Check against the whole line
            // before declaring a detour, without moving the last matched search window.
            guard let offset = index.matches(point).first?.offset else { return [] }
            if local, offset > max(Self.strayMeters, 2 * fix.accuracy) {
                return stray(fix, point, offset: offset, lasting: Self.strayAfterGap)
            }
            strays = []
            return missed(fix, point, offset: offset)
        }
        strays = []
        turnedBack = []
        // Two in a row, moving forward along the line, so one lucky fix near a crossing doesn't count, nor riding
        // across it.
        let ahead = joining.map { first in
            let gone = (point - first.point).length, forward = best.along - first.match.along
            return forward >= -Self.wobble && forward <= reach(elapsed, fix) &&
                (gone <= 8 || forward >= 0.3 * gone || (fix.course >= 0 && fix.speed > moving))
        } ?? false
        guard ahead else {
            speedSamples = [(fix.time, best.along)]
            joining = (best, point)
            return []
        }
        let was = phase
        joining = nil
        nearest = nil
        phase = .following
        joined = true
        self.fix = nil
        speed = max(0, fix.speed)
        doubt = fix.accuracy * fix.accuracy
        steadySince = fix.time
        settle(best, fix)
        joinedAt = along
        tookTurn = false
        untaken = nil
        farBack = nil
        reckoning.anchor(point, offset: best.offset, fix: fix, joining: true)
        // Back from a detour, a turn still ahead is given again, even one missed the first time.
        if was == .offRoute {
            for cue in cues where cue.along > along {
                said.subtract(["\(cue.ordinal)e", "\(cue.ordinal)a", "\(cue.ordinal)n"])
                paired.remove(cue.ordinal)
            }
        }
        // Turns behind the rider are passed, never spoken late.
        for cue in cues where cue.along <= along { pass(cue) }
        return (was == .offRoute ? [.backOnRoute] : []) + cueEvents(at: now) + arrival(fix)
    }

    /// Not on the line yet, and clearly riding away from it: past the start of a new route that turned back, or off in
    /// another direction from the start. Without this the rider would be told to head to the route for good.
    private mutating func missed(_ fix: TripFix, _ point: SIMD2<Double>, offset: Double) -> [FollowEvent] {
        guard phase != .offRoute, fix.speed < 0 || fix.speed > moving else { return [] }
        if offset <= Self.joinMeters {
            // On the line the other way.
            return goingBack(fix, point, after: rerouted ? 25 : 40) ? leave() : []
        }
        guard phase == .acquiring else { return [] }
        guard let nearest, offset >= nearest.offset else {
            self.nearest = (fix.time, offset)
            return []
        }
        guard offset - nearest.offset >= (rerouted ? 25 : 60), offset > Self.strayMeters,
              fix.time.timeIntervalSince(nearest.time) >= Self.strayAgreed else { return [] }
        return leave()
    }

    private mutating func follow(_ fix: TripFix, elapsed: Double, now: Date) -> [FollowEvent] {
        let since = self.fix.map { fix.time.timeIntervalSince($0.time) } ?? 0
        let point = index.local(fix.spot), low = max(0, along - 60), high = along + reach(max(elapsed, since), fix)
        let found = index.matches(point, from: low, to: high)
        guard let offset = found.first?.offset,
              let best = pick(found, fix, near: along + speed * since, spread: 15 + 5 * since) else { return [] }
        let limit = max(Self.joinMeters, 2 * fix.accuracy + 5), near = max(12, fix.accuracy)
        var left = offset > limit, agreed = false
        if reckoning.holds(at: fix.time), let place = reckoning.place, let own = index.matches(place, from: low, to: high).first?.offset {
            // The position jumped, but the rider's own movement never left the line: tall buildings, not a turn.
            if (left && own < max(10, 0.4 * offset)) || ((place - point).length > limit && own <= near) {
                strays = []
                if canReckon(at: fix.time) { return reckon(fix, now: now) }
                unsettle(at: fix.time)
                lastGood = fix.time
                return []
            }
            agreed = true
            let turned = veers(fix, best, by: 45)
            if turned, elapsed <= RouteReckoning.longestStep { reckoning.cross(fix.speed * elapsed) }
            // Once across to the next street, the course runs along the line again. How they got there still counts.
            let crossed = reckoning.across >= Self.strayTravel
            left = left || (offset > near && own > near && (turned || crossed || !strays.isEmpty))
        }
        if left {
            unsettle(at: fix.time)
            lastGood = fix.time
            return stray(fix, point, offset: offset, lasting: agreed ? Self.strayAgreed : Self.strayAlone,
                         growing: offset > limit ? -Self.wobble : 8)
        }
        strays = []
        let reversed = veers(fix, best, by: 120)
        if reversed || best.along < along - 12 {
            lastGood = fix.time
            // Far back along the line. One such fix can be a jump, so another has to agree a moment later.
            if best.along < along - Self.strayMeters {
                let first = farBack.flatMap { fix.time.timeIntervalSince($0.last) <= Self.farBackGap ? $0.first : nil } ?? fix.time
                farBack = (first, fix.time)
                if fix.time.timeIntervalSince(first) >= Self.farBackFor { return leave() }
            } else { farBack = nil }
            let back = goingBack(fix, point, after: Self.strayTravel)
            if turnedBack.count >= 3 { unsettle(at: fix.time) }
            return reversed && back ? leave() : []
        }
        turnedBack = []
        farBack = nil
        settle(best, fix)
        // Riding across the line, a fix that lands near it is no new start.
        if !veers(fix, best, by: 45) {
            // Some phones give a course seconds old, so a turn made right looks like riding across the line at first.
            if fix.course >= 0, fix.speed > moving, offset <= RouteReckoning.close(fix) { reckoning.straighten() }
            reckoning.anchor(point, offset: offset, fix: fix)
        }
        return cueEvents(at: now) + arrival(fix)
    }

    /// Fixes in a row the wrong way along the line, for 4 s and `meters`.
    private mutating func goingBack(_ fix: TripFix, _ point: SIMD2<Double>, after meters: Double) -> Bool {
        if let last = turnedBack.last, fix.time.timeIntervalSince(last.time) > 3 { turnedBack = [] }
        turnedBack.append((fix.time, point))
        let first = turnedBack[0]
        return fix.time.timeIntervalSince(first.time) >= 4 && (point - first.point).length >= meters
    }

    /// Require displacement as well as speed. Jitter at a light can look fast between individual fixes. `growing` is
    /// how much farther from the line the last must be than the first: one still close to the line has to be leaving it.
    private mutating func stray(_ fix: TripFix, _ point: SIMD2<Double>, offset: Double, lasting: Double,
                                growing: Double = -Self.wobble) -> [FollowEvent] {
        speedSamples = []
        arriving = 0
        if let previous = strays.last, offset < previous.offset - Self.wobble ||
            fix.time.timeIntervalSince(previous.time) > Self.silence { strays = [] }
        strays.append((fix.time, offset, point))
        while strays.count > 1, fix.time.timeIntervalSince(strays[1].time) >= (walking ? 25 : 12) { strays.removeFirst() }
        guard let first = strays.first else { return [] }
        let duration = fix.time.timeIntervalSince(first.time), slowest = walking ? 0.7 : 1.5
        guard duration >= lasting, fix.speed < 0 || fix.speed > slowest,
              (point - first.point).length >= max(Self.strayTravel, 1.5 * fix.accuracy, slowest * duration),
              offset >= first.offset + growing else { return [] }
        return leave()
    }

    private mutating func leave() -> [FollowEvent] {
        phase = .offRoute
        strays = []
        turnedBack = []
        farBack = nil
        joining = nil
        arriving = 0
        easy = false
        reckoning.drop()
        return [.offRoute]
    }

    // MARK: Matching

    /// Faster than this, a course says which way the rider goes.
    static let steering = 1.0
    private var moving: Double { walking ? 0.5 : Self.steering }

    private static func angle(_ a: Double, _ b: Double) -> Double {
        abs((a - b + 540).truncatingRemainder(dividingBy: 360) - 180)
    }

    /// Riding more than `degrees` off the way the line runs. A fix without a course can't say so.
    private func veers(_ fix: TripFix, _ match: RouteIndex.Match, by degrees: Double) -> Bool {
        fix.course >= 0 && fix.speed > moving && Self.angle(fix.course, match.heading) > degrees
    }

    /// `match` shows the rider past `cue` on the stretch after it. The course has to be nearer the new way than the old
    /// one, twice in a row where the two run so close that one fix can be wrong. Without that, the position has to be
    /// on the new way, and too far from the old one to be a rider who went straight on.
    private mutating func took(_ cue: RouteCue, _ match: RouteIndex.Match, _ fix: TripFix) -> Bool {
        let past = match.along - cue.along, bend = Self.angle(index.heading(at: cue.along - 10), match.heading)
        // A step that runs straight on can't be missed at a fork.
        let straight = bend < 10
        let within: Double = straight ? 45 : max(10, min(45, bend / 2))
        let steered = fix.course >= 0 && fix.speed > moving
        agreeing = steered && past >= 1 && !veers(fix, match, by: within) ? agreeing + 1 : 0
        let needed = straight || bend >= 60 ? 1 : 2
        if agreeing >= needed { return true }
        let apart = straight || bend >= 90 ? past : past * sin(bend * .pi / 180)
        return apart >= max(20, 3 * fix.accuracy) && match.offset <= apart / 3
    }

    /// The likeliest place on the line: near the fix, running the way the rider goes, and about as far along as their
    /// speed says. Two decks, a hairpin or an out and back differ in the last two only. With nowhere to start, the
    /// earliest of the places that fit about as well.
    private func pick(_ found: [RouteIndex.Match], _ fix: TripFix, near: Double?, spread: Double) -> RouteIndex.Match? {
        guard let nearest = found.first else { return nil }
        let blur = max(6, fix.accuracy / 1.5)
        func cost(_ match: RouteIndex.Match) -> Double {
            var cost = match.offset * match.offset / (2 * blur * blur)
            if fix.course >= 0, fix.speed > moving { cost += 3 * (1 - cos(Self.angle(fix.course, match.heading) * .pi / 180)) }
            if let near { cost += abs(match.along - near) / spread }
            return cost
        }
        let scored = found.map { (match: $0, cost: cost($0)) }
        guard let least = scored.min(by: { $0.cost < $1.cost }) else { return nil }
        guard near == nil else { return least.match }
        return scored.filter { $0.cost <= least.cost + 1 && $0.match.offset <= nearest.offset + 12 }.min { $0.match.along < $1.match.along }?.match
    }

    /// How far along the line the rider could plausibly have gone since the last good fix.
    private func reach(_ elapsed: Double, _ fix: TripFix) -> Double {
        30 + max(0, elapsed) * (walking ? 4 : 13) + fix.accuracy
    }

    private mutating func unsettle(at time: Date) {
        confident = false
        steadySince = time
    }

    /// Speed and course still carry the rider: soon after a fix that fitted, with no gap since.
    private func canReckon(at time: Date) -> Bool {
        guard reckoning.holds(at: time), let lastSolid, let lastGood else { return false }
        return time.timeIntervalSince(lastSolid) <= Self.reckonFor && time.timeIntervalSince(lastGood) <= RouteReckoning.longestStep
    }

    /// Follows the rider's own movement instead of a position that can't be right.
    private mutating func reckon(_ sample: TripFix, now: Date) -> [FollowEvent] {
        guard let place = reckoning.place, let fix else { return [] }
        let since = sample.time.timeIntervalSince(fix.time)
        let own = TripFix(spot: index.spot(place), accuracy: 12, time: sample.time, speed: sample.speed, course: sample.course)
        guard let best = pick(index.matches(place, from: max(0, along - 20), to: along + reach(since, sample)), own,
                              near: along + speed * since, spread: 20), best.offset <= max(15, 10 + 0.15 * reckoning.traveled) else {
            unsettle(at: sample.time)
            return []
        }
        settle(best, own, solid: false)
        steadySince = sample.time
        return cueEvents(at: now)
    }

    /// Moves along the line by speed, corrected by the match as much as the fix deserves. Never backwards: riding back
    /// is judged apart, and a distance that counts up again is only noise.
    private mutating func settle(_ match: RouteIndex.Match, _ fix: TripFix, solid: Bool = true) {
        // Keep one anchor just outside the window for sparse fixes.
        while speedSamples.count > 1, fix.time.timeIntervalSince(speedSamples[1].time) >= 2 { speedSamples.removeFirst() }
        if fix.speed >= 0 {
            let forward = fix.course >= 0 ? max(0, cos((fix.course - match.heading) * .pi / 180)) : 1
            let now = fix.speed < 0.5 ? 0 : fix.speed * forward
            speed = fix.speed < 0.5 ? 0 : self.fix == nil ? now : speed + 0.6 * (now - speed)
        } else if let anchor = speedSamples.first {
            speed = max(0, match.along - anchor.along) / fix.time.timeIntervalSince(anchor.time)
        }
        speedSamples.append((fix.time, match.along))
        let before = along
        if let last = self.fix {
            let step = fix.time.timeIntervalSince(last.time), ahead = along + speed * step
            doubt += speed > 0 ? pow(1 + 1.5 * step, 2) : 0.01
            let noise = pow(max(3, fix.accuracy / 1.5), 2)
            var trust = doubt / (doubt + noise)
            // Standing still, the position wanders and the rider doesn't.
            if speed == 0, fix.speed >= 0 { trust *= 0.15 }
            doubt *= 1 - trust
            along = min(index.length, max(along, ahead + trust * (match.along - ahead)))
        } else {
            along = match.along
        }
        if let passed = cues.last(where: { $0.turn != .arrive && $0.along > before && $0.along <= along }) {
            untaken = passed
            agreeing = 0
        }
        if solid {
            confident = true
            lastSolid = fix.time
            if let cue = untaken, took(cue, match, fix) {
                untaken = nil
                // A step that runs straight on is the rider's own way too.
                if cue.turn != .straight { tookTurn = true }
            }
        }
        reckoned = !solid
        self.fix = fix
        lastGood = fix.time
    }

    // MARK: Cues

    /// Seconds to the turn for each prompt, within distances that suit a board or a walk.
    private var earlyMeters: Double { walking ? 0 : min(320, speed * 30) }
    private var approachMeters: Double { walking ? min(35, max(15, speed * 18)) : min(130, max(25, speed * 12)) }
    private var nowMeters: Double { walking ? min(12, max(10, speed * 5)) : min(48, max(10, speed * 4)) }
    /// Slower than this the rider is standing or creeping. A prompt waits until they move.
    private var slowestPrompt: Double { walking ? 0.4 : 0.8 }

    /// The turn that comes so soon after `cue` that both are said together: "then turn right". Once said, it stays, even
    /// when the rider slows.
    func close(after cue: RouteCue) -> RouteCue? {
        guard let i = cues.firstIndex(of: cue), i + 1 < cues.count,
              paired.contains(cues[i + 1].ordinal) || cues[i + 1].along - cue.along <= max(walking ? 12 : 20, speed * 6) else { return nil }
        return cues[i + 1]
    }

    private mutating func pass(_ cue: RouteCue) { said.formUnion(["\(cue.ordinal)e", "\(cue.ordinal)a", "\(cue.ordinal)n"]) }

    /// The next prompt not given yet, and how far before its turn it is due. Half a second early, as fixes are a
    /// second apart.
    private func prompt(for cue: RouteCue, at distance: Double) -> (stage: CueStage, meters: Double)? {
        let half = speed / 2
        // Arrival has its own event, so the arrive cue is said once, on approach.
        let turn = cue.turn != .arrive && !said.contains("\(cue.ordinal)n")
        if turn, distance <= nowMeters + half { return (.now, nowMeters + half) }
        if !said.contains("\(cue.ordinal)a") {
            // An early prompt is worth it only well before the next one.
            if distance <= approachMeters + half { return (.approach, approachMeters + half) }
            if !said.contains("\(cue.ordinal)e"), distance >= approachMeters + speed * 10, earlyMeters > approachMeters + speed * 10 {
                return (.early, earlyMeters + half)
            }
            return (.approach, approachMeters + half)
        }
        return turn ? (stage: .now, meters: nowMeters + half) : nil
    }

    private mutating func cueEvents(at now: Date) -> [FollowEvent] {
        guard guiding else { return [] }
        for cue in cues where cue.along <= along { pass(cue) }
        guard untaken == nil, speed >= slowestPrompt, let cue = next, let distance = toNext(at: now),
              distance >= Self.leastLead * max(speed, fix?.speed ?? 0), let due = prompt(for: cue, at: distance),
              distance <= due.meters else { return [] }
        said.insert("\(cue.ordinal)e")
        if due.stage != .early { said.insert("\(cue.ordinal)a") }
        if due.stage == .now { said.insert("\(cue.ordinal)n") }
        also = nil
        if due.stage != .early, distance >= Self.leadForTwo * speed, let second = close(after: cue),
           !said.contains("\(second.ordinal)a") {
            said.formUnion(["\(second.ordinal)e", "\(second.ordinal)a"])
            paired.insert(second.ordinal)
            also = second
        }
        return [.cue(cue, due.stage)]
    }

    /// When the next prompt falls due at this speed if no fix comes first. Nil when the rider stands or nothing is left
    /// to say.
    var promptDue: Date? {
        guard guiding, untaken == nil, speed >= slowestPrompt, let fix, let cue = next, let toNext, let due = prompt(for: cue, at: toNext),
              toNext > due.meters else { return nil }
        // A hair late, so rounding can't leave it a hair short.
        return fix.time + (toNext - due.meters) / speed + 0.01
    }

    /// Fits well for 15 s and the next turn is 45 s off, or the rider stands well short of it. Best accuracy is back
    /// 30 s before the turn.
    private func eases(at time: Date) -> Bool {
        guard guiding, !reckoned, let steadySince, let toNext, time.timeIntervalSince(steadySince) >= 15 else { return false }
        return speed >= slowestPrompt ? toNext >= speed * (easy ? 30 : 45) : toNext >= (easy ? 60 : 100)
    }

    /// Two good fixes on the last stretch, near the routed end.
    private mutating func arrival(_ fix: TripFix) -> [FollowEvent] {
        guard onFinalStretch(at: fix), remaining <= 20,
              fix.spot.meters(to: index.spot(at: index.length)) <= min(40, 20 + max(5, fix.accuracy)) else {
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
        return agreeing(result, index)
    }

    /// How far on the turn a longer instruction ends with can be, such as the far end of a crosswalk.
    static let sameMoveMeters = 150.0

    /// A turn the words name and the arrow beside them never point different ways. One instruction can hold two moves:
    /// "Dismount, use the crosswalk and turn left onto Grand Ave" may start with a right to the crosswalk. When the very
    /// next cue is that left, the words belong there and each cue keeps one move. When the left has no cue, the words
    /// say the right first. Only a single move that bends the other way is taken for a jog, and there Apple's word decides.
    private static func agreeing(_ cues: [RouteCue], _ index: RouteIndex) -> [RouteCue] {
        var result = cues
        for place in cues.indices {
            let cue = result[place]
            guard cue.turn != .arrive, cue.turn != .uTurn, let said = TurnWords.side(in: cue.text), cue.turn.side != said else { continue }
            func with(_ turn: RouteCue.Turn, _ text: String) -> RouteCue {
                RouteCue(ordinal: cue.ordinal, along: cue.along, turn: turn, text: text)
            }
            let (first, second) = TurnWords.split(cue.text)
            // The line really goes the other way first, and doesn't only run straight on.
            let opposite = cue.turn.side != nil
            if place + 1 < result.count, case let next = result[place + 1], next.along - cue.along <= sameMoveMeters, next.turn.side == said {
                let unnamed = TurnWords.side(in: next.text) == nil
                if unnamed || TurnWords.sameStreet(cue.text, next.text)
                    || opposite && !bends(said, index, from: cue.along + 10, to: next.along - 25) {
                    result[place] = with(cue.turn, first ?? TurnWords.go(cue.turn))
                    if unnamed { result[place + 1] = RouteCue(ordinal: next.ordinal, along: next.along, turn: next.turn, text: second) }
                    continue
                }
            }
            if opposite, first != nil {
                result[place] = with(cue.turn, TurnWords.go(cue.turn) + ", " + cue.text.prefix(1).lowercased() + cue.text.dropFirst())
            } else {
                result[place] = with(said == .left ? .left : .right, cue.text)
            }
        }
        return result
    }

    /// Whether the line turns to that side anywhere between two points.
    private static func bends(_ side: TurnWords.Side, _ index: RouteIndex, from low: Double, to high: Double) -> Bool {
        low <= high && stride(from: low, through: high, by: 5).contains { turn(index, at: $0).side == side }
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
