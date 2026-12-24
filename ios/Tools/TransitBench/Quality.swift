import Foundation

/// The ways a rider is shown for one trip, made by the app's own search, timing, ranking and choice of ways.
struct Shown {
    let ways: [TripOption]
    let searched: Int
    let milliseconds: Double
}

struct Planned {
    let map: TransitMap
    let trip: BenchTrip
    let skating: Bool
    static let mph = 12.0
    static let rider = PlanRider(mode: 2)

    /// `when` is the trip's own time unless it says otherwise. To be there by a time, the clock stands at the trip's time.
    func shown(_ live: LiveTransit, when: TripWhen = .now) -> Shown {
        var options: [TripOption] = [], timed: [TripOption] = []
        let clock = ContinuousClock(), arriving = when.deadline != nil, date = when.deadline ?? trip.date
        func time(_ option: TripOption) -> TripOption { option.timed(Self.rider, mode: nil, live: live, when: when, now: trip.date) }
        func add(_ found: [TripOption]) {
            let extra = found.filter { option in !options.contains { $0.id == option.id } }
            options += extra
            timed += extra.map(time)
        }
        let spent = clock.measure {
            let found = TransitOptions.search(map, from: trip.from, to: trip.to, at: date, skateMPH: Self.mph, skating: skating, arriving: arriving)
            add(found.options)
            let runs = arriving ? nil : live.runs(at: date)
            if let runs {
                add(TransitOptions.search(map, from: trip.from, to: trip.to, at: date, skateMPH: Self.mph, skating: skating, live: runs, others: false).options)
            }
            if let lines = TransitOptions.extraBan(timed, after: found.bans) {
                add(TransitOptions.banning(lines, map, from: trip.from, to: trip.to, at: date, skateMPH: Self.mph, skating: skating, arriving: arriving, live: runs))
            }
        }
        let leading = TripScore.ranked(TripOption.making(timed), TripContext())
        var chosen = TripScore.shortlist(leading, count: TripScore.transitWays)
        if let walk = leading.first(where: { $0.walkMiles > 0 }), !chosen.contains(where: { $0.id == walk.id }) { chosen.append(walk) }
        // Skating all the way sits beside them in the app.
        if skating, let miles = WaterMap.bundled.miles(from: trip.from, to: trip.to), miles <= 25 {
            let move = TransitMove(from: trip.from, to: trip.to, toward: "", miles: miles, minutes: 0)
            chosen.append(time(TripOption(id: "skate", kind: .skate, draft: Itinerary(steps: [.move(move)], extraFares: 0))))
        }
        let ranked = TripScore.ranked(TripOption.making(chosen), TripContext())
        var pinned = Set([ranked.first?.id].compactMap { $0 })
        if let best = ranked.first, let quick = ranked.min(by: { $0.span < $1.span }), best.span - quick.span >= 2 { pinned.insert(quick.id) }
        return Shown(ways: TripScore.distinct(ranked, keeping: pinned), searched: options.count, milliseconds: milliseconds(spent))
    }

    /// Minutes later the rider could have set off and still been there by `deadline`, on a way as easy as `way`. It tries
    /// plans that leave later one after another, so it doesn't rest on the search that works back from the deadline.
    func spare(_ way: TripOption, deadline: Date, live: LiveTransit) -> Double {
        guard let start = way.start else { return 0 }
        var latest = 0.0
        for minutes in stride(from: 4.0, through: 40, by: 4) where start + minutes * 60 < deadline {
            let later = Planned(map: map, trip: trip.leaving(start + minutes * 60), skating: skating).shown(live)
            if later.ways.contains(where: { other in
                other.kind == .transit && other.running && other.minutes * 60 <= deadline.timeIntervalSince(start) - minutes * 60
                    && RiderCost.of(other) - other.minutes <= RiderCost.of(way) - way.minutes + 0.5
            }) { latest = minutes }
        }
        return latest
    }
}

enum Flag: String, CaseIterable {
    case nothing = "no way found"
    case beaten = "another way beats it on everything"
    case back = "skates or walks back past a nearer stop"
    case past = "rides past a nearer stop"
    case water = "street leg across water"
    case same = "same trains as another way"
    case change = "needless change recommended"
    case missed = "run that can't be caught"
    case tight = "recommended change with under a minute to spare"
    case waiting = "sets off early to wait at a change"
    case better = "much better way missing"
    case rank = "a clearly better way is shown lower"
    case wanted = "usual line missing"
}

