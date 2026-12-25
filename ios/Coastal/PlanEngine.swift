import Foundation

struct TripPath: Equatable, Sendable {
    enum Style: Equatable, Sendable { case skate, walk, ride(String) }
    var spots: [Spot]
    let style: Style
    /// A ride drawn straight through its stops, because the timetable has no shape for it, or a walk with no
    /// walking route. The map dashes and labels it.
    var approximate = false
}

struct TripOption: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable { case skate, transit, apple, walk }
    let id: String
    let kind: Kind
    /// The route with average schedule times. `itinerary` has the current ones.
    let draft: Itinerary
    var paths: [TripPath] = []
    var notices: [String] = []
    var conditions = TripConditions()
    var earlyDescent = false
    var startingCharge: ChargeReading?

    func fullBatteryNotice(at start: Date, charge: ChargeReading? = nil) -> String? {
        guard skateMiles > 0, let reading = charge ?? startingCharge, reading.isCurrent(at: start),
              reading.date <= start + 5, reading.percent >= FullBatteryWarning.threshold else { return nil }
        return FullBatteryWarning.title + (earlyDescent ? ". This route goes downhill soon after the start." : "")
    }

    /// Why this street route, or that Apple had only a walking path. Shown on the card.
    var routeNote: String?
    /// Apple's total, for the option without steps.
    var fixedMinutes = 0.0
    /// When MapKit gave `fixedMinutes`. Apple's arrival is anchored here, never to a later clock (delta audit R1).
    var fixedAt: Date?
    /// Where Apple's trip starts, for the clock its arrival is told by.
    var fixedZone: TimeZone?

    // Filled in by `timed`.
    private(set) var itinerary: Itinerary
    private(set) var modes: [ModePlan] = []
    /// Nil when the battery level is unknown or the board stays off.
    private(set) var battery: ModePlan?
    /// The battery plan over a skate no street route confirmed. It can still rule the way out, but its distance is a
    /// guess, so nothing shows it as the arrival battery.
    private(set) var guessedBattery: ModePlan?
    private(set) var minutes = 0.0
    /// When `minutes` count from: when the rider sets off, or could. Nil before it is timed.
    private(set) var start: Date?
    /// Minutes to spare before the time to be there by. Below zero, it gets there too late. Nil when none was asked.
    private(set) var spare: Double?
    private(set) var running = true
    private(set) var alert: ServiceAlert?
    /// One per subway ride with an alert that changes it.
    private(set) var impacts: [ServiceImpact] = []
    /// Lines with no run the rider can take, by name, so the plan can search once more without them.
    private(set) var stopped: Set<String> = []
    /// Each skated leg's seconds, in order: the pace and the hill.
    private(set) var legs: [LegSeconds] = []
    /// When the rider is outside, skating or walking, as timed: the weather is judged over these, not the whole trip.
    private(set) var outside: [DateInterval] = []
    /// A ride has neither a live time nor a timetable run the re-timed trip still catches, so its times are an
    /// estimate and no exact arrival is claimed (delta audit R1).
    private(set) var estimated = false
    /// What changes with little time to spare are worth, in minutes: the chance of missing each train times the wait for
    /// the next one.
    private(set) var risk = 0.0

    /// The other skate route worth seeing: Apple's quickest when Coastal picked a different one, or the other route when
    /// Coastal picked the quickest.
    static let alternateSkate = "skate/alternate"

    init(id: String, kind: Kind, draft: Itinerary = Itinerary(steps: [], extraFares: 0), fixedMinutes: Double = 0) {
        self.id = id
        self.kind = kind
        self.draft = draft
        self.fixedMinutes = fixedMinutes
        itinerary = draft
        minutes = kind == .apple ? fixedMinutes : draft.minutes
    }

    /// A street stretch with no route from Apple Maps: its miles and minutes are a straight-line guess.
    var unverified: Bool { draft.moves.contains(where: \.unverified) }
    var unverifiedSkate: Bool { draft.moves.contains { $0.unverified && !$0.walking } }

    var rides: [TransitRide] { itinerary.rides }
    /// When it gets there.
    var arrives: Date? { start.map { $0 + minutes * 60 } }
    /// False only when it was to be there by a time and isn't.
    var inTime: Bool { spare.map { $0 >= 0 } ?? true }
    /// Minutes the trip takes out of the rider's day: to be there by a time, being early costs as much as being on the way.
    var span: Double { minutes + max(0, spare ?? 0) }
    /// This way, as timed, against the time to be there by.
    func due(_ deadline: Date) -> TripOption {
        var copy = self
        copy.spare = arrives.map { deadline.timeIntervalSince($0) / 60 }
        return copy
    }
    /// The clocks where it starts.
    var zone: TimeZone {
        switch draft.steps.first {
        case .move(let move)?: RegionPack.zone(at: move.from)
        case .ride(let ride)?: ride.zone
        case nil: fixedZone ?? .current
        }
    }
    var skateMiles: Double { draft.moves.reduce(0) { $0 + ($1.walking ? 0 : $1.miles) } }
    var walkMiles: Double { draft.moves.reduce(0) { $0 + ($1.walking ? $1.miles : 0) } }
    var skateMinutes: Double { itinerary.moves.reduce(0) { $0 + ($1.walking ? 0 : $1.minutes) } }
    var walkMinutes: Double { itinerary.moves.reduce(0) { $0 + ($1.walking ? $1.minutes : 0) } }
    /// The first ride leaves at a time from a live feed: a live departure, or live boarding with a scheduled arrival.
    var isLive: Bool { rides.first.map { $0.departs != nil && $0.source.confirmed } ?? false }
    /// Every ride's departure and arrival come from a live feed, so the arrival is live too.
    var liveArrival: Bool { !rides.isEmpty && rides.allSatisfy { $0.departs != nil && $0.source == .live } }
    /// False for Apple's transit card when MapKit gave no time. It is still offered, without minutes.
    var timeKnown: Bool { kind != .apple || fixedMinutes > 0 }
    var lines: String { rides.map(\.line).joined(separator: " → ") }
    /// The worst alert on the trip, for the card.
    var impact: ServiceImpact? { impacts.max { $0.kind < $1.kind } }

    /// What the skated legs run on. Walking legs and legs without street data are left out.
    var quality: RouteQuality? {
        var mix = RouteQuality.blend(draft.moves.compactMap { move in
            move.walking ? nil : move.quality.map { ($0, move.miles * $0.coverage) }
        })
        mix?.coverage = coverage
        return mix
    }

    /// Traffic beside the skated legs, from the same street data as `quality`.
    var roads: RoadSafety? {
        var mix = RoadSafety.blend(draft.moves.compactMap { move in
            move.walking ? nil : move.safety.map { ($0, move.miles * $0.coverage) }
        })
        mix?.coverage = trafficCoverage
        return mix
    }

    /// Skated miles on legs with street data. A leg whose street route failed keeps a straight-line guess with none.
    var coveredMiles: Double { draft.moves.reduce(0) { $0 + ($1.walking ? 0 : $1.miles * ($1.quality?.coverage ?? 0)) } }
    var trafficCoverage: Double {
        guard skateMiles > 0 else { return 0 }
        let miles = draft.moves.reduce(0.0) { $0 + ($1.walking ? 0 : $1.miles * ($1.safety?.coverage ?? 0)) }
        return min(1, miles / skateMiles)
    }
    /// The share of skated miles with street data, 0 to 1.
    var coverage: Double { skateMiles > 0 ? min(1, coveredMiles / skateMiles) : 0 }
    /// Under this coverage Coastal makes no claim about the whole route: no score, and no Smoothest.
    static let minimumCoverage = RoadSafety.minimumCoverage

    /// Road quality of the skated legs, from the miles that have street data. Nil when nothing is skated, when
    /// less than half of it has street data, or when there is none, as outside NYC.
    var road: RoadScore? {
        guard skateMiles > 0.05, let quality, coverage >= Self.minimumCoverage else { return nil }
        return RoadScore(quality, miles: coveredMiles, coverage: coverage)
    }

    var traffic: String? {
        guard skateMiles > 0 else { return nil }
        return roads?.description ?? "Traffic unknown."
    }

    /// When to set off for the first catchable departure, by the same rule as trip guidance. Nil once that is
    /// under a minute away, when the card says when the train leaves instead.
    func leaveBy(from now: Date) -> Date? {
        guard running, let first = TripTiming.firstRide(self), !first.ride.unserved else { return nil }
        let ride = first.ride
        guard ride.source.advisory == nil, ride.source == .scheduled || ride.source == .live || ride.source == .liveBoarding,
              let departs = ride.source == .scheduled ? ride.timetableDeparts : ride.departs else { return nil }
        let leave = TripTiming.leaveBy(departs, minutesToPlatform: first.minutes)
        return leave.timeIntervalSince(now) >= 60 ? leave : nil
    }

    /// Seconds to spare at a change under which a small delay loses the train, and how often a rider then does.
    static let tightChange = 75.0, missChance = 0.2

    /// Needs no network, so previews are instant. `now` is when the rider sets off, and `seen` the moment live times are
    /// read at, when that is earlier (`TripWhen.seen`).
    func timed(_ rider: PlanRider, mode: Int?, live: LiveTransit, at now: Date, seen: Date? = nil) -> TripOption {
        let seen = seen ?? now
        var result = self
        (result.start, result.spare) = (now, nil)
        func plans(_ conditions: TripConditions) -> [ModePlan] {
            guard skateMiles > 0, let charge = rider.charge, let energy = rider.energy else { return [] }
            return ModePlan.all(energy, miles: skateMiles, conditions: conditions, charge: charge.percent, reserve: rider.reserve, modes: rider.modes)
        }
        result.startingCharge = skateMiles > 0 ? rider.charge : nil
        result.modes = plans(result.conditions)
        result.battery = result.modes.first { $0.mode == mode } ?? ModePlan.pick(result.modes, current: rider.mode)
        let speed = result.battery?.mode ?? mode ?? rider.mode ?? 2
        result.guessedBattery = nil
        if unverifiedSkate {
            result.guessedBattery = result.battery
            result.battery = nil
            result.modes = []
        }
        guard kind != .apple else { return result }
        // Times every step in one ride mode: skate legs at its pace, then train and bus departures from there.
        func time(_ speed: Int) {
            var clock = now
            result.running = true
            result.estimated = false
            result.stopped = []
            result.legs = []
            result.outside = []
            result.itinerary.steps = draft.steps.map { step in
                switch step {
                case .move(var move):
                    if !move.inStation {
                        if move.walking {
                            move.minutes = move.miles / TransitOptions.walkingMPH * 60
                        } else {
                            let leg = rider.pace.seconds(miles: move.miles, quality: move.quality, timing: move.timing, mode: speed)
                            result.legs.append(leg)
                            move.minutes = leg.minutes
                        }
                        if move.minutes > 0 { result.outside.append(DateInterval(start: clock, duration: move.minutes * 60)) }
                    }
                    clock += (move.minutes + move.station) * 60
                    return .move(move)
                case .ride(var ride):
                    switch live.departure(for: ride, after: clock, now: seen) {
                    case .at(let next): ride.take(next, ready: clock)
                    case .notRunning:
                        result.running = false
                        result.stopped.insert(ride.line)
                    case .unknown:
                        ride.departs = nil
                        ride.source = .scheduled
                        ride.fetched = nil
                        ride.timetableDeparts = nil
                        // The router chose its run for its own guess at the rider's pace. Re-timed, check it again:
                        // still catchable, its wait is exact; missed or unknown, the times are an estimate and the
                        // search's run isn't named as if it still held.
                        if let departs = ride.scheduledDeparts, let arrives = ride.scheduledArrives,
                           departs >= clock + LiveTransit.margin {
                            ride.timetableDeparts = departs
                            ride.wait = departs.timeIntervalSince(clock) / 60
                            ride.minutes = arrives.timeIntervalSince(departs) / 60
                        } else {
                            ride.scheduledDeparts = nil
                            ride.scheduledArrives = nil
                            ride.wait = ride.scheduledWait
                            ride.minutes = ride.scheduled
                            result.estimated = true
                        }
                    }
                    clock += (ride.wait + ride.minutes) * 60
                    return .ride(ride)
                }
            }
            result.minutes = result.itinerary.minutes
        }
        time(speed)
        result.risk = result.itinerary.rides.dropFirst().reduce(0) { total, ride in
            guard ride.wait * 60 < LiveTransit.margin + Self.tightChange, let departs = ride.departs ?? ride.timetableDeparts else { return total }
            let next = live.runs(for: ride, after: departs, now: seen, limit: 1).first
            return total + Self.missChance * min(60, next.map { $0.departs.timeIntervalSince(departs) / 60 } ?? 60)
        }
        result.alert = live.alert(for: result.rides.filter { !$0.bus }.map(\.route))
        result.impacts = result.rides.compactMap { ride in
            live.impact(for: ride).map { impact in
                var impact = impact
                // Only a current feed shows the line running. A scheduled run proves nothing about an alert.
                impact.live = ride.source == .live
                return impact
            }
        }
        return result
    }
}

