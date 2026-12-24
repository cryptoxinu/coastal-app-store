import Foundation

/// Where current feeds put trains the timetable knows, so a search rides them where they really are: late, skipping a
/// stop, or cancelled. Buses are left out. Bus Time is asked about a few stops only, so the rest of a run stays unknown.
struct LiveRuns: Sendable {
    struct Run: Sendable {
        let pattern: Int32
        let trip: Int32
        let day: ServiceDay
        /// Seconds from the day's origin, by position in the pattern.
        let arrives: [Int32]
        let departs: [Int32]
        /// Positions the train still calls at.
        let calls: [Bool]
    }
    private(set) var runs: [Run] = []
    /// Into `runs`.
    private(set) var byPattern: [Int32: [Int]] = [:]
    /// Timetable trips not to offer as scheduled.
    private(set) var hidden: [ServiceDay: Set<Int64>] = [:]
    var isEmpty: Bool { runs.isEmpty && hidden.isEmpty }

    static func key(_ part: Int, _ trip: Int) -> Int64 { Int64(part) << 32 | Int64(trip) }

    mutating func add(_ run: Run) {
        byPattern[run.pattern, default: []].append(runs.count)
        runs.append(run)
    }

    mutating func hide(part: Int, trip: Int, on day: ServiceDay) { hidden[day, default: []].insert(Self.key(part, trip)) }
}

/// The stops a rider can use at each end of one trip, with street miles round the water. Worked out once and shared by
/// a plan's searches, which each take the part within their own reach.
struct TransitReach: Sendable {
    struct Door: Sendable { let stop: Int; let miles: Double }
    let access: [Door]
    let exits: [Door]
}

/// One RAPTOR search. Times are seconds from the origin of the service day before the query's. Leaving at a time, it
/// looks forward for the earliest arrival. Arriving by a time, it runs the same rounds backwards from the far end for the
/// latest departure: every time is negated and every pattern is read from its last stop, so one set of rules serves both.
struct TransitSearch {
    private static let unreached = Int32.max
    private static let margin = Int32(TransitNetwork.boardingMargin)

    private enum ReadyKind: UInt8 { case none, access, change }
    /// A ride that reached a stop. `on` and `off` are positions in the order searched, so backwards `on` is where the
    /// rider gets off.
    private struct Arrival { var time = Int32.max; var from: Int32 = -1; var pattern: Int32 = -1; var trip: Int32 = -1; var live: Int32 = -1
        var day: UInt8 = 0; var on: UInt16 = 0; var off: UInt16 = 0 }
    /// When a rider can board at a stop, and the stop and round that got them there.
    private struct Ready { var time = Int32.max; var from: Int32 = -1; var round: UInt8 = 0; var kind = ReadyKind.none }

    /// One ride on one run, from a board position to an alight position.
    struct Leg: Equatable { var pattern: Int; var trip: Int; var day: Int; var live: Int; var first: Int; var last: Int }

    /// How the rider gets from one ride to the next.
    private struct Transfer { let seconds: Int32; let kind: Kind; let miles: Double
        enum Kind { case change, station, walk, hop } }

    let network: TransitNetwork
    let query: TransitQuery
    let days: [ServiceDay]
    /// Seconds from the search origin to each day's origin.
    let shifts: [Int32]
    /// The query's time: when the rider leaves, or must arrive.
    let start: Int32
    private let backward: Bool
    private let slices: [TransitNetwork.DaySlice]
    private let banned: [Bool]
    private let live: LiveRuns?
    /// Per day, timetable runs a live one stands for or a feed cancels.
    private let hidden: [Set<Int64>]
    private let hides: Bool

    private var arrivals: [Arrival] = []
    private var readies: [Ready] = []
    private var bestArrive: [Int32] = []
    private var accessMiles: [Int: Double] = [:]
    private var exitMiles: [Int: Double] = [:]

    struct Winner { let round: Int; let stop: Int; let door: Int32 }
    /// The best way of each number of rides that beats every one with fewer.
    private(set) var winners: [Winner] = []
    /// The next best ways of a round that end, or backwards begin, on another line.
    private(set) var others: [Winner] = []

