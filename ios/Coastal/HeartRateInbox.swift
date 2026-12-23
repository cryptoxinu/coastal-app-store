import Foundation
import OSLog

/// Attaches Watch heart rate to the ride it belongs to. The Watch sends once, when its workout
/// ends, which can be before or after iPhone saves the ride, so unmatched payloads wait for up
/// to two days and are matched again whenever the ride list changes.
///
/// Heart rate is health data. Readings and waiting payloads are files in the route folder,
/// excluded from backup; the ride itself keeps only a `HeartRateSummary`.
struct HeartRateInbox {
    /// Where early lane builds kept waiting payloads. Removed by `BoardSession.migrateHeartRate()`.
    static let legacyKey = "coastal.heartRateInbox"
    static let maximumAge = DeletedRides.keptFor
    static let capacity = 4
    /// A Watch that knew the phone ride's start names it to within this.
    static let startTolerance: TimeInterval = 2
    /// Without a named ride, the workout must overlap the ride by this much, or by half of it.
    static let minimumOverlap: TimeInterval = 60
    /// Readings this close outside the ride still belong to it.
    static let edge: TimeInterval = 10

    private let store: RouteStore
    private(set) var pending: [WatchHeartRate]

    init(store: RouteStore = .shared) {
        self.store = store
        pending = store.loadHeartRateInbox()
    }

    /// Attaches what it can to `rides`, writing each ride's file, and keeps what may still match.
    /// Heart rate of a ride in `deleted` goes. Returns whether any ride changed.
    @discardableResult
    mutating func receive(_ payload: WatchHeartRate?, rides: inout [Ride], deleted: [DeletedRides.Entry] = [], at now: Date) -> Bool {
        var queue = pending
        if let payload, !queue.contains(payload) { queue.append(payload) }
        var changed = false
        var left: [WatchHeartRate] = []
        for item in queue where now.timeIntervalSince(item.trace.end) < Self.maximumAge {
            switch Self.attach(item, to: &rides, deleted: deleted, store: store) {
            case .attached: changed = true
            case .wait: left.append(item)
            case .drop: break
            }
        }
        update(Array(left.suffix(Self.capacity)))
        return changed
    }

    mutating func expire(at now: Date) {
        update(pending.filter { now.timeIntervalSince($0.trace.end) < Self.maximumAge })
    }

    /// Drops what can only belong to a deleted ride. Attaches nothing, so it needs no health choice.
    /// False when that couldn't be saved.
    mutating func purge(rides: [Ride], deleted: [DeletedRides.Entry]) -> Bool {
        update(pending.filter { Self.match($0, in: rides, deleted: deleted) != .drop })
    }

    @discardableResult
    private mutating func update(_ kept: [WatchHeartRate]) -> Bool {
        guard kept != pending else { return true }
        do {
            try store.saveHeartRateInbox(kept)
            pending = kept
            return true
        } catch {
            Logger(subsystem: "Coastal", category: "Watch").error("Heart rate inbox not saved, code \((error as NSError).code).")
            return false
        }
    }

    enum Match: Equatable {
        case ride(Int)
        /// Its ride may not be saved yet.
        case wait
        /// It can never attach: its ride already has heart rate or was deleted, or no readings fall inside it.
        case drop
    }

    enum Outcome: Equatable { case attached, wait, drop }

    /// Writes the trimmed readings to the ride's file, then records the summary on the ride.
    /// A failed write leaves the payload waiting for another try.
    static func attach(_ payload: WatchHeartRate, to rides: inout [Ride], deleted: [DeletedRides.Entry] = [], store: RouteStore) -> Outcome {
        let index: Int
        switch match(payload, in: rides, deleted: deleted) {
        case .wait: return .wait
        case .drop: return .drop
        case .ride(let found): index = found
        }
        let ride = rides[index]
        let window = ride.start.addingTimeInterval(-edge)...max(ride.start, ride.end).addingTimeInterval(edge)
        guard let trace = payload.trace.trimmed(to: window), let summary = HeartRateSummary(trace) else { return .drop }
        do { try store.save(trace, for: ride.id) }
        catch {
            Logger(subsystem: "Coastal", category: "Watch").error("Heart rate file not saved, code \((error as NSError).code).")
            return .wait
        }
        rides[index].heartSummary = summary
        return .attached
    }