extension TransitRide {
    /// Takes one run: its times, calls and source. Only a live source fills `departs`; a scheduled run fills only the
    /// scheduled times, so it never reads as live. The wait counts from `ready`, when the rider reaches the stop.
    mutating func take(_ next: RideDeparture, ready: Date) {
        // Another line can get there first. Its own stop count applies, and the scheduled terminal doesn't.
        liveStops = next.route == route ? nil : next.calls.isEmpty ? stops : next.calls.count - 1
        let sameRun = next.run != nil && next.run == run
        route = next.route
        // Two runs of one line can end at different places: the step names the run taken.
        toward = next.toward
        departs = next.source == .scheduled ? nil : next.departs
        // A live run keeps the scheduled times only when it is the same run. Bus Time's arrival without onward calls
        // is the scheduled one.
        scheduledDeparts = next.source == .scheduled ? next.departs : sameRun ? scheduledDeparts : nil
        scheduledArrives = next.source == .scheduled || next.source == .liveBoarding ? next.arrives : (sameRun ? scheduledArrives : nil)
        // A timetable run found for the re-timed trip is catchable by construction, so it is named.
        timetableDeparts = next.source == .scheduled ? next.departs : nil
        if !next.calls.isEmpty { calls = next.calls }
        run = next.run
        unserved = false
        source = next.source
        fetched = next.fetched
        wait = next.departs.timeIntervalSince(ready) / 60
        minutes = next.arrives.timeIntervalSince(next.departs) / 60
    }
}

