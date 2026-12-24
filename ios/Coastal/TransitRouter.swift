import Foundation

/// Timetable parts combined into one network, searched with RAPTOR (Delling, Pajor and Werneck, "Round-Based
/// Public Transit Routing", 2012). Built once per load and read-only after that, apart from the per-day trip lists,
/// which are built on first use under a lock. Uses Foundation only, so Tools/TransitBench can compile it alone.
final class TransitNetwork: @unchecked Sendable {
    struct PatternInfo: Sendable {
        let part: Int
        let local: Int
        let route: Int
        let direction: Int
        let firstTrip: Int
        let tripCount: Int
        let stopCount: Int
        /// Into `patternStops` and `patternFlags`.
        let firstStop: Int
        let bus: Bool
    }
    struct Link: Sendable {
        enum Kind: UInt8, Sendable { case station, walk, street }
        let to: Int32
        let seconds: Int32
        let kind: Kind
    }
    /// A skate or walk between two stations outside the subway.
    struct Hop: Sendable {
        let to: Int32
        let miles: Float
    }
    /// The active trips of each pattern on one service day, as local trip indices sorted by start.
    struct DaySlice: Sendable {
        let start: [Int32]
        let trips: [Int32]
    }
    private struct Cell: Hashable, Sendable { let x: Int; let y: Int }

    let parts: [Timetable]
    let stops: [TransitStop]
    let stopPart: [Int32]
    let stopBase: [Int]
    let routes: [String]
    let patterns: [PatternInfo]
    let patternStops: [Int32]
    let patternFlags: [UInt8]
    private let servingStart: [Int32]
    private let servingEntries: [(pattern: Int32, position: Int32)]
    private let linkStart: [Int32]
    private let links: [Link]
    /// The same links by where they end, for a search that runs backwards. `to` is where each starts.
    private let backStart: [Int32]
    private let backLinks: [Link]
    private let hopStart: [Int32]
    private let hopList: [Hop]
    let water: WaterMap
    /// Seconds to change lines without leaving a stop.
    let change: [Int32]
    private let grid: [Cell: [Int32]]
    private let stopIndex: [String: Int32]
    private let routePatterns: [String: [Int32]]
    /// Per part, (first trip, pattern) sorted by first trip, to find a trip's pattern.
    private let tripPatterns: [[(first: Int, pattern: Int32)]]

    private let lock = NSLock()
    private var slices: [(day: ServiceDay, slice: DaySlice)] = []
    /// How many days were read from the timetable, for tests: each reads every trip.
    private(set) var built = 0
    private var keyTables: [Int: [(key: UInt64, trip: UInt32)]] = [:]

    // Project rules, kept from the schedule planner.
    static let stairs = 120
    /// Seconds to reach the doors. A run leaving the moment the rider arrives is a missed run.
    static let boardingMargin = 45.0
    static let sameStationChange: Int32 = 180
    static let linkMiles = 0.25
    static let linkMPH = 3.0
    /// Street miles a rider skates from one station to another instead of changing trains.
    static let farthestHop = 1.2
    /// As many as one late trip touches: its search reads yesterday, today and tomorrow, and a ride boarded after
    /// midnight is re-timed from tomorrow, which reads the day after too.
    static let daysCached = 4

