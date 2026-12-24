import Foundation

/// Where the rider's own movement says they are: the last place that fitted the route, carried on by the phone's speed
/// and course. Tall buildings push a position sideways without changing either, so the two together tell a wrong
/// position from a wrong turn. In the route's local meters. Its error grows with distance, so it lapses.
struct RouteReckoning: Sendable {
    /// Past this the anchor is too old to say anything.
    static let lasts = 30.0
    /// A gap in fixes longer than this breaks the chain.
    static let longestStep = 3.0
    /// Slower than this, speed and course are noise and the rider is standing.
    static let standing = 0.7

    private(set) var place: SIMD2<Double>?
    /// Meters carried on since the anchor.
    private(set) var traveled = 0.0
    /// Of those, meters ridden across the line rather than along it.
    private(set) var across = 0.0
    private var since: Date?
    private var last: TripFix?

    func holds(at time: Date) -> Bool {
        guard place != nil, let since else { return false }
        return time.timeIntervalSince(since) <= Self.lasts
    }

    /// Carries the place on to this fix. Without a speed and course there is nothing to carry it with.
    mutating func move(to fix: TripFix) {
        defer { last = fix }
        guard let place, let last else { return }
        let step = fix.time.timeIntervalSince(last.time)
        guard fix.speed >= 0, fix.course >= 0 || fix.speed < Self.standing, step <= Self.longestStep else {
            self.place = nil
            return
        }
        let speed = last.speed >= 0 ? (fix.speed + last.speed) / 2 : fix.speed
        guard fix.course >= 0, max(speed, fix.speed) >= Self.standing else { return }
        let course = fix.course * .pi / 180
        self.place = place + SIMD2(sin(course), cos(course)) * (speed * step)
        traveled += speed * step
    }

    /// Starts again from a fix that sits on the line and agrees with the movement so far. A fix that jumped away from
    /// it doesn't become the new truth until the old anchor has lapsed.
    mutating func anchor(_ point: SIMD2<Double>, offset: Double, fix: TripFix, joining: Bool = false) {
        let lapsed = since.map { fix.time.timeIntervalSince($0) > Self.lasts } ?? true
        let agrees = place.map { ($0 - point).length <= max(8, 0.7 * fix.accuracy) } ?? true
        guard joining || lapsed || (offset <= Self.close(fix) && agrees) else { return }
        place = point
        since = fix.time
        traveled = 0
        across = 0
    }

    /// A fix this near the line sits on it.
    static func close(_ fix: TripFix) -> Double { max(8, 0.8 * fix.accuracy) }

    mutating func cross(_ meters: Double) { across += meters }

    /// The rider is on the line and rides along it: what looked like crossing it wasn't.
    mutating func straighten() { across = 0 }

    mutating func drop() { place = nil }
}

extension SIMD2<Double> {
    var length: Double { hypot(x, y) }
}