extension TripOption {
    /// This option with one step of its timed itinerary replaced, everything else as timed: a guided trip's ride takes
    /// the run the rider boards.
    func replacing(step index: Int, with step: TransitStep) -> TripOption {
        var copy = self
        copy.itinerary.steps[index] = step
        return copy
    }

    /// Each skated leg's prediction, for the trip's promise. Nil without a battery plan to name the mode.
    func predictions(scale: Double, setup: Setup?) -> [LegPrediction]? {
        guard let mode = battery?.mode, let setup else { return nil }
        let moves = itinerary.moves.filter { !$0.walking && !$0.inStation }
        guard moves.count == legs.count, !legs.isEmpty else { return nil }
        return zip(moves, legs).map { move, leg in
            LegPrediction(miles: move.miles, base: leg.base / max(scale, 0.01) + leg.hill, exposure: 0, predicted: leg.total,
                          mode: mode, setup: setup)
        }
    }
}

struct TripContext: Equatable, Sendable {
    var weather: RideWeather?
    var dark = false
}

/// Compares options in minutes. Every penalty is a project choice.
enum TripScore {
    /// Minutes of walking that cost nothing but their time, and what each one after them adds.
    static let easyWalk = 10.0, walkWeight = 0.3

    /// In rain, favor short connections over boarding a train with a long skate at either end.
    static let shortSkate = 3.0

    /// What an option's cost is made of, so the card can say why it lost.
    enum Cause: Hashable, Sendable {
        case ice, rain(Date), wet, batteryShort, batteryTight, busyRoads, dark, rough, changes, longWalk, tightChange, service(String)

        /// Rain at another hour, or an alert on another line, is still the same kind of cost.
        fileprivate var family: String {
            switch self {
            case .rain: "rain"
            case .service: "service"
            default: "\(self)"
            }
        }
    }

    struct Verdict: Equatable, Sendable {
        /// Nil when the option is ruled out.
        var cost: Double?
        var blocker: Cause?
        var penalties: [Cause: Double] = [:]

        fileprivate mutating func add(_ cause: Cause?, _ minutes: Double) {
            cost = cost.map { $0 + minutes }
            if let cause, minutes > 0 { penalties[cause, default: 0] += minutes }
        }

