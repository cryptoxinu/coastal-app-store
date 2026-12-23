import Foundation

/// BART's route numbers and platforms differ from the line names and stations in Plan.
/// Resolve predictions through the same service day and trip key the router uses.
struct BARTTransit: LiveSource {
    let relay: RelayTransit
    var pollInterval: TimeInterval { relay.pollInterval }

    func update(_ live: LiveTransit, for rides: [TransitRide], at now: Date) async -> LiveTransit {
        var result = live.scheduledOnly(at: now)
        guard rides.contains(where: { LiveTransit.feed($0.route) == "bart" }),
              let map = live.schedule as? TransitMap, let response = await relay.get("bart"),
              let feed = Self.decode(response.data, map: map, now: now) else { return result }
        result.set(feed, for: "bart")
        return result
    }

    static func decode(_ data: Data, map: TransitMap, now: Date) -> SubwayFeed? {
        let message = ProtoReader([UInt8](data)[...])
        guard let stamp = message.message(1)?.number(3) else { return nil }
        let updated = Date(timeIntervalSince1970: Double(stamp))
        guard abs(updated.timeIntervalSince(now)) < LiveTransit.staleAfter else { return nil }
        var trains: [LiveTrain] = [], cancelled: [LiveTrain] = []
        let live = LiveTransit(schedule: map)
        let network = map.network
        let today = ServiceDay(containing: updated, calendar: network.calendar)
        let days = [today.adding(-1), today, today.adding(1)]
        var reader = message
        while let (field, value) = reader.next() {
            guard field == 2, case .bytes(let bytes) = value,
                  let update = ProtoReader(bytes).message(3), let descriptor = update.message(1),
                  let id = descriptor.text(1), !id.isEmpty else { continue }
            let start = descriptor.text(3)
            let candidates = days.filter { start == nil || start == String($0.value) }
            guard let found = live.match(id, part: .subway, days: candidates, near: updated),
                  let index = network.pattern(part: found.part, trip: found.trip) else { continue }
            let pattern = network.patterns[index], table = network.parts[found.part]
            let route = network.routes[pattern.route]
            guard LiveTransit.feed(route) == "bart" else { continue }
            let relationship = descriptor.number(4) ?? 0
            let date = String(found.day.value)
            if relationship == 3 {
                cancelled.append(LiveTrain(route: route, calls: [], trip: id, start: date))
                continue
            }
            guard relationship == 0 else { continue }
            let stations = (0..<pattern.stopCount).map { position in
                network.stops[Int(network.patternStops[pattern.firstStop + position])].id
            }
            let origin = found.day.origin(in: network.calendar)
            var calls: [LiveTrain.Call] = [], skipped = Set<String>(), last = -1
            var stops = update
            while let (field, value) = stops.next() {
                guard field == 2, case .bytes(let bytes) = value else { continue }
                let stop = ProtoReader(bytes)
                let station = stop.text(4).map { table.platforms[$0] ?? $0 }
                // Older bundled parts have no platform aliases. BART stop sequences start at zero.
                let sequence = stop.number(1).flatMap { Int(exactly: $0) }
                let position = station.flatMap { stations.firstIndex(of: $0) } ?? sequence
                guard let position, stations.indices.contains(position), position > last else { continue }
                if !table.platforms.isEmpty, let station, stations[position] != station { continue }
                last = position
                let name = stations[position]
                let status = stop.number(5) ?? 0
                if status == 1 { skipped.insert(name) }
                guard status == 0 else { continue }
                let arrival = time(stop.message(2), scheduled: origin + Double(table.arrival(trip: found.trip, position)))
                let departure = time(stop.message(3), scheduled: origin + Double(table.departure(trip: found.trip, position)))
                guard let arrives = arrival ?? departure, let departs = departure ?? arrival, arrives <= departs,
                      arrives >= calls.last?.departs ?? .distantPast else { continue }
                calls.append(.init(stop: name, arrives: arrives, departs: departs))
            }
            if !skipped.isEmpty || calls.count >= 2 {
                trains.append(LiveTrain(route: route, calls: calls, trip: id, start: date, skipped: skipped))
            }
        }
        guard !trains.isEmpty || !cancelled.isEmpty else { return nil }
        return SubwayFeed(updated: updated, trains: trains, cancelled: cancelled)
    }

    private static func time(_ event: ProtoReader?, scheduled: Date) -> Date? {
        if let stamp = event?.number(2) {
            let date = Date(timeIntervalSince1970: Double(stamp))
            return abs(date.timeIntervalSince(scheduled)) < LiveTransit.tripSpan ? date : nil
        }
        guard let raw = event?.number(1) else { return nil }
        let delay = Double(Int32(truncatingIfNeeded: raw))
        return abs(delay) < LiveTransit.tripSpan ? scheduled + delay : nil
    }
}