struct Review {
    var flags: [(flag: Flag, note: String)] = []
    /// Minutes of rider cost the recommended way, and the best way shown, lose to the reference.
    var gap: Double?
    var bestGap: Double?

    static func lines(_ option: TripOption) -> String { option.rides.map(\.line).joined(separator: "+") }
    static func leaves(_ option: TripOption, _ trip: BenchTrip) -> Date { option.leaveBy(from: trip.date) ?? trip.date }

    init(_ shown: Shown, _ trip: BenchTrip, _ map: TransitMap, skating: Bool, live: LiveTransit, reference: Reference.Best?) {
        let ways = shown.ways.filter { $0.kind == .transit && $0.running }, network = map.network
        guard let first = ways.first else {
            if !trip.closed, let reference { flags.append((.nothing, reference.lines.joined(separator: "+"))) }
            return
        }
        func arrives(_ way: TripOption) -> Double { way.minutes }
        func walked(_ way: TripOption) -> Double { way.itinerary.moves.reduce(0) { $0 + ($1.walking && !$1.inStation ? $1.miles : 0) } }
        for (index, way) in ways.enumerated() {
            let name = Self.lines(way)
            if let other = ways.enumerated().first(where: { place, other in
                place != index && arrives(other) <= arrives(way) + 0.01 && Self.leaves(other, trip) >= Self.leaves(way, trip) - 60
                    && other.rides.count <= way.rides.count && other.draft.extraFares <= way.draft.extraFares
                    && other.skateMiles <= way.skateMiles + 0.05 && walked(other) <= walked(way) + 0.05
                    && (arrives(other) <= arrives(way) - 3 || other.rides.count < way.rides.count || other.skateMiles + walked(other) <= way.skateMiles + walked(way) - 0.25)
            }) { flags.append((.beaten, "\(name) by \(Self.lines(other.element))")) }
            let runs = way.rides.map { $0.run.map { "\($0.day.value)/\($0.trip)" } ?? "?" }
            if ways.prefix(index).contains(where: { $0.rides.map { $0.run.map { "\($0.day.value)/\($0.trip)" } ?? "?" } == runs }) { flags.append((.same, name)) }

            // Street legs.
            for move in way.itinerary.moves where !move.inStation && WaterMap.bundled.crosses(move.from, move.to) {
                let round = WaterMap.bundled.miles(from: move.from, to: move.to)
                if round.map({ $0 > move.miles + 0.2 }) ?? true { flags.append((.water, "\(name) \(String(format: "%.1f", move.miles)) mi")) }
            }
            func street(_ call: StopCall, bus: Bool, _ spot: Spot, exit: Bool) -> Double? {
                guard let stop = network.stop(id: call.stop, bus: bus) else { return nil }
                return Reference.miles(spot, network.entrance(of: stop, from: spot, exit: exit)?.entrance.spot ?? call.spot)
            }
            let mph = skating && way.skateMiles > 0 ? Planned.mph : TransitOptions.walkingMPH
            if let ride = way.rides.first, ride.calls.count > 2, let here = street(ride.calls[0], bus: ride.bus, trip.from, exit: false) {
                let station = ride.bus ? 0.0 : 2.0
                if let nearer = ride.calls.dropFirst().dropLast().first(where: { call in
                    guard let there = street(call, bus: ride.bus, trip.from, exit: false), there <= here - 0.15 else { return false }
                    return trip.date + (there / mph * 60 + station) * 60 + LiveTransit.margin <= call.departs
                }) { flags.append((.back, "\(name) boards \(ride.from.name), not \(nearer.name)")) }
            }
            if let ride = way.rides.last, ride.calls.count > 2, let last = ride.calls.last, let there = street(last, bus: ride.bus, trip.to, exit: true) {
                let door = last.arrives + there / mph * 3600
                if let nearer = ride.calls.dropFirst().dropLast().first(where: { call in
                    guard let here = street(call, bus: ride.bus, trip.to, exit: true), here <= there - 0.15 else { return false }
                    return call.arrives + here / mph * 3600 <= door + 60
                }) { flags.append((.past, "\(name) leaves at \(ride.to.name), not \(nearer.name)")) }
            }
            // Runs caught.
            for ride in way.rides where !way.estimated && ride.wait * 60 < LiveTransit.margin - 1 { flags.append((.missed, "\(name) \(ride.line)")) }
            // Leaving later for the same change.
            if way.rides.count > 1, way.rides[1].wait >= 6 {
                let ride = way.rides[0], slack = way.rides[1].wait * 60 - 180, leaves = ride.departs ?? ride.timetableDeparts ?? trip.date
                let runs = live.runs(for: ride, after: leaves + 240, now: trip.date, limit: 4)
                if let end = ride.calls.last?.arrives, runs.contains(where: { $0.arrives <= end + slack }) {
                    flags.append((.waiting, "\(name) waits \(Int(way.rides[1].wait)) min"))
                }
            }
        }
        if first.rides.count > 1, let simple = ways.first(where: { $0.rides.count < first.rides.count && $0.minutes <= first.minutes + 2 && $0.skateMiles <= first.skateMiles + 0.5 }) {
            flags.append((.change, "\(Self.lines(first)) over \(Self.lines(simple))"))
        }
        for ride in first.rides.dropFirst() where ride.wait * 60 < LiveTransit.margin + 60 {
            let later = live.runs(for: ride, after: trip.date + first.minutes * 60, now: trip.date, limit: 1).first
            // Missing a train that comes every few minutes costs little. Missing a bus twice an hour ruins the trip.
            if let departs = ride.departs ?? ride.timetableDeparts,
               let next = live.runs(for: ride, after: departs + 1, now: trip.date, limit: 1).first ?? later, next.departs.timeIntervalSince(departs) > 600 {
                flags.append((.tight, "\(Self.lines(first)) \(ride.line)"))
            }
        }
        // The reference only takes trains and buses. Where skating all the way is easier than its best, nothing is missing.
        let skate = shown.ways.first { $0.kind == .skate }.map(RiderCost.of)
        if let reference, skate.map({ $0 > reference.cost }) ?? true {
            let costs = ways.map(RiderCost.of)
            gap = max(0, costs[0] - reference.cost)
            bestGap = max(0, costs.min()! - reference.cost)
            if bestGap! > max(4, reference.cost * 0.08) {
                flags.append((.better, "\(reference.lines.joined(separator: "+")) \(Int(reference.minutes)) min, best shown \(Self.lines(ways[costs.firstIndex(of: costs.min()!)!])) \(Int(ways[0].minutes)) min"))
            }
            if costs[0] - costs.min()! > 4 { flags.append((.rank, "\(Self.lines(first)) over \(Self.lines(ways[costs.firstIndex(of: costs.min()!)!]))")) }
        }
        if !trip.wants.isEmpty, !ways.contains(where: { way in trip.wants.contains { want in way.rides.contains { $0.line == want } } }) {
            flags.append((.wanted, trip.wants.joined(separator: "/")))
        }
    }
}