        /// What costs this option most against `other`: what rules it out, or the penalty that grows most.
        func worse(than other: Verdict) -> Cause? {
            if let blocker { return blocker }
            func total(_ family: String, _ verdict: Verdict) -> Double {
                verdict.penalties.filter { $0.key.family == family }.reduce(0) { $0 + $1.value }
            }
            let growth: [(cause: Cause, minutes: Double)] = penalties.keys.map { ($0, total($0.family, self) - total($0.family, other)) }
            return growth.filter { $0.minutes > 0 }
                .max { a, b in a.minutes == b.minutes ? a.cause.family > b.cause.family : a.minutes < b.minutes }?.cause
        }
    }

    /// Apple's transit card is never judged: it has no steps for Coastal to guide, so it is never ranked, Recommended or
    /// Fastest, and its time never feeds a score (S21 §3.7.1 item 3).
    static func judge(_ option: TripOption, _ context: TripContext) -> Verdict {
        guard option.running, option.kind != .apple else { return Verdict() }
        var verdict = Verdict(cost: option.span)
        let skating = option.skateMinutes
        if option.skateMiles > 0 {
            if context.weather?.road == .ice { return Verdict(blocker: .ice) }
            let battery = option.battery ?? option.guessedBattery
            switch battery?.oneWay.reach {
            case .short: return Verdict(blocker: .batteryShort)
            case .tight: verdict.add(.batteryTight, 12)
            default: break
            }
            if battery?.oneWay.reach == .ok, battery?.roundTrip.reach == .short { verdict.add(.batteryTight, 3) }
            switch context.weather?.road {
            case .rain(let date): verdict.add(.rain(date), (skating > shortSkate ? 20 : 10) + skating * 2)
            case .wet: verdict.add(.wet, 4 + skating * 0.5)
            default: break
            }
            // Traffic beside the board, worse without a lane. Street data, not crash risk.
            if let roads = option.roads { verdict.add(.busyRoads, skating * busyWeight(roads) * option.trafficCoverage) }
            if let quality = option.quality { verdict.add(.rough, skating * quality.rough * option.coverage) }
            verdict.add(nil, skating * unknownWeight(surface: option.coverage, traffic: option.trafficCoverage))
            // At night, traffic matters more. Without street data every stretch counts a little.
            if context.dark { verdict.add(.dark, skating * (option.roads.map { 0.2 * $0.busy } ?? 0.1)) }
        }
        if case .rain(let date) = context.weather?.road { verdict.add(.rain(date), option.walkMiles * 8) }
        // A few blocks are nothing. After ten minutes, each more is worth waiting or changing a little to avoid.
        verdict.add(.longWalk, max(0, option.walkMinutes - easyWalk) * walkWeight)
        if !option.rides.isEmpty {
            // A missed connection costs more than the average wait suggests.
            verdict.add(nil, 2)
            verdict.add(.changes, Double(option.rides.count - 1) * 3 + Double(option.draft.extraFares) * 3)
            verdict.add(.tightChange, option.risk)
            for impact in option.impacts { verdict.add(.service(impact.label), cost(impact)) }
        }
        return verdict
    }

    static func cost(_ option: TripOption, _ context: TripContext) -> Double? { judge(option, context).cost }

    /// Minutes added per skated minute for traffic without a lane and rough surface. Used to pick a skate leg's street route.
    static func streetWeight(_ quality: RouteQuality?, _ roads: RoadSafety?) -> Double {
        let surface = quality?.coverage ?? 0, traffic = roads?.coverage ?? 0
        return (roads.map(busyWeight) ?? 0) * traffic + (quality?.rough ?? 0) * surface
            + unknownWeight(surface: surface, traffic: traffic)
    }

    /// Missing evidence must not win a tie with a known smooth, separated route.
    private static func unknownWeight(surface: Double, traffic: Double) -> Double {
        0.05 * (1 - surface) + 0.10 * (1 - traffic)
    }

    static func busyWeight(_ roads: RoadSafety) -> Double { 0.3 * roads.busyNoLane + 0.1 * roads.busyLane }

    /// A live train means the line runs, whatever the alert says, so only some doubt is left.
    static func cost(_ impact: ServiceImpact) -> Double {
        switch impact.kind {
        case .suspended: impact.live ? 3 : 30
        case .slow, .fewer: impact.live ? 2 : 6
        case .changed: 3
        }
    }

    static func ranked(_ options: [TripOption], _ context: TripContext) -> [TripOption] { ranked(options) { _ in context } }

    /// The kind of transit way: all bus, all subway, or both, each with or without skating.
    static func family(_ option: TripOption) -> String {
        let vehicles = option.rides.allSatisfy(\.bus) ? "bus" : option.rides.allSatisfy { !$0.bus } ? "subway" : "transit"
        return option.skateMiles > 0 ? "skate+" + vehicles : vehicles
    }

    /// Whether `a` leaves a rider no reason to take `b`: it arrives no later and sets off no sooner, with no more rides,
    /// fares, skating or walking, and is clearly better in one of them.
    static func beats(_ a: TripOption, _ b: TripOption) -> Bool {
        guard a.id != b.id, a.kind == .transit, b.kind == .transit, a.running else { return false }
        guard b.running else { return true }
        func waits(_ option: TripOption) -> Double { option.rides.first?.wait ?? 0 }
        let slack = 0.05
        return a.span <= b.span + 0.01 && waits(a) >= waits(b) - 1 && a.rides.count <= b.rides.count
            && a.draft.extraFares <= b.draft.extraFares && a.skateMiles <= b.skateMiles + slack && a.walkMiles <= b.walkMiles + slack
            && (a.span <= b.span - 3 || a.rides.count < b.rides.count || a.skateMiles + a.walkMiles <= b.skateMiles + b.walkMiles - 0.25)
    }

