import Foundation

/// What a trip costs a careful rider, in minutes: the time until they arrive, with changes and effort counted as time.
/// It is the bench's own yardstick, never the planner's score, so a change to that score can't flatter itself.
enum RiderCost {
    static let change = 4.0, fare = 3.0, skate = 0.35, walk = 0.6

    static func of(minutes: Double, rides: Int, fares: Int, skate skated: Double, walk walked: Double) -> Double {
        minutes + change * Double(max(0, rides - 1)) + fare * Double(fares) + skate * skated + walk * walked
    }

    static func of(_ option: TripOption) -> Double {
        let walked = option.itinerary.moves.reduce(0) { $0 + ($1.walking ? $1.minutes : 0) }
        return of(minutes: option.minutes, rides: option.rides.count, fares: option.draft.extraFares, skate: option.skateMinutes, walk: walked)
    }
}

/// A plain search for the least `RiderCost`, written separately from the app's router and with no shortcuts: every stop in
/// reach, every run from the first one that can be caught, and every label no other beats on both time and cost.
struct Reference {
    struct Late { let part: Int; let trip: Int; let day: ServiceDay; let seconds: Int }
    struct Best { let cost: Double; let minutes: Double; let lines: [String] }
    private struct Label { let time: Int; let extra: Double; let lines: [String] }

    let network: TransitNetwork
    let skating: Bool
    let mph: Double
    let late: [Late]

    /// Street miles, round the water.
    static func miles(_ a: Spot, _ b: Spot) -> Double? { WaterMap.bundled.miles(from: a, to: b) }