/// A live feed that says one timetable run is late, as the MTA would.
enum LateFeed {
    static func make(_ run: RunKey, seconds: Double, map: TransitMap, now: Date) -> LiveTransit? {
        let network = map.network
        guard let index = network.parts.firstIndex(where: { $0.part == run.part && $0.generation == run.generation }) else { return nil }
        let part = network.parts[index], trip = Int(run.trip)
        guard let pattern = network.pattern(part: index, trip: trip) else { return nil }
        let info = network.patterns[pattern], route = network.routes[info.route], start = part.start(ofTrip: trip)
        guard let feed = LiveTransit.feed(route) else { return nil }
        // The live key is the start in hundredths of a minute, the line and the direction.
        let keys = (-2...2).flatMap { shift in [route, TransitMap.name(route)].flatMap { name in ["N", "S"].map { way in
            String(repeating: "0", count: max(0, 6 - String(start * 100 / 60 + shift).count)) + "\(start * 100 / 60 + shift)_\(name)..\(way)"
        } } }
        guard let key = keys.first(where: { Timetable.fnv1a($0) == part.key(trip) }) else { return nil }
        let origin = run.day.origin(in: network.calendar)
        let calls = (0..<info.stopCount).compactMap { position -> LiveTrain.Call? in
            let stop = network.stops[Int(network.patternStops[info.firstStop + position])]
            let departs = origin + Double(part.departure(trip: trip, position)) + seconds
            guard departs > now else { return nil }
            return LiveTrain.Call(stop: stop.id, arrives: origin + Double(part.arrival(trip: trip, position)) + seconds, departs: departs, direction: nil)
        }
        var live = LiveTransit(schedule: map)
        live.set(SubwayFeed(updated: now, trains: [LiveTrain(route: route, calls: calls, trip: key, start: String(run.day.value))]), for: feed)
        return live
    }
}