    /// Whether two ways take the very same trains and buses and ask about the same of the rider, so only the stops at the
    /// ends differ.
    static func repeats(_ a: TripOption, _ b: TripOption) -> Bool {
        guard a.rides.count == b.rides.count, abs(a.skateMiles - b.skateMiles) < 0.5 else { return false }
        return zip(a.rides, b.rides).allSatisfy { x, y in
            if let run = x.run, let other = y.run { return run == other }
            return x.line == y.line && x.from.id == y.from.id && x.to.id == y.to.id
        }
    }

    /// Skating all the way arrives about as soon, and this way skates half of it anyway.
    static func pointless(_ option: TripOption, beside skate: TripOption?) -> Bool {
        guard let skate, option.kind == .transit else { return false }
        return option.skateMiles >= skate.skateMiles / 2 && skate.span <= option.span + 2
    }

    /// The transit ways worth a row, in rank order: none another beats, none twice, none that only adds a bus to a skate.
    /// One always stays.
    private static func worthwhile(_ ranked: [TripOption], keeping pinned: Set<String> = []) -> [TripOption] {
        let skate = ranked.first { $0.kind == .skate }, every = ranked.filter { $0.kind == .transit }
        let useful = every.filter { pinned.contains($0.id) || !pointless($0, beside: skate) }
        let transit = useful.isEmpty ? Array(every.prefix(1)) : useful
        var kept: [TripOption] = []
        for (index, option) in transit.enumerated() {
            let better = transit[..<index]
            if index > 0, !pinned.contains(option.id),
               better.contains(where: { beats($0, option) }) || kept.contains(where: { repeats($0, option) }) { continue }
            kept.append(option)
        }
        return kept
    }

    /// The first `count` of `ranked`, keeping the best of each family of transit way first, in rank order. Ways another
    /// beats come last: they fill the room left, in case a delay makes one worth showing.
    static func shortlist(_ ranked: [TripOption], count: Int) -> [TripOption] {
        let worth = Set(worthwhile(ranked).map(\.id))
        let order = ranked.filter { $0.kind != .transit || worth.contains($0.id) } + ranked.filter { $0.kind == .transit && !worth.contains($0.id) }
        var families: Set<String> = [], kept: Set<String> = []
        for option in order where families.insert(option.kind == .transit ? family(option) : "\(option.kind)").inserted { kept.insert(option.id) }
        let reserved = order.filter { kept.contains($0.id) }.prefix(count)
        var chosen = Set(reserved.map(\.id))
        for option in order where chosen.count < count { chosen.insert(option.id) }
        return ranked.filter { chosen.contains($0.id) }
    }

    /// Transit ways shown at once.
    static let transitWays = 6
    /// With fewer kinds of line than this, slower ones fill in: a rider may still prefer them.
    static let enoughLines = 4

    /// Live times can turn two options into the same trains. Show the better one. Every skate, walk and Apple option
    /// stays, with up to `transitWays` by train and bus, even when skating is quicker: the recommended and fastest ones,
    /// the best of each family, then the best on each set of lines, then the next best. A way another beats on everything
    /// shows only when few lines do, and never when it adds a change. One on the same trains that asks the same of the
    /// rider is left out. A change at another station is another way.
    static func distinct(_ ranked: [TripOption], keeping pinned: Set<String>) -> [TripOption] {
        func stops(_ option: TripOption) -> String { option.rides.map { "\($0.line)@\($0.from.id)>\($0.to.id)" }.joined(separator: "/") }
        let worth = worthwhile(ranked, keeping: pinned)
        let skated = Dictionary(worth.filter { $0.skateMiles > 0 }.map { (stops($0), $0.minutes) }, uniquingKeysWith: min)
        // Walking to the very trains that skating reaches as soon is the same line on screen twice.
        let transit = worth.filter { $0.skateMiles > 0 || pinned.contains($0.id) || $0.minutes < skated[stops($0)] ?? .infinity }
        var kept = pinned.intersection(transit.map(\.id)), families: Set<String> = [], seen: Set<String> = []
        for option in transit where families.insert(family(option)).inserted { kept.insert(option.id) }
        // Far slower than the quickest, a way only pads the list.
        let longest = transit.filter(\.running).map(\.minutes).min().map { $0 * 1.6 + 10 } ?? .infinity
        let unique = transit.filter { option in
            return (seen.insert(family(option) + stops(option)).inserted && option.minutes <= longest) || kept.contains(option.id)
        }
        func lines(_ option: TripOption) -> [String] { option.rides.map(\.line) }
        var shown = unique.filter { kept.contains($0.id) }
        for option in unique where shown.count < transitWays && !shown.contains(where: { lines($0) == lines(option) }) { shown.append(option) }
        let changes = worth.filter { $0.kind == .transit }.map(\.rides.count).min() ?? 0, skate = ranked.first { $0.kind == .skate }
        let slower = ranked.filter { option in
            option.kind == .transit && option.running && option.rides.count <= changes && option.minutes <= longest && !pointless(option, beside: skate)
        }
        for option in slower where shown.count < enoughLines && !shown.contains(where: { lines($0) == lines(option) }) { shown.append(option) }
        for option in unique where shown.count < transitWays && !shown.contains(where: { $0.id == option.id }) { shown.append(option) }
        let ids = Set(shown.map(\.id))
        return ranked.filter { $0.kind != .transit || ids.contains($0.id) }
    }