    init(network: TransitNetwork, query: TransitQuery, live: LiveRuns? = nil) {
        self.network = network
        self.query = query
        backward = query.arriving
        let today = ServiceDay(containing: query.date, calendar: network.calendar)
        let hour = network.calendar.component(.hour, from: query.date)
        let days = [today.adding(-1), today] + (hour >= 20 && !query.arriving ? [today.adding(1)] : [])
        self.days = days
        let origin = days[0].origin(in: network.calendar)
        shifts = days.map { Int32($0.origin(in: network.calendar).timeIntervalSince(origin).rounded()) }
        start = Int32(query.date.timeIntervalSince(origin).rounded())
        slices = days.map(network.slice)
        banned = query.banned.isEmpty ? [] : network.routes.map { query.banned.contains(TransitMap.name($0)) }
        self.live = live
        hidden = days.map { live?.hidden[$0] ?? [] }
        hides = hidden.contains { !$0.isEmpty }
    }

    @inline(__always) private func travel(_ miles: Double) -> Int32 { Int32((miles / query.mph * 3600).rounded()) }
    @inline(__always) private func stairs(_ stop: Int) -> Int32 { network.stops[stop].bus ? 0 : Int32(TransitNetwork.stairs) }

    /// Runs the rounds. False when cancelled.
    mutating func run() -> Bool {
        let count = network.stops.count, rounds = max(1, query.maxRides)
        let around = query.around ?? network.reach(from: query.from, to: query.to, miles: query.reach)
        func usable(_ doors: [TransitReach.Door], access: Bool) -> [Int: Double] {
            var result: [Int: Double] = [:]
            for door in doors where door.miles <= query.reach {
                // A bus is worth a shorter trip than a train, whose stops are farther apart.
                if access, network.stops[door.stop].bus, door.miles > (query.skating ? 0.8 : 0.4) { continue }
                result[door.stop] = door.miles
            }
            return result
        }
        accessMiles = usable(around.access, access: true)
        exitMiles = usable(around.exits, access: false)
        guard !accessMiles.isEmpty, !exitMiles.isEmpty else { return true }

        arrivals = [Arrival](repeating: Arrival(), count: count * (rounds + 1))
        readies = [Ready](repeating: Ready(), count: count * (rounds + 1))
        bestArrive = [Int32](repeating: Self.unreached, count: count)
        let begin = backward ? -start : start
        var marked: [Int] = []
        // Backwards, the first stop reached is where the last ride ends. Nothing is boarded there, so no margin.
        for (stop, miles) in backward ? exitMiles : accessMiles {
            readies[stop] = Ready(time: begin + travel(miles) + stairs(stop) - (backward ? Self.margin : 0), from: -1, round: 0, kind: .access)
            marked.append(stop)
        }
        let doors = backward ? accessMiles : exitMiles
        var flagged = [Bool](repeating: false, count: count)
        var firsts = [Int32](repeating: .max, count: network.patterns.count)

        var bound = begin + Int32(query.limit * 60)
        for round in 1...rounds {
            if Task.isCancelled { return false }
            for stop in 0..<count { readies[round * count + stop] = readies[(round - 1) * count + stop] }
            let arrived = scan(round, marked: marked, firsts: &firsts, bound: bound)
            // The door, from every stop reached on this round.
            var byRoute: [Int: Winner] = [:]
            for stop in arrived {
                guard let miles = doors[stop] else { continue }
                let label = arrivals[round * count + stop]
                let door = label.time + stairs(stop) + travel(miles) + (backward ? Self.margin : 0)
                let route = network.patterns[Int(label.pattern)].route
                if door < byRoute[route]?.door ?? bound || (door == byRoute[route]?.door && stop < byRoute[route]!.stop) {
                    byRoute[route] = Winner(round: round, stop: stop, door: door)
                }
            }
            let found = byRoute.values.sorted { ($0.door, $0.stop) < ($1.door, $1.stop) }
            if let best = found.first {
                winners.append(best)
                others += found.dropFirst().prefix(2).filter { $0.door <= best.door + 900 }
                bound = best.door
            }
            marked = relax(round, arrived: arrived, bound: bound, flagged: &flagged)
            if marked.isEmpty { break }
        }
        return true
    }

