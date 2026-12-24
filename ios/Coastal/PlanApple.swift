import Foundation
import os

// Apple Maps' transit time beside Coastal's own. MapKit gives apps only a transit ETA, never steps, so Apple's way is a one-tap handoff that Coastal can
// compare with but never guide, rank, recommend or learn from.

/// Apple's transit time for one plan.
enum AppleTime: Equatable, Sendable {
    /// Asked, with no answer yet. The row says "Checking Apple Maps…".
    case checking
    /// MapKit gave nothing. The row stays as "Transit in Apple Maps", tappable, without minutes.
    case failed
    /// Door to door, from the plan's leave time.
    case known(minutes: Double)

    var minutes: Double? { if case .known(let minutes) = self { minutes } else { nil } }
}

/// Coastal's best transit way and Apple's, side by side.
struct TransitPair: Equatable, Sendable {
    /// Which side arrives first, in whole minutes, or neither.
    enum Lead: Equatable, Sendable { case apple(Int), coast(Int), same }

    /// Minutes either side must be ahead by to be called Faster. Less is "About the same".
    static let margin = 3
    /// Apple's row when Coastal found no subway or bus way: outside NYC, an expired timetable, or nothing running.
    static let noCoastalTransit = "Coastal has no subway or bus trip here. Apple Maps may."

    /// Coastal's quickest timed transit option (`coastSide`).
    let coast: String
    /// Nil until Apple's time is known.
    let lead: Lead?

    /// How long after Apple's ask its answer still gives a verdict: past the 2-minute ask interval and
    /// one 30 s re-time, so it doesn't drop between asks. Only while Coastal keeps the run compared.
    static let sameLeave: TimeInterval = 150

    /// The Coastal way, and the run each of its rides takes, that Apple's answer was compared with. Another run drops
    /// the verdict until Apple answers again.
    struct Against: Equatable, Sendable {
        let option: String
        let runs: [String]

        init(_ option: TripOption) {
            self.option = option.id
            runs = option.rides.map { ride in
                if let run = ride.run { return "\(run.day.value)/\(run.match)" }
                // No timetable run: the line and the minute it boards.
                let boards = ride.departs ?? ride.timetableDeparts
                return ride.route + "@" + (boards.map { String(Int(($0.timeIntervalSince1970 / 60).rounded(.down))) } ?? "?")
            }
        }
    }

    /// The row Apple's way sits beside: Coastal's quickest transit way that has a run to catch, not its top-ranked one,
    /// which may be slower for fewer changes. Ties keep rank order. With none timed, the first transit way.
    static func coastSide(_ shown: [TripOption]) -> Int? {
        let transit = shown.indices.filter { shown[$0].kind == .transit }
        return transit.filter { shown[$0].running && !shown[$0].estimated }.min { shown[$0].minutes < shown[$1].minutes } ?? transit.first
    }

    /// Both sides in minutes from Apple's leave time, when they can be set against each other: both real and positive,
    /// Coastal's with a run to catch rather than an estimate, Apple's asked within `sameLeave`, and Coastal still on the
    /// way and runs Apple was compared with (`against`; nil before the first answer). Compared by arrival, so the
    /// verdict never contradicts the arrivals shown. An older answer still shows, with no verdict.
    static func comparable(coast: TripOption, apple: Double?, asked: Date?, against: Against?, now: Date) -> (coast: Double, apple: Double)? {
        guard let apple, apple > 0, coast.minutes > 0, !coast.estimated, !coast.unverified, let asked,
              abs(now.timeIntervalSince(asked)) <= sameLeave, against.map({ $0 == Against(coast) }) ?? true else { return nil }
        return (coast.minutes + now.timeIntervalSince(asked) / 60, apple)
    }

    /// Apple's row goes on top when it is faster.
    var appleFirst: Bool { if case .apple = lead { true } else { false } }

    /// Compared as shown, in whole minutes from the same leave time, so equal arrivals never differ.
    static func lead(coast: Double, apple: Double, margin: Int = margin) -> Lead {
        let ahead = Int(coast.rounded()) - Int(apple.rounded())
        if ahead >= margin { return .apple(ahead) }
        if -ahead >= margin { return .coast(-ahead) }
        return .same
    }
}

/// One request for Apple's transit arrival, as `AppleTransitCheck` answers it.
enum AppleTransitAnswer: Equatable, Sendable {
    case arrives(Date)
    /// Asked for the same places less than 2 minutes ago, or while Apple Maps is throttling Coastal. Keep what you have.
    case skipped
    case failed
}