    /// Each option judged with its own weather.
    static func ranked(_ options: [TripOption], _ context: (TripOption) -> TripContext) -> [TripOption] {
        var scored: [(option: TripOption, cost: Double)] = []
        for option in options {
            if let cost = cost(option, context(option)) { scored.append((option, cost)) }
        }
        // Road quality is a mild weight, at most half a minute, so it settles near-ties without hiding a faster option.
        // Without skating there's no rough surface, so no road score costs nothing.
        func ranking(_ item: (option: TripOption, cost: Double)) -> Double { item.cost + roadWeight(item.option) }
        scored.sort { a, b in ranking(a) == ranking(b) ? a.option.id < b.option.id : ranking(a) < ranking(b) }
        return scored.map(\.option)
    }

    /// Up to half a minute for the roughest route, nothing for a perfect one or one without skating.
    static func roadWeight(_ option: TripOption) -> Double { 0.5 * (1 - Double(option.road?.value ?? (option.skateMiles > 0 ? 50 : 100)) / 100) }

    static func smoothest(_ options: [TripOption], _ context: TripContext) -> String? { smoothest(options) { _ in context } }

    /// The option with clearly the best road quality among those the rider can take.
    static func smoothest(_ options: [TripOption], _ context: (TripOption) -> TripContext) -> String? {
        let scored = options.filter { cost($0, context($0)) != nil }
            .compactMap { option in option.road.map { (option.id, $0.value) } }.sorted { $0.1 > $1.1 }
        guard scored.count > 1, scored[0].1 >= 70, scored[0].1 - scored[1].1 >= 5 else { return nil }
        return scored[0].0
    }

    /// A walk this short isn't worth the board: under 12 minutes, and within 8 of the quickest skate.
    static func isShortWalk(_ option: TripOption, among options: [TripOption]) -> Bool {
        guard option.kind == .walk, option.running, option.minutes <= 12 else { return false }
        let skate = options.filter { $0.kind == .skate && $0.running }.map(\.minutes).min()
        return skate.map { option.minutes - $0 <= 8 } ?? true
    }

    /// "Subway" in "Subway recommended."
    static func mode(_ option: TripOption) -> String {
        switch option.kind {
        case .skate: return "Skating"
        case .walk: return "Walking"
        case .apple: return "Transit"
        case .transit:
            if option.rides.allSatisfy({ !$0.bus }) { return "Subway" }
            return option.rides.allSatisfy(\.bus) ? "Bus" : "Transit"
        }
    }

    /// The cause in a sentence: "1 min faster, but rain from 3 PM."
    static func phrase(_ cause: Cause, _ option: TripOption, now: Date) -> String {
        switch cause {
        case .ice: return "icy streets. Don’t skate"
        case .rain(let date): return "rain " + RideWeather.when(date, now: now, in: option.zone)
        case .wet: return "streets are wet"
        case .batteryShort: return "not enough battery"
        case .batteryTight: return "battery is tight"
        case .busyRoads:
            let bare = (option.roads?.busyNoLane ?? 0) * option.trafficCoverage
            return bare >= 0.5 ? "mostly busy roads without bike lanes" : bare >= 0.25 ? "some busy roads without bike lanes" : "busy roads"
        case .dark: return option.roads == nil ? "dark streets" : "dark busy streets"
        case .rough: return "rough pavement"
        case .changes:
            let changes = option.rides.count - 1
            return changes > 0 ? "\(changes) change\(changes == 1 ? "" : "s")" : "\(option.draft.extraFares + 1) fares"
        case .longWalk: return "a longer walk"
        case .tightChange: return "a tight change"
        case .service(let label): return label
        }
    }

    /// One line for an option that isn't the recommended one: why it lost, or how much slower it is. Nil when the
    /// card already says it all: the Fastest tag with nothing against it, or a skate route whose route note
    /// compares it with the other skate route. Those keep only what rules them out.
    static func note(_ option: TripOption, _ verdict: Verdict, best: TripOption, _ winner: Verdict, fastest: Bool, now: Date) -> String? {
        if verdict.blocker == .batteryShort { return "Not enough battery for this." }
        guard option.timeKnown else { return nil }
        if option.kind == .skate, let route = option.routeNote, route != TripPlanner.walkingPath {
            return verdict.blocker == .ice ? "Icy streets. Don’t skate." : nil
        }
        // The tag says Fastest, so the line gives only the cause.
        if fastest { return verdict.worse(than: winner).map { sentence(phrase($0, option, now: now)) } }
        let faster = Int(best.span.rounded()) - Int(option.span.rounded())
        if faster > 0 {
            let lead = "\(faster) min faster"
            return verdict.worse(than: winner).map { "\(lead), but \(phrase($0, option, now: now))." } ?? "\(lead)."
        }
        if verdict.blocker == .ice { return "Icy streets. Don’t skate." }
        if let impact = option.impact, impact.kind == .suspended { return "\(impact.label). Check service." }
        return faster < 0 ? "\(-faster) min slower." : "Same time."
    }

    /// "mostly busy roads" as a line of its own: "Mostly busy roads."
    private static func sentence(_ phrase: String) -> String { phrase.prefix(1).uppercased() + phrase.dropFirst() + "." }