    // MARK: Runs in the order searched

    @inline(__always) private func place(_ pattern: TransitNetwork.PatternInfo, _ step: Int) -> Int { backward ? pattern.stopCount - 1 - step : step }

    /// Seconds from the search's origin a run arrives at and leaves a position, live where a feed has it.
    @inline(__always) private func arrives(_ part: Timetable, _ trip: Int, _ day: Int, _ live: Int, _ position: Int) -> Int32 {
        if live >= 0, let run = self.live?.runs[live] { return shifts[day] + run.arrives[position] }
        return shifts[day] + Int32(part.arrival(trip: trip, position))
    }
    @inline(__always) private func departs(_ part: Timetable, _ trip: Int, _ day: Int, _ live: Int, _ position: Int) -> Int32 {
        if live >= 0, let run = self.live?.runs[live] { return shifts[day] + run.departs[position] }
        return shifts[day] + Int32(part.departure(trip: trip, position))
    }
    private func part(_ leg: Leg) -> Timetable { network.parts[network.patterns[leg.pattern].part] }
    private func arrives(_ leg: Leg, _ position: Int) -> Int32 { arrives(part(leg), leg.trip, leg.day, leg.live, position) }
    private func departs(_ leg: Leg, _ position: Int) -> Int32 { departs(part(leg), leg.trip, leg.day, leg.live, position) }
    /// Whether the run calls at a position. A live train can skip a stop, or have passed it.
    @inline(__always) private func calls(_ live: Int, _ position: Int) -> Bool { live < 0 || self.live?.runs[live].calls[position] != false }

    /// Rides every pattern through a marked stop. Returns the stops whose arrival improved.
    private mutating func scan(_ round: Int, marked: [Int], firsts: inout [Int32], bound: Int32) -> [Int] {
        var queue: [Int32] = []
        for stop in marked {
            for entry in network.serving(stop) {
                let index = Int(entry.pattern), pattern = network.patterns[index]
                if !banned.isEmpty, banned[pattern.route] { continue }
                let step = backward ? Int32(pattern.stopCount) - 1 - entry.position : entry.position
                if firsts[index] == .max { queue.append(entry.pattern) }
                if step < firsts[index] { firsts[index] = step }
            }
        }
        // In one order every time, so equal ways never change places between two plans.
        queue.sort()
        var improved: [Int] = []
        let count = network.stops.count, row = round * count, previous = row - count
        let on = backward ? Timetable.dropOffForbidden : Timetable.pickupForbidden
        let off = backward ? Timetable.pickupForbidden : Timetable.dropOffForbidden
        for entry in queue {
            let index = Int(entry), pattern = network.patterns[index], part = network.parts[pattern.part], first = Int(firsts[index])
            firsts[index] = .max
            // The run ridden so far: its day, local index and where it was boarded.
            var trip = -1, day = 0, run = -1, boarded = 0, boardedAt = -1
            for step in first..<pattern.stopCount {
                let position = place(pattern, step)
                let stop = Int(network.patternStops[pattern.firstStop + position])
                let flags = network.patternFlags[pattern.firstStop + position]
                if trip >= 0, flags & off == 0, calls(run, position) {
                    let time = backward ? -departs(part, trip, day, run, position) : arrives(part, trip, day, run, position)
                    if time < bestArrive[stop], time < bound {
                        if arrivals[row + stop].time == Self.unreached { improved.append(stop) }
                        arrivals[row + stop] = Arrival(time: time, from: Int32(boardedAt), pattern: entry, trip: Int32(trip), live: Int32(run),
                                                       day: UInt8(day), on: UInt16(boarded), off: UInt16(position))
                        bestArrive[stop] = time
                    }
                }
                let ready = readies[previous + stop].time
                guard ready != Self.unreached, flags & on == 0 else { continue }
                let earliest = ready + Self.margin
                let current = trip < 0 ? Self.unreached
                    : backward ? -arrives(part, trip, day, run, position) : departs(part, trip, day, run, position)
                if current <= earliest { continue }
                if let next = boardable(pattern, index, position, earliest), next.time < current {
                    (trip, day, run, boarded, boardedAt) = (next.trip, next.day, next.live, position, stop)
                }
            }
        }
        return improved
    }