    let calendar: Calendar
    init(parts: [Timetable], calendar: Calendar = ServiceDay.calendar, water: WaterMap = .bundled) {
        self.calendar = calendar
        self.water = water
        self.parts = parts
        var stops: [TransitStop] = [], stopPart: [Int32] = [], stopBase: [Int] = []
        var routeIndex: [String: Int] = [:], routes: [String] = []
        var patterns: [PatternInfo] = [], patternStops: [Int32] = [], patternFlags: [UInt8] = []
        var tripPatterns: [[(first: Int, pattern: Int32)]] = []
        for (number, part) in parts.enumerated() {
            let base = stops.count
            stopBase.append(base)
            for index in 0..<part.stopCount {
                let stop = part.stop(index)
                stops.append(TransitStop(index: base + index, id: stop.id, name: stop.bus ? TransitMap.title(stop.name) : stop.name,
                                         spot: stop.spot, accessible: stop.accessible, bus: stop.bus))
                stopPart.append(Int32(number))
            }
            var local: [Int] = []
            for index in 0..<part.routeCount {
                let name = part.routeName(index)
                if routeIndex[name] == nil { routeIndex[name] = routes.count; routes.append(name) }
                local.append(routeIndex[name]!)
            }
            var byTrip: [(first: Int, pattern: Int32)] = []
            for index in 0..<part.patternCount {
                let pattern = part.pattern(index)
                byTrip.append((pattern.firstTrip, Int32(patterns.count)))
                patterns.append(PatternInfo(part: number, local: index, route: local[pattern.route], direction: pattern.direction,
                                            firstTrip: pattern.firstTrip, tripCount: pattern.tripCount, stopCount: pattern.stopCount,
                                            firstStop: patternStops.count, bus: part.part == .bus))
                for position in 0..<pattern.stopCount {
                    patternStops.append(Int32(base + part.patternStop(pattern, position)))
                    patternFlags.append(part.patternFlags(pattern, position))
                }
            }
            tripPatterns.append(byTrip.sorted { $0.first < $1.first })
        }
        self.stops = stops
        self.stopPart = stopPart
        self.stopBase = stopBase
        self.routes = routes
        self.patterns = patterns
        self.patternStops = patternStops
        self.patternFlags = patternFlags
        self.tripPatterns = tripPatterns

        var serving = [[(pattern: Int32, position: Int32)]](repeating: [], count: stops.count)
        var byRoute: [String: [Int32]] = [:]
        for (index, pattern) in patterns.enumerated() {
            for position in 0..<pattern.stopCount {
                serving[Int(patternStops[pattern.firstStop + position])].append((Int32(index), Int32(position)))
            }
            byRoute[routes[pattern.route], default: []].append(Int32(index))
        }
        routePatterns = byRoute
        var servingStart: [Int32] = [0], servingEntries: [(pattern: Int32, position: Int32)] = []
        for list in serving {
            servingEntries += list
            servingStart.append(Int32(servingEntries.count))
        }
        self.servingStart = servingStart
        self.servingEntries = servingEntries

        let grid = Dictionary(grouping: stops.indices.map(Int32.init)) { Self.cell(stops[Int($0)].spot) }
        self.grid = grid
        var stopIndex: [String: Int32] = [:]
        for stop in stops { stopIndex[Self.key(stop.id, bus: stop.bus)] = Int32(stop.index) }
        self.stopIndex = stopIndex

        // Changes and links: GTFS transfers, bus walks, and walks between the subway and buses.
        var change = stops.map { $0.bus ? Int32(0) : Self.sameStationChange }
        var table = [[Link]](repeating: [], count: stops.count)
        for (number, part) in parts.enumerated() {
            let base = stopBase[number]
            for index in 0..<part.transferCount {
                let transfer = part.transfer(index)
                let from = base + transfer.from, to = base + transfer.to
                if from == to {
                    change[from] = Int32(transfer.seconds)
                } else {
                    table[from].append(Link(to: Int32(to), seconds: Int32(transfer.seconds), kind: transfer.kind == 0 ? .station : .walk))
                }
            }
        }
        if parts.contains(where: { $0.part == .bus }) && parts.contains(where: { $0.part == .subway }) {
            for stop in stops where !stop.bus {
                for (target, miles) in Self.near(stop.spot, miles: Self.linkMiles, grid: grid, stops: stops, water: water) where stops[target].bus {
                    let seconds = Int32((miles / Self.linkMPH * 3600).rounded()) + Int32(Self.stairs)
                    table[stop.index].append(Link(to: Int32(target), seconds: seconds, kind: .street))
                    table[target].append(Link(to: Int32(stop.index), seconds: seconds, kind: .street))
                }
            }
        }
        self.change = change
        func flat<T>(_ table: [[T]]) -> (start: [Int32], items: [T]) {
            var start: [Int32] = [0], items: [T] = []
            for list in table {
                items += list
                start.append(Int32(items.count))
            }
            return (start, items)
        }
        (linkStart, links) = flat(table)
        var back = [[Link]](repeating: [], count: stops.count)
        for (from, list) in table.enumerated() {
            for link in list { back[Int(link.to)].append(Link(to: Int32(from), seconds: link.seconds, kind: link.kind)) }
        }
        (backStart, backLinks) = flat(back)
        (hopStart, hopList) = flat(stops.map { stop -> [Hop] in
            guard !stop.bus else { return [] }
            return Self.near(stop.spot, miles: Self.farthestHop, grid: grid, stops: stops, water: water, buses: false)
                .filter { $0.stop != stop.index }.map { Hop(to: Int32($0.stop), miles: Float($0.miles)) }
        })
    }