    /// What each of two skate routes is, in minutes against the other one as timed: "2 min longer · protected lanes
    /// most of the way" and "2 min quicker · busy roads". Never "faster route" or "busier route", whose
    /// comparison isn't named. Without street data on both routes there is nothing to say about their streets,
    /// so neither gets a note.
    static func routes(calm: TripOption, busy: TripOption, now: Date) -> (calm: String?, busy: String?) {
        guard calm.trafficCoverage >= TripOption.minimumCoverage, busy.trafficCoverage >= TripOption.minimumCoverage
        else { return (nil, nil) }
        func description(_ way: TripOption) -> String {
            guard let roads = way.roads else { return "" }
            if roads.separated * way.trafficCoverage >= 0.5 { return "protected lanes most of the way" }
            if roads.busy > 0 { return phrase(.busyRoads, way, now: now) }
            if roads.separated > 0 { return "some protected lanes" }
            return "mixed streets"
        }
        let gain = description(calm), cost = description(busy)
        let extra = Int(calm.minutes.rounded()) - Int(busy.minutes.rounded())
        if extra == 0 { return ("Same time · " + gain, "Same time · " + cost) }
        let longer = "\(abs(extra)) min longer · ", quicker = "\(abs(extra)) min quicker · "
        return extra > 0 ? (longer + gain, quicker + cost) : (quicker + gain, longer + cost)
    }

    /// Why the recommended option beats the fastest one. Nil when nothing but time separates them.
    static func headline(_ best: TripOption, _ winner: Verdict, fastest: TripOption, _ verdict: Verdict, now: Date) -> String? {
        guard let cause = verdict.worse(than: winner) else { return nil }
        let extra = Int(best.span.rounded()) - Int(fastest.span.rounded())
        let recommended = "\(mode(best)) recommended."
        switch cause {
        case .rain(let date): return "Rain \(RideWeather.when(date, now: now, in: best.zone)). " + recommended
        case .ice: return "Icy streets. " + recommended
        case .wet: return "Wet streets. " + recommended
        case .batteryShort, .batteryTight:
            let advice = best.rides.first.map { "Take the \($0.line)." } ?? recommended
            if fastest.kind == .skate {
                if cause == .batteryShort { return "Not enough battery to skate all the way. " + advice }
                if fastest.battery?.oneWay.reach == .ok { return "Skating both ways would run below reserve. " + advice }
                return "Skating all the way would be tight on battery. " + advice
            }
            return "The faster way is tight on battery. " + advice
        case .busyRoads:
            func busyMiles(_ way: TripOption) -> Double { way.skateMiles * (way.roads?.busy ?? 0) * way.trafficCoverage }
            guard busyMiles(best) < busyMiles(fastest), best.skateMiles == 0 || best.trafficCoverage >= TripOption.minimumCoverage else {
                return "Busy roads on the faster route. " + recommended
            }
            return "Less riding on busy roads for \(extra) more min."
        case .dark: return "After dark. " + recommended
        case .rough: return "Smoother streets for \(extra) more min."
        case .changes: return "Fewer changes for \(extra) more min."
        case .longWalk: return "Less walking for \(extra) more min."
        case .tightChange: return "An easier change for \(extra) more min."
        case .service(let label): return "\(label). " + recommended
        }
    }

    /// Says when skating replaces a change of trains, and what it saves.
    static func shortcut(_ option: TripOption, among others: [TripOption]) -> String? {
        guard option.kind == .transit, option.skateMiles > 0, let first = option.rides.first else { return nil }
        // Compare with the usual way: the same first line, then a change to another one.
        let usual = others.filter { other in
            other.running && other.rides.count > option.rides.count && other.draft.extraFares == 0
                && other.rides.first?.line == first.line && other.rides.first?.from == first.from
        }.min { $0.minutes < $1.minutes }
        if let usual {
            let saved = Int(usual.minutes - option.minutes)
            let skipped = usual.rides[option.rides.count].line
            guard saved >= 2, let last = option.rides.last else { return nil }
            return "Skip the \(skipped). Skate from \(last.to.name) and save \(saved) min."
        }
        guard let hop = option.itinerary.moves.dropFirst().dropLast().first(where: { !$0.inStation && !$0.walking && $0.miles >= 0.15 }) else { return nil }
        let direct = others.filter { $0.running && $0.id != option.id && $0.kind == .transit && $0.draft.extraFares == 0 }.map(\.minutes).min()
        guard let direct, direct - option.minutes >= 2 else { return nil }
        return "Skate between trains to \(hop.toward). Saves \(Int(direct - option.minutes)) min."
    }

    static func reason(_ best: TripOption, among options: [TripOption], _ context: TripContext) -> String {
        reason(best, among: options) { _ in context }
    }

    static func reason(_ best: TripOption, among options: [TripOption], _ context: (TripOption) -> TripContext) -> String {
        let skate = options.first { $0.kind == .skate && $0.id != TripOption.alternateSkate }
        guard best.kind != .skate else {
            switch context(best).weather?.road {
            case .rain: return "Rain on the way. Skating is still quickest."
            case .wet: return "Streets are wet. Take it slow."
            default: break
            }
            if best.battery?.oneWay.reach == .tight { return "Battery is tight." }
            // Coastal's own ways only: Apple's time is shown beside Coastal's transit, never argued with.
            if let other = options.filter({ $0.kind != .skate && $0.kind != .apple && $0.running }).min(by: { $0.minutes < $1.minutes }),
               other.minutes - best.minutes >= 2 {
                let mode = other.kind == .walk ? "walking" : "transit"
                return "\(Int(other.minutes - best.minutes)) min faster than \(mode)."
            }
            guard (best.quality?.lanes ?? 0) * best.coverage >= 0.5 else { return "Best balance of time and effort." }
            return "\(Int((best.quality?.lanes ?? 0) * best.coverage * 100))% bike lanes."
        }
        // The weather the skate would have met.
        let road = context(skate ?? best).weather?.road
        switch road {
        case .ice: return "Streets may be icy. Don’t skate."
        // Walking is out in it too. What it saves is the board.
        case .rain where best.kind == .walk: return "Short walk · no board on wet streets."
        case .rain where best.skateMiles < (skate?.skateMiles ?? 0):
            return best.skateMiles == 0 ? "Keeps you out of the rain." : "Less skating in the rain."
        default: break
        }
        if isShortWalk(best, among: options) { return "Short walk · leave the board." }
        if let text = shortcut(best, among: options) { return text }
        switch skate?.battery?.oneWay.reach {
        case .short: return (best.kind == .walk ? "Walk." : "Take transit.") + " Not enough battery to skate all the way."
        case .tight: return "Battery is tight for the whole way."
        default: break
        }
        if let skate, skate.minutes - best.minutes >= 2 { return "\(Int(skate.minutes - best.minutes)) min faster than skating." }
        if road == .wet { return "Streets are wet." }
        return "About as fast as skating, with less battery."
    }
}