    /// The first run of a pattern that can be boarded at a position from `earliest`, over the search days. Backwards, the
    /// last one to arrive there in time.
    private func boardable(_ pattern: TransitNetwork.PatternInfo, _ index: Int, _ position: Int, _ earliest: Int32)
        -> (trip: Int, day: Int, live: Int, time: Int32)? {
        let part = network.parts[pattern.part]
        var best: (trip: Int, day: Int, live: Int, time: Int32)?
        for (day, slice) in slices.enumerated() {
            let low0 = Int(slice.start[index]), high0 = Int(slice.start[index + 1])
            guard low0 < high0 else { continue }
            var low = low0, high = high0
            if backward {
                // The first run arriving too late, so the one before it is the last in time.
                let target = Int(-earliest - shifts[day])
                while low < high {
                    let middle = (low + high) / 2
                    if part.arrival(trip: Int(slice.trips[middle]), position) <= target { low = middle + 1 } else { high = middle }
                }
                low -= 1
                while hides, low >= low0, hidden[day].contains(LiveRuns.key(pattern.part, Int(slice.trips[low]))) { low -= 1 }
                guard low >= low0 else { continue }
            } else {
                let target = Int(earliest - shifts[day])
                while low < high {
                    let middle = (low + high) / 2
                    if part.departure(trip: Int(slice.trips[middle]), position) < target { low = middle + 1 } else { high = middle }
                }
                while hides, low < high0, hidden[day].contains(LiveRuns.key(pattern.part, Int(slice.trips[low]))) { low += 1 }
                guard low < high0 else { continue }
            }
            let trip = Int(slice.trips[low])
            let time = backward ? -(shifts[day] + Int32(part.arrival(trip: trip, position))) : shifts[day] + Int32(part.departure(trip: trip, position))
            if time < best?.time ?? .max { best = (trip, day, -1, time) }
        }
        guard let live, let running = live.byPattern[Int32(index)] else { return best }
        for number in running {
            let run = live.runs[number]
            guard run.calls[position], let day = days.firstIndex(of: run.day) else { continue }
            let time = backward ? -(shifts[day] + run.arrives[position]) : shifts[day] + run.departs[position]
            if time >= earliest, time < best?.time ?? .max { best = (Int(run.trip), day, number, time) }
        }
        return best
    }

    /// Changes, links and skated hops from the stops reached this round. Returns the stops to scan next.
    private mutating func relax(_ round: Int, arrived: [Int], bound: Int32, flagged: inout [Bool]) -> [Int] {
        var marked: [Int] = []
        let row = round * network.stops.count
        func offer(_ stop: Int, _ time: Int32, from: Int) {
            guard time < readies[row + stop].time, time < bound else { return }
            readies[row + stop] = Ready(time: time, from: Int32(from), round: UInt8(round), kind: .change)
            if !flagged[stop] { flagged[stop] = true; marked.append(stop) }
        }
        let reach = hopReach
        for stop in arrived {
            let time = arrivals[row + stop].time
            guard time == bestArrive[stop] else { continue }
            offer(stop, time + network.change[stop], from: stop)
            for link in backward ? network.links(to: stop) : network.links(from: stop) { offer(Int(link.to), time + link.seconds, from: stop) }
            for hop in network.hops(from: stop) where Double(hop.miles) <= reach {
                offer(Int(hop.to), time + travel(Double(hop.miles)) + 2 * Int32(TransitNetwork.stairs), from: stop)
            }
        }
        for stop in marked { flagged[stop] = false }
        return marked
    }

    private var hopReach: Double { query.skating && query.hops ? TransitNetwork.farthestHop : 0.2 }

    // MARK: Results