    static func key(_ id: String, bus: Bool) -> String { (bus ? "b:" : "s:") + id }

    func stop(id: String, bus: Bool) -> Int? { stopIndex[Self.key(id, bus: bus)].map(Int.init) }

    func patterns(ofRoute route: String) -> [Int32] { routePatterns[route] ?? [] }

    @inline(__always) func serving(_ stop: Int) -> ArraySlice<(pattern: Int32, position: Int32)> {
        servingEntries[Int(servingStart[stop])..<Int(servingStart[stop + 1])]
    }

    @inline(__always) func links(from stop: Int) -> ArraySlice<Link> { links[Int(linkStart[stop])..<Int(linkStart[stop + 1])] }

    @inline(__always) func links(to stop: Int) -> ArraySlice<Link> { backLinks[Int(backStart[stop])..<Int(backStart[stop + 1])] }

    /// Other stations within `farthestHop` by street, for a rider who leaves the subway between two trains.
    @inline(__always) func hops(from stop: Int) -> ArraySlice<Hop> { hopList[Int(hopStart[stop])..<Int(hopStart[stop + 1])] }

    /// The pattern holding a part's trip.
    func pattern(part: Int, trip: Int) -> Int? {
        let list = tripPatterns[part]
        var low = 0, high = list.count
        while low < high {
            let middle = (low + high) / 2
            if list[middle].first <= trip { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return nil }
        let pattern = Int(list[low - 1].pattern)
        return trip < patterns[pattern].firstTrip + patterns[pattern].tripCount ? pattern : nil
    }

    private static func cell(_ spot: Spot) -> Cell { Cell(x: Int((spot.lon * 100).rounded(.down)), y: Int((spot.lat * 100).rounded(.down))) }

    /// Street miles between two places, round the water. Where no bridge is known, the straight line stands.
    func street(_ from: Spot, _ to: Spot) -> Double { water.miles(from: from, to: to) ?? from.miles(to: to) * WaterMap.streets }

    /// Stops within a street distance, and not across water with no bridge near.
    private static func near(_ spot: Spot, miles: Double, grid: [Cell: [Int32]], stops: [TransitStop], water: WaterMap, buses: Bool = true)
        -> [(stop: Int, miles: Double)] {
        let home = cell(spot), span = Int((miles / 0.5).rounded(.up))
        var result: [(stop: Int, miles: Double)] = []
        for x in home.x - span...home.x + span {
            for y in home.y - span...home.y + span {
                for stop in grid[Cell(x: x, y: y)] ?? [] where buses || !stops[Int(stop)].bus {
                    let place = stops[Int(stop)].spot
                    guard spot.miles(to: place) * WaterMap.streets <= miles, let distance = water.miles(from: spot, to: place), distance <= miles else { continue }
                    result.append((Int(stop), distance))
                }
            }
        }
        return result
    }

    /// The stops within `miles` by street of each end of a trip. Stations are measured to their nearest entrance.
    func reach(from: Spot, to: Spot, miles: Double) -> TransitReach {
        func doors(_ spot: Spot, exit: Bool) -> [TransitReach.Door] {
            Self.near(spot, miles: miles, grid: grid, stops: stops, water: water).compactMap { stop, distance in
                let street = entrance(of: stop, from: spot, exit: exit)?.miles ?? distance
                return street <= miles ? TransitReach.Door(stop: stop, miles: street) : nil
            }
        }
        return TransitReach(access: doors(from, exit: false), exits: doors(to, exit: true))
    }

    /// The nearest entrance of a station that lets riders in (or out), with its street miles. Nil for buses and
    /// stations without entrance data, which use the station point.
    func entrance(of stop: Int, from spot: Spot, exit: Bool) -> (entrance: Entrance, miles: Double)? {
        guard !stops[stop].bus else { return nil }
        let part = Int(stopPart[stop])
        return parts[part].entrances(of: stop - stopBase[part]).filter { exit ? $0.exit : $0.entry }
            .map { ($0, street(spot, $0.spot)) }.min { $0.1 < $1.1 }
    }

    // MARK: Days

    /// Active trips per pattern on a service day. Kept for the last `daysCached` days asked for.
    func slice(_ day: ServiceDay) -> DaySlice {
        lock.lock()
        defer { lock.unlock() }
        if let found = slices.first(where: { $0.day == day }) { return found.slice }
        built += 1
        var start: [Int32] = [0], trips: [Int32] = []
        start.reserveCapacity(patterns.count + 1)
        let indices = parts.map { $0.dayIndex(day) }
        for pattern in patterns {
            if let index = indices[pattern.part] {
                let part = parts[pattern.part]
                for trip in pattern.firstTrip..<(pattern.firstTrip + pattern.tripCount)
                where part.runs(service: part.service(ofTrip: trip), dayIndex: index) {
                    trips.append(Int32(trip))
                }
            }
            start.append(Int32(trips.count))
        }
        let slice = DaySlice(start: start, trips: trips)
        slices.append((day, slice))
        if slices.count > Self.daysCached { slices.removeFirst() }
        return slice
    }

    // MARK: Live keys

    /// The trips of a part whose live key hashes to `key`, sorted for binary search and built on first use.
    func trips(part: Int, key: UInt64) -> [Int] {
        lock.lock()
        if keyTables[part] == nil {
            let timetable = parts[part]
            keyTables[part] = (0..<timetable.tripCount).map { (timetable.key($0), UInt32($0)) }.sorted { $0.key < $1.key }
        }
        let table = keyTables[part]!
        lock.unlock()
        var low = 0, high = table.count
        while low < high {
            let middle = (low + high) / 2
            if table[middle].key < key { low = middle + 1 } else { high = middle }
        }
        var result: [Int] = []
        while low < table.count, table[low].key == key {
            result.append(Int(table[low].trip))
            low += 1
        }
        return result
    }
}

extension TransitNetwork {
    /// A scheduled run of one pattern between two of its positions.
    struct Run: Sendable {
        let pattern: Int
        let trip: Int
        let day: ServiceDay
        let first: Int
        let last: Int
        let departs: Date
    }

