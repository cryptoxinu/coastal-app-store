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
    /// The file is there but can't be read now, so it's neither replaced nor called empty.
    private let locked: Bool
    /// False once something couldn't be saved.
    private(set) var saved = true

    init(store: RouteStore = .shared) {
        self.store = store
        do {
            pending = try store.loadHeartRateInbox()
            locked = false
        } catch {
            pending = []
            // Damaged readings never come back, so that file goes. Any other failure passes.
            locked = error as? RouteStoreError != .corrupt || (try? store.saveHeartRateInbox([])) == nil
            Logger(subsystem: "Coastal", category: "Watch").error("Heart rate inbox not read, code \((error as NSError).code).")
        }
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
        guard !locked else {
            saved = false
            return false
        }
        guard kept != pending else { return true }
        do {
            try store.saveHeartRateInbox(kept)
            pending = kept
            return true
        } catch {
            Logger(subsystem: "Coastal", category: "Watch").error("Heart rate inbox not saved, code \((error as NSError).code).")
            saved = false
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
    /// Drops heart rate still waiting for a deleted ride: with the deletion, and once the history opens at launch, in
    /// case a kill came between. Returns false when some is left.
    func forgetWaitingHeartRate(store: RouteStore = .shared) -> Bool {
        guard !demo else { return true }
        heldHeartRate.removeAll { HeartRateInbox.match($0, in: prefs.rides, deleted: deletions.entries) == .drop }
        var inbox = HeartRateInbox(store: store)
        return inbox.purge(rides: prefs.rides, deleted: deletions.entries)
    }
}