    /// The rides ending, or backwards starting, with `winner`, in the order ridden.
    func legs(_ winner: Winner) -> [Leg] {
        let count = network.stops.count
        var legs: [Leg] = [], round = winner.round, stop = winner.stop
        while true {
            let ride = arrivals[round * count + stop]
            let (on, off) = (Int(ride.on), Int(ride.off))
            legs.append(Leg(pattern: Int(ride.pattern), trip: Int(ride.trip), day: Int(ride.day), live: Int(ride.live),
                            first: backward ? off : on, last: backward ? on : off))
            let ready = readies[(round - 1) * count + Int(ride.from)]
            guard ready.kind == .change else { break }
            (round, stop) = (Int(ready.round), Int(ready.from))
        }
        return backward ? legs : legs.reversed()
    }

    @inline(__always) private func stop(_ leg: Leg, _ position: Int) -> Int { Int(network.patternStops[network.patterns[leg.pattern].firstStop + position]) }

    /// The quickest way from one stop's platform to another's, as the rounds count it.
    private func transfer(from: Int, to: Int) -> Transfer? {
        if from == to { return Transfer(seconds: network.change[from], kind: .change, miles: 0) }
        var best: Transfer?
        for link in network.links(from: from) where Int(link.to) == to && link.seconds < best?.seconds ?? .max {
            best = Transfer(seconds: link.seconds, kind: link.kind == .station ? .station : .walk,
                            miles: link.kind == .station ? 0 : network.street(network.stops[from].spot, network.stops[to].spot))
        }
        for hop in network.hops(from: from) where Int(hop.to) == to && Double(hop.miles) <= hopReach {
            let seconds = travel(Double(hop.miles)) + 2 * Int32(TransitNetwork.stairs)
            if seconds < best?.seconds ?? .max { best = Transfer(seconds: seconds, kind: .hop, miles: Double(hop.miles)) }
        }
        return best
    }

    // What a careful rider would give up for less effort, in minutes per minute. The search itself only knows time.
    private var effort: Double { query.skating ? 0.35 : 0.6 }

    /// The same runs, boarded, changed and left at the stops that suit the rider best. The rounds only find when each stop
    /// can be reached, so on their own they skate back to an earlier stop for a train that also calls next door, change at
    /// the first station that works and get off wherever the door is seconds sooner.
    func tidied(_ found: [Leg]) -> [Leg] {
        var legs = found
        guard !legs.isEmpty else { return legs }
        func allows(_ leg: Leg, _ position: Int, _ forbidden: UInt8) -> Bool {
            network.patternFlags[network.patterns[leg.pattern].firstStop + position] & forbidden == 0 && calls(leg.live, position)
        }
        // Get on where setting off latest, less the effort of getting there, costs least.
        func boarding(_ position: Int) -> Double? {
            let place = stop(legs[0], position)
            guard let miles = accessMiles[place], allows(legs[0], position, Timetable.pickupForbidden) else { return nil }
            let leaves = departs(legs[0], position) - Self.margin - stairs(place) - travel(miles)
            guard backward || leaves >= start else { return nil }
            return Double(travel(miles)) / 60 * effort - Double(leaves) / 60
        }
        var least = boarding(legs[0].first) ?? .infinity
        for position in 0..<legs[0].last {
            if let cost = boarding(position), cost < least - 0.1 { (least, legs[0].first) = (cost, position) }
        }
        // Get off where the door, plus the effort of reaching it, comes soonest.
        let end = legs.count - 1
        func leaving(_ position: Int) -> Double? {
            let place = stop(legs[end], position)
            guard let miles = exitMiles[place], allows(legs[end], position, Timetable.dropOffForbidden) else { return nil }
            let door = arrives(legs[end], position) + stairs(place) + travel(miles)
            guard !backward || door <= start else { return nil }
            return Double(door) / 60 + Double(travel(miles)) / 60 * effort
        }
        least = leaving(legs[end].last) ?? .infinity
        for position in (legs[end].first + 1)..<network.patterns[legs[end].pattern].stopCount {
            if let cost = leaving(position), cost < least - 0.1 { (least, legs[end].last) = (cost, position) }
        }
        for index in legs.indices.dropFirst() { (legs[index - 1].last, legs[index].first) = change(legs[index - 1], legs[index]) }
        return legs
    }