    /// Where a pattern can be boarded at `from` and left later at `to`. Nil when it doesn't serve both in order.
    func positions(_ pattern: Int, from: Int, to: Int) -> (first: Int, last: Int)? {
        let info = patterns[pattern]
        for first in 0..<info.stopCount where Int(patternStops[info.firstStop + first]) == from {
            guard patternFlags[info.firstStop + first] & Timetable.pickupForbidden == 0 else { continue }
            for last in (first + 1)..<info.stopCount where Int(patternStops[info.firstStop + last]) == to {
                if patternFlags[info.firstStop + last] & Timetable.dropOffForbidden == 0 { return (first, last) }
            }
        }
        return nil
    }

    /// How far ahead of its timetable a bus is taken to run when telling apart two passes at one stop.
    static let busAhead: TimeInterval = 180

    /// Where one trip was boarded at `from` around `near`, and the first stop at `to` after it where a rider may get
    /// off. A loop passes a stop more than once. Buses run late far more than early, so the pass is the last one
    /// scheduled no more than `busAhead` after `near`, or the first, and the exit must follow that pass. Nil when that
    /// pass can't be boarded or no exit follows it: the other pass's exit isn't this ride's.
    func positions(_ pattern: Int, trip: Int, day: ServiceDay, from: Int, to: Int, near: Date) -> (first: Int, last: Int)? {
        let info = patterns[pattern], part = parts[info.part]
        let latest = near.timeIntervalSince(day.origin(in: calendar)) + Self.busAhead
        let passes = (0..<info.stopCount).filter { Int(patternStops[info.firstStop + $0]) == from }
        guard let first = passes.last(where: { Double(part.departure(trip: trip, $0)) <= latest }) ?? passes.first,
              patternFlags[info.firstStop + first] & Timetable.pickupForbidden == 0 else { return nil }
        let last = ((first + 1)..<info.stopCount).first {
            Int(patternStops[info.firstStop + $0]) == to && patternFlags[info.firstStop + $0] & Timetable.dropOffForbidden == 0
        }
        return last.map { (first, $0) }
    }