    /// A payload that names its iPhone ride goes to that ride only, so a still-recording ride
    /// never loses its heart rate to an earlier one that overlaps the workout. Without a name,
    /// the largest overlap wins. A ride that already has heart rate keeps it.
    static func match(_ payload: WatchHeartRate, in rides: [Ride], deleted: [DeletedRides.Entry] = []) -> Match {
        let own = rides.indices.filter { rides[$0].source != "demo" }
        if let named = payload.rideStart {
            guard let index = own.first(where: { abs(rides[$0].start.timeIntervalSince(named)) <= startTolerance })
            else { return deleted.contains { abs($0.start.timeIntervalSince(named)) <= startTolerance } ? .drop : .wait }
            return rides[index].heartSummary == nil ? .ride(index) : .drop
        }
        let trace = payload.trace
        func overlap(_ start: Date, _ end: Date) -> TimeInterval? {
            let shared = min(end, trace.end).timeIntervalSince(max(start, trace.start))
            return shared > 0 && shared >= min(minimumOverlap, end.timeIntervalSince(start) / 2) ? shared : nil
        }
        let scored = own.filter { rides[$0].heartSummary == nil }.compactMap { index in
            overlap(rides[index].start, rides[index].end).map { (index, $0) }
        }
        if let best = scored.max(by: { $0.1 < $1.1 }) { return .ride(best.0) }
        return deleted.contains { overlap($0.start, $0.end) != nil } ? .drop : .wait
    }
}

extension BoardSession {
    /// Watch heart rate arrived, or the ride list changed. Demo rides are never matched, and a
    /// payload that arrives during the demo waits until the rider's own rides are back. With
    /// "Show heart rate" off, nothing is added, whatever the Watch sent before it heard.
    func receiveHeartRate(_ payload: WatchHeartRate?, store: RouteStore = .shared) {
        // Never deletes here: unreadable settings fall back to "off", which isn't the rider's choice.
        guard demo || prefs.watchLayout.showsHeartRate else { return }
        var inbox = HeartRateInbox(store: store)
        guard payload != nil || !inbox.pending.isEmpty else { return }
        var rides = demo ? [] : prefs.rides
        if inbox.receive(payload, rides: &rides, deleted: deletions.entries, at: .now), !demo { prefs.rides = rides }
    }

    /// Drops heart rate still waiting for a deleted ride: with the deletion, and at launch in case a kill came between.
    /// Returns false when some is left.
    @discardableResult
    func forgetWaitingHeartRate(store: RouteStore = .shared) -> Bool {
        guard !demo else { return true }
        var inbox = HeartRateInbox(store: store)
        return inbox.purge(rides: prefs.rides, deleted: deletions.entries)
    }

    /// Moves heart rate that early lane builds kept in defaults into files: readings saved inside
    /// rides, and payloads still waiting for their ride. Runs at launch; does nothing once done.
    func migrateHeartRate(store: RouteStore = .shared, defaults: UserDefaults = .standard) {
        guard !demo else { return }
        if let data = defaults.data(forKey: HeartRateInbox.legacyKey) {
            let waiting = (try? JSONDecoder().decode([WatchHeartRate].self, from: data)) ?? []
            do {
                if prefs.watchLayout.showsHeartRate, !waiting.isEmpty {
                    var merged = store.loadHeartRateInbox()
                    for payload in waiting where !merged.contains(payload) { merged.append(payload) }
                    try store.saveHeartRateInbox(Array(merged.suffix(HeartRateInbox.capacity)))
                }
                defaults.removeObject(forKey: HeartRateInbox.legacyKey)
            } catch {
                Logger(subsystem: "Coastal", category: "Watch").error("Heart rate inbox not moved, code \((error as NSError).code).")
            }
        }
        guard prefs.rides.contains(where: { $0.heartRate != nil }) else { return }
        var rides = prefs.rides
        for index in rides.indices {
            guard let trace = rides[index].heartRate else { continue }
            if prefs.watchLayout.showsHeartRate, let summary = HeartRateSummary(trace) {
                do { try store.save(trace, for: rides[index].id) }
                catch {
                    // Keep it in the ride and try again next launch rather than lose it.
                    Logger(subsystem: "Coastal", category: "Watch").error("Heart rate not moved, code \((error as NSError).code).")
                    continue
                }
                rides[index].heartSummary = summary
            }
            rides[index].heartRate = nil
        }
        prefs.rides = rides
    }

    /// "Show heart rate" was turned off: delete every heart rate file, anything waiting, and the
    /// summaries in the rides. Routes and ride stats stay.
    func forgetHeartRate(store: RouteStore = .shared) {
        guard !demo else { return }
        if !store.deleteAllHeartRates() {
            message = SessionAlert(title: "Some heart rate readings couldn’t be deleted. Unlock your iPhone and reopen Coastal to retry.")
        }
        guard prefs.rides.contains(where: { $0.heartSummary != nil || $0.heartRate != nil }) else { return }
        var rides = prefs.rides
        for index in rides.indices {
            rides[index].heartSummary = nil
            rides[index].heartRate = nil
        }
        prefs.rides = rides
        RideAnalysisCache.removeAll()
    }
}