    /// Where the change between two runs is easiest and least rushed: the positions to leave one and board the other.
    private func change(_ a: Leg, _ b: Leg) -> (last: Int, first: Int) {
        let onto = network.patterns[b.pattern], from = network.patterns[a.pattern]
        var places: [Int: Int] = [:]
        for position in 0..<b.last where network.patternFlags[onto.firstStop + position] & Timetable.pickupForbidden == 0 && calls(b.live, position) {
            places[stop(b, position)] = position
        }
        func cost(_ transfer: Transfer, _ last: Int, _ first: Int) -> Double? {
            let spare = departs(b, first) - arrives(a, last) - transfer.seconds - Self.margin
            guard spare >= 0 else { return nil }
            // Under two minutes to spare, a small delay loses the train.
            let rushed = Double(max(0, 120 - spare)) / 60
            switch transfer.kind {
            case .change: return rushed
            case .station: return rushed + 1
            case .walk, .hop:
                return rushed + 1.5 + Double(travel(transfer.miles)) / 60 * (1 + effort) + (transfer.kind == .hop ? 3 : 0)
            }
        }
        var best = transfer(from: stop(a, a.last), to: stop(b, b.first)).flatMap { cost($0, a.last, b.first) } ?? .infinity
        var chosen = (last: a.last, first: b.first)
        for last in (a.first + 1)..<from.stopCount {
            guard network.patternFlags[from.firstStop + last] & Timetable.dropOffForbidden == 0, calls(a.live, last) else { continue }
            let here = stop(a, last)
            func consider(_ there: Int) {
                guard let first = places[there], let transfer = transfer(from: here, to: there), let cost = cost(transfer, last, first),
                      cost < best - 0.25 else { return }
                (best, chosen) = (cost, (last, first))
            }
            consider(here)
            for link in network.links(from: here) { consider(Int(link.to)) }
            for hop in network.hops(from: here) where Double(hop.miles) <= hopReach { consider(Int(hop.to)) }
        }
        return chosen
    }

    /// Seconds from the search's origin the rider reaches the door.
    func door(_ legs: [Leg]) -> Int32 {
        guard let last = legs.last else { return start }
        let place = stop(last, last.last)
        return arrives(last, last.last) + stairs(place) + travel(exitMiles[place] ?? 0)
    }

    /// When to set off: the query's time, or backwards, just in time for the first run.
    private func leaves(_ legs: [Leg]) -> Int32 {
        guard backward, let first = legs.first else { return start }
        let place = stop(first, first.first)
        return departs(first, first.first) - Self.margin - stairs(place) - travel(accessMiles[place] ?? 0)
    }