    func best(from start: Spot, to end: Spot, at date: Date, rides: Int = 4) -> Best? {
        let day = ServiceDay(containing: date, calendar: network.calendar)
        let days = [day.adding(-1), day, day.adding(1)], origin = days[0].origin(in: network.calendar)
        let shifts = days.map { Int($0.origin(in: network.calendar).timeIntervalSince(origin)) }
        let slices = days.map(network.slice), start0 = Int(date.timeIntervalSince(origin))
        let effort = skating ? RiderCost.skate : RiderCost.walk
        func stairs(_ stop: Int) -> Int { network.stops[stop].bus ? 0 : TransitNetwork.stairs }
        func travel(_ miles: Double) -> Int { Int(miles / mph * 3600) }
        // A rider skates up to 1.5 miles to a train and 0.8 to a bus; on foot, 0.8 and 0.5.
        func reach(_ stop: Int) -> Double { network.stops[stop].bus ? (skating ? 0.8 : 0.5) : (skating ? 1.5 : 0.8) }
        func near(_ spot: Spot, exit: Bool) -> [(stop: Int, miles: Double)] {
            network.stops.indices.compactMap { stop in
                guard abs(network.stops[stop].spot.lat - spot.lat) < 0.03 else { return nil }
                let place = network.entrance(of: stop, from: spot, exit: exit)?.entrance.spot ?? network.stops[stop].spot
                return Self.miles(spot, place).flatMap { $0 <= reach(stop) ? (stop, $0) : nil }
            }
        }
        var ready = [[Label]](repeating: [], count: network.stops.count), reached = ready
        func add(_ label: Label, _ bag: inout [Label]) -> Bool {
            guard !bag.contains(where: { $0.time <= label.time && $0.extra <= label.extra + 0.01 }) else { return false }
            bag.removeAll { label.time <= $0.time && label.extra <= $0.extra }
            bag.append(label)
            return true
        }
        var marked = Set<Int>(), best: Best?
        for (stop, miles) in near(start, exit: false) where add(Label(time: start0 + travel(miles) + stairs(stop), extra: Double(travel(miles)) / 60 * effort, lines: []), &ready[stop]) {
            marked.insert(stop)
        }
        let exits = Dictionary(near(end, exit: true).map { ($0.stop, $0.miles) }, uniquingKeysWith: min)
        let lateTrips = Dictionary(grouping: late, by: \.part)
        for round in 0..<rides {
            var patterns: [Int: Int] = [:]
            for stop in marked { for entry in network.serving(stop) { patterns[Int(entry.pattern)] = min(patterns[Int(entry.pattern)] ?? .max, Int(entry.position)) } }
            var next = [Int: [Label]]()
            for (index, first) in patterns {
                let pattern = network.patterns[index], part = network.parts[pattern.part]
                let slow = lateTrips[pattern.part] ?? []
                func delay(_ trip: Int, _ day: Int) -> Int { slow.first { $0.trip == trip && $0.day == days[day] }?.seconds ?? 0 }
                var aboard: [(trip: Int, day: Int, delay: Int, extra: Double, lines: [String])] = []
                for position in first..<pattern.stopCount {
                    let stop = Int(network.patternStops[pattern.firstStop + position]), flags = network.patternFlags[pattern.firstStop + position]
                    if flags & Timetable.dropOffForbidden == 0 {
                        for run in aboard {
                            next[stop, default: []].append(Label(time: shifts[run.day] + part.arrival(trip: run.trip, position) + run.delay, extra: run.extra, lines: run.lines))
                        }
                    }
                    guard flags & Timetable.pickupForbidden == 0, marked.contains(stop) else { continue }
                    for label in ready[stop] {
                        let earliest = label.time + Int(TransitNetwork.boardingMargin)
                        var found: (trip: Int, day: Int, delay: Int, departs: Int)?
                        for day in days.indices {
                            var low = Int(slices[day].start[index])
                            let end = Int(slices[day].start[index + 1])
                            // Without a late run, the runs of a pattern leave every stop in order.
                            if slow.isEmpty {
                                var high = end
                                while low < high {
                                    let middle = (low + high) / 2
                                    if shifts[day] + part.departure(trip: Int(slices[day].trips[middle]), position) < earliest { low = middle + 1 } else { high = middle }
                                }
                            }
                            for at in low..<max(low, end) {
                                let trip = Int(slices[day].trips[at]), behind = slow.isEmpty ? 0 : delay(trip, day)
                                let departs = shifts[day] + part.departure(trip: trip, position) + behind
                                if departs >= earliest, departs < found?.departs ?? .max { found = (trip, day, behind, departs) }
                                if slow.isEmpty, departs >= earliest { break }
                            }
                        }
                        guard let found else { continue }
                        let extra = label.extra + (label.lines.isEmpty ? 0 : RiderCost.change)
                        guard !aboard.contains(where: { $0.trip == found.trip && $0.day == found.day && $0.extra <= extra }) else { continue }
                        aboard.append((found.trip, found.day, found.delay, extra, label.lines + [TransitMap.name(network.routes[pattern.route])]))
                    }
                }
            }
            var arrived = Set<Int>()
            for (stop, labels) in next {
                for label in labels.sorted(by: { $0.time < $1.time }) {
                    guard Double(label.time - start0) / 60 + label.extra < best?.cost ?? 240, add(label, &reached[stop]) else { continue }
                    arrived.insert(stop)
                    if let miles = exits[stop] {
                        let door = label.time + stairs(stop) + travel(miles), minutes = Double(door - start0) / 60
                        let cost = minutes + label.extra + Double(travel(miles)) / 60 * effort
                        if cost < best?.cost ?? .infinity { best = Best(cost: cost, minutes: minutes, lines: label.lines) }
                    }
                }
            }
            marked = []
            for stop in arrived {
                for label in reached[stop] where label.lines.count == round + 1 {
                    if add(Label(time: label.time + Int(network.change[stop]), extra: label.extra, lines: label.lines), &ready[stop]) { marked.insert(stop) }
                    for link in network.links(from: stop) where add(Label(time: label.time + Int(link.seconds), extra: label.extra, lines: label.lines), &ready[Int(link.to)]) {
                        marked.insert(Int(link.to))
                    }
                }
            }
        }
        return best
    }
}