    /// The next scheduled runs of a route between two stops, leaving at or after `ready`, soonest first.
    func scheduled(route: String, from: Int, to: Int, after ready: Date, limit: Int) -> [Run] {
        let today = ServiceDay(containing: ready, calendar: calendar)
        var found: [Run] = []
        for index in patterns(ofRoute: route) {
            let pattern = Int(index)
            guard let (first, last) = positions(pattern, from: from, to: to) else { continue }
            let part = parts[patterns[pattern].part]
            for day in [today.adding(-1), today, today.adding(1)] {
                let slice = slice(day), origin = day.origin(in: calendar)
                let target = Int(ready.timeIntervalSince(origin).rounded(.up))
                var low = Int(slice.start[pattern]), high = Int(slice.start[pattern + 1])
                let end = high
                while low < high {
                    let middle = (low + high) / 2
                    if part.departure(trip: Int(slice.trips[middle]), first) < target { low = middle + 1 } else { high = middle }
                }
                for position in low..<min(end, low + limit) {
                    let trip = Int(slice.trips[position])
                    found.append(Run(pattern: pattern, trip: trip, day: day, first: first, last: last,
                                     departs: origin.addingTimeInterval(TimeInterval(part.departure(trip: trip, first)))))
                }
            }
        }
        return Array(found.sorted { $0.departs < $1.departs }.prefix(limit))
    }

    /// A run as a departure the rider can take, with its timetable calls.
    func departure(_ run: Run, source: TimeSource = .scheduled, fetched: Date? = nil) -> RideDeparture {
        let ride = TransitSearch.ride(self, pattern: run.pattern, trip: run.trip, day: run.day, origin: run.day.origin(in: calendar),
                                      first: run.first, last: run.last, ready: nil)
        return RideDeparture(departs: ride.calls[0].departs, arrives: ride.calls[ride.calls.count - 1].arrives, source: source,
                             route: ride.route, toward: ride.toward, run: ride.run, calls: ride.calls, fetched: fetched)
    }

    /// `scheduled`, by stop ids, as departures.
    func runs(route: String, from: String, to: String, bus: Bool, after ready: Date, limit: Int) -> [RideDeparture] {
        guard let from = stop(id: from, bus: bus), let to = stop(id: to, bus: bus) else { return [] }
        return scheduled(route: route, from: from, to: to, after: ready, limit: limit).map { departure($0) }
    }
}

extension TransitNetwork {
    /// A pattern's commonest headsign.
    func headsign(_ pattern: Int) -> String {
        let info = patterns[pattern], part = parts[info.part]
        return part.string(part.pattern(info.local).headsign)
    }
}