    /// The trip on these runs, step by step.
    func itinerary(_ legs: [Leg]) -> Itinerary {
        let walking = !query.skating
        func minutes(_ seconds: Int32) -> Double { Double(seconds) / 60 }
        guard let first = legs.first, let last = legs.last else { return Itinerary(steps: [], extraFares: 0) }
        let begin = stop(first, first.first), end = stop(last, last.last)
        let into = accessMiles[begin] ?? 0, out = exitMiles[end] ?? 0
        var ready = leaves(legs) + travel(into) + stairs(begin), fares = 0
        var steps: [TransitStep] = [.move(TransitMove(
            from: query.from, to: network.stops[begin].spot, toward: network.stops[begin].name, miles: into, minutes: minutes(travel(into)),
            station: minutes(stairs(begin)), walking: walking, entrance: network.entrance(of: begin, from: query.from, exit: false)?.entrance))]
        for (index, leg) in legs.enumerated() {
            if index > 0 {
                let from = stop(legs[index - 1], legs[index - 1].last), to = stop(leg, leg.first)
                let here = network.stops[from], there = network.stops[to]
                let transfer = transfer(from: from, to: to) ?? Transfer(seconds: 0, kind: .change, miles: 0)
                ready = arrives(legs[index - 1], legs[index - 1].last) + transfer.seconds
                switch transfer.kind {
                case .change, .station:
                    steps.append(.move(TransitMove(from: here.spot, to: there.spot, toward: there.name, miles: 0, minutes: 0,
                                                   station: minutes(transfer.seconds), inStation: true)))
                case .walk:
                    let station = stairs(from) + stairs(to)
                    steps.append(.move(TransitMove(from: here.spot, to: there.spot, toward: there.name, miles: transfer.miles,
                                                   minutes: minutes(transfer.seconds - station), station: minutes(station), walking: walking)))
                case .hop:
                    steps.append(.move(TransitMove(from: here.spot, to: there.spot, toward: there.name, miles: transfer.miles,
                                                   minutes: minutes(travel(transfer.miles)), station: minutes(2 * Int32(TransitNetwork.stairs)),
                                                   walking: walking)))
                    fares += 1
                }
            }
            steps.append(.ride(ride(leg, ready: ready)))
        }
        steps.append(.move(TransitMove(
            from: network.stops[end].spot, to: query.to, toward: "", miles: out, minutes: minutes(travel(out)),
            station: minutes(stairs(end)), walking: walking,
            entrance: network.entrance(of: end, from: query.to, exit: true)?.entrance, leavesStation: true)))
        return Itinerary(steps: steps, extraFares: fares)
    }

    /// A ride on one run, with its timetable times. A live run changes only how long the rider waits and rides: whether a
    /// time is live is decided when the trip is timed, never here.
    private func ride(_ leg: Leg, ready: Int32) -> TransitRide {
        let origin = days[leg.day].origin(in: network.calendar)
        var ride = Self.ride(network, pattern: leg.pattern, trip: leg.trip, day: days[leg.day], origin: origin, first: leg.first, last: leg.last,
                             ready: days[0].origin(in: network.calendar) + TimeInterval(ready))
        if leg.live >= 0 {
            ride.wait = Double(departs(leg, leg.first) - ready) / 60
            ride.minutes = Double(arrives(leg, leg.last) - departs(leg, leg.first)) / 60
        }
        return ride
    }

    static func ride(_ network: TransitNetwork, pattern index: Int, trip: Int, day: ServiceDay, origin: Date, first: Int, last: Int,
                     ready: Date?) -> TransitRide {
        let pattern = network.patterns[index], part = network.parts[pattern.part]
        let record = part.trip(trip)
        let calls = (first...last).map { position in
            let stop = network.stops[Int(network.patternStops[pattern.firstStop + position])]
            return StopCall(stop: stop.id, name: stop.name, spot: stop.spot,
                            arrives: origin.addingTimeInterval(TimeInterval(part.arrival(trip: trip, position))),
                            departs: origin.addingTimeInterval(TimeInterval(part.departure(trip: trip, position))))
        }
        let departs = calls[0].departs, arrives = calls[calls.count - 1].arrives
        let wait = ready.map { departs.timeIntervalSince($0) / 60 } ?? 0
        let minutes = arrives.timeIntervalSince(departs) / 60
        var path = calls.map(\.spot)
        if !pattern.bus, !record.approximateShape, let shape = part.shape(part.pattern(pattern.local), from: first, to: last), shape.count >= 2 {
            path = [calls[0].spot] + shape.dropFirst().dropLast() + [calls[calls.count - 1].spot]
        }
        let headsign = part.string(record.headsign)
        let from = network.stops[Int(network.patternStops[pattern.firstStop + first])]
        let to = network.stops[Int(network.patternStops[pattern.firstStop + last])]
        var ride = TransitRide(route: network.routes[pattern.route], toward: pattern.bus ? TransitMap.title(headsign) : headsign,
                               from: from, to: to, path: path, scheduledWait: wait, scheduled: minutes, wait: wait, minutes: minutes)
        ride.run = RunKey(part: part.part, generation: part.generation, day: day, trip: UInt32(trip), match: part.key(trip))
        ride.source = .scheduled
        ride.calls = calls
        ride.scheduledDeparts = departs
        ride.scheduledArrives = arrives
        return ride
    }
}