/// Different ways to mix skating and transit: skate far or near, skip a change, avoid a line, or walk. Each search
/// gives every trip that arrives sooner with one more ride, and each distinct one is kept.
enum TransitOptions {
    static let walkingMPH = 3.0

    struct Found: Sendable {
        var options: [TripOption] = []
        /// The line sets the searches banned, so a later ban isn't run twice.
        var bans: [Set<String>] = []
    }

    static func find(_ map: TransitMap, from start: Spot, to end: Spot, at date: Date, skateMPH: Double) -> [TripOption] {
        search(map, from: start, to: end, at: date, skateMPH: skateMPH).options
    }

    /// Farthest street miles to the first stop and from the last: skating, and on foot.
    static let skateReach = 2.5, walkReach = 0.8, longWalkReach = 2.0
    /// A minute of skating costs a rider about this much time, and a minute of walking this much. One search counts it, by
    /// going that much slower, so it finds the way with the least effort for the time.
    private static let skateEffort = 1.35, walkEffort = 1.6

    /// `date` is when to leave, or with `arriving` when to be there. With `live`, trains are ridden where the feeds put
    /// them. `others` adds the searches without the first ways' lines, for ways on different ones.
    static func search(_ map: TransitMap, from start: Spot, to end: Spot, at date: Date, skateMPH: Double, skating: Bool = true,
                       arriving: Bool = false, live: LiveRuns? = nil, others: Bool = true) -> Found {
        var found = Found(), seen: Set<String> = []
        let foot = walkReach
        var around = map.network.reach(from: start, to: end, miles: skating ? skateReach : foot)
        @discardableResult
        func add(_ change: (inout TransitQuery) -> Void) -> Itinerary? {
            var query = TransitQuery(from: start, to: end, date: date, mph: skateMPH, reach: skateReach)
            if !skating { (query.skating, query.mph, query.reach) = (false, walkingMPH, foot) }
            change(&query)
            (query.arriving, query.around) = (arriving, around)
            if !query.banned.isEmpty { found.bans.append(query.banned) }
            guard !Task.isCancelled else { return nil }
            let trips = map.ways(query, live: live)
            for trip in trips {
                let id = (query.skating ? "skate/" : "walk/") + trip.signature
                if seen.insert(id).inserted { found.options.append(TripOption(id: id, kind: .transit, draft: trip)) }
            }
            return trips.min { score($0) < score($1) }
        }
        // The first search allows a fourth ride; the variants keep the router's three.
        var best = add { $0.maxRides = 4 }
        if best == nil, !skating {
            // Nothing within an ordinary walk.
            around = map.network.reach(from: start, to: end, miles: longWalkReach)
            best = add { $0.reach = longWalkReach }
        }
        add { $0.mph /= skating ? skateEffort : walkEffort }
        var usual: Itinerary?
        if skating {
            // The usual trip with changes, so a skipped change has something to beat.
            usual = add { $0.reach = 0.5; $0.hops = false }
            add { $0.skating = false; $0.mph = walkingMPH; $0.reach = foot }
        }
        guard others else { return found }
        var lines: [String] = []
        for line in ((best?.rides ?? []) + (usual?.rides ?? [])).map(\.line) where !lines.contains(line) { lines.append(line) }
        for line in lines.prefix(3) { add { $0.banned = [line] } }
        if lines.count > 1 { add { $0.banned = Set(lines) } }
        return found
    }

    /// One more search without lines that aren't running or are suspended where the rider would use them. Nil when
    /// there are none, or a variant already banned exactly those lines (§3.7.1 item 1: at most one extra search).
    static func extraBan(_ timed: [TripOption], after bans: [Set<String>]) -> Set<String>? {
        let lines = timed.reduce(into: Set<String>()) { lines, option in
            lines.formUnion(option.stopped)
            lines.formUnion(option.impacts.filter { $0.kind == .suspended }.map(\.line))
        }
        guard !lines.isEmpty, !bans.contains(lines) else { return nil }
        return lines
    }

    /// The extra search respects the same regional rule as the first one.
    static func banning(_ lines: Set<String>, _ map: TransitMap, from start: Spot, to end: Spot, at date: Date, skateMPH: Double,
                        skating: Bool = true, arriving: Bool = false, live: LiveRuns? = nil) -> [TripOption] {
        var query = TransitQuery(from: start, to: end, date: date, mph: skating ? skateMPH : walkingMPH, reach: skating ? skateReach : longWalkReach)
        query.skating = skating
        query.banned = lines
        query.arriving = arriving
        return map.ways(query, live: live).map { TripOption(id: (skating ? "skate/" : "walk/") + $0.signature, kind: .transit, draft: $0) }
    }

    /// The router's own pick among one search's trips (`TransitMap.find`): earliest at the door, with 3 minutes for each
    /// ride and each extra fare.
    private static func score(_ trip: Itinerary) -> Double {
        trip.minutes + 3 * Double(trip.rides.count) + 3 * Double(trip.extraFares)
    }
}