/// When each pair of places last asked Apple for a transit time. Shared, so the Plan and a trip's pre-boarding check
/// together ask at most once per 2 minutes for the same places.
actor AppleTransitLimit {
    static let shared = AppleTransitLimit()
    static let interval: TimeInterval = 120
    private var asked: [String: Date] = [:]

    func clearForDeletion() { asked.removeAll() }

    /// Claims the pair's turn, or false when it was taken less than `interval` ago.
    func claim(_ key: String, at now: Date) -> Bool {
        if let last = asked[key], now >= last, now.timeIntervalSince(last) < Self.interval { return false }
        if asked.count > 100 { asked = asked.filter { now.timeIntervalSince($0.value) < Self.interval } }
        asked[key] = now
        return true
    }

    /// Claims the turn for Apple's transit time from `from` to `to`, each rounded to a cell about 150 m across. Plan's
    /// pair and a trip's re-check before boarding both claim here, so together they ask at most once per 2 minutes
    /// for the same places. A trip for later is another question, so each ten minutes of leave times has a turn of its own.
    func claim(from: Spot, to: Spot, leaving: Date? = nil, at now: Date) -> Bool {
        let later = leaving.flatMap { $0.timeIntervalSince(now) < Self.later ? nil : Int($0.timeIntervalSince1970 / 600) }
        return claim(Self.places(from, to) + (later.map { "@\($0)" } ?? ""), at: now)
    }
    /// A leave time sooner than this is as good as now.
    private static let later: TimeInterval = 300

    static let cellMeters = 150.0

    /// About 150 m on a side: latitude in fixed steps, longitude in steps as wide at that latitude.
    static func cell(_ spot: Spot) -> String {
        let row = (spot.lat * 111_320 / cellMeters).rounded(.down)
        let width = cellMeters / (111_320 * max(0.1, cos((row + 0.5) * cellMeters / 111_320 * .pi / 180)))
        return "\(Int(row)),\(Int((spot.lon / width).rounded(.down)))"
    }

    static func places(_ from: Spot, _ to: Spot) -> String { cell(from) + ">" + cell(to) }
}

/// Apple Maps' door-to-door transit arrival, for comparing with Coastal's. The Plan's pair uses it, and so can a guided
/// trip before boarding: `PlanModel.appleCheck` gives the planner's. Each pair of places (about 150 m cells)
/// is asked at most once per 2 minutes, never during the MapKit pause after Apple throttles (`MapsPause`), and never
/// awaited by anything that must show first.
struct AppleTransitCheck: Sendable {
    var routes: any RouteSource
    var maps: MapsPause
    var limit: AppleTransitLimit

    func arrival(from: Spot, to: Spot, leaving: Date, now: Date) async -> AppleTransitAnswer {
        guard maps.allows(at: now) else { return .skipped }
        guard await limit.claim(from: from, to: to, leaving: leaving, at: now) else { return .skipped }
        do {
            return .arrives(try await routes.transitArrival(from: from, to: to, leaving: leaving))
        } catch {
            if PlanFailure(error) == .busy { maps.throttled(at: now) }
            return .failed
        }
    }

    /// Whole minutes Apple saves over Coastal leaving at the same time, or nil when it saves fewer than `by`. For a
    /// trip's "Apple Maps now 6 min faster" prompt, with `by` 5.
    static func faster(coast: Double, apple: Double, by: Int) -> Int? {
        if case .apple(let minutes) = TransitPair.lead(coast: coast, apple: apple, margin: by) { minutes } else { nil }
    }
}

/// Retired on-device history. Nothing writes this file anymore. Try again on the next launch if protected.
enum LegacyTransitHistory {
    static let file = URL.applicationSupportDirectory.appending(path: "Plan/transitComparisons.json")

    /// Takes the other retired files with it: an early test version learned trip times by place and hour beside it.
    static func remove(_ url: URL) throws {
        let plan = url.deletingLastPathComponent()
        let traffic = plan.deletingLastPathComponent().appending(path: "Traffic/traffic.json")
        for file in [url, plan.appending(path: "corridors.json"), plan.appending(path: "corridors-pending.json"), traffic] {
            do { try FileManager.default.removeItem(at: file) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { continue }
        }
    }

    static func cleanUp(_ url: URL, defaults: UserDefaults) {
        let key = "plan.removedLegacyTransitHistory"
        guard !defaults.bool(forKey: key) else { return }
        do {
            try remove(url)
            defaults.set(true, forKey: key)
        } catch {
            Logger(subsystem: "Coastal", category: "Plan").error("Legacy file removal failed, code \((error as NSError).code).")
        }
    }
}
