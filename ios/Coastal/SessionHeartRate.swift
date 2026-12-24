import Foundation
import OSLog

extension BoardSession {
    /// Watch heart rate arrived, or the ride list changed. Demo rides are never matched, and a
    /// payload that arrives during the demo waits until the rider's own rides are back. With
    /// "Show heart rate" off, nothing is added, whatever the Watch sent before it heard.
    func receiveHeartRate(_ payload: WatchHeartRate?, store: RouteStore = .shared) {
        // Never deletes here: unreadable settings fall back to "off", which isn't the rider's choice.
        guard demo || prefs.watchLayout.showsHeartRate else { return }
        var inbox = HeartRateInbox(store: store)
        let arrived = heldHeartRate + (payload.map { [$0] } ?? [])
        guard !arrived.isEmpty || !inbox.pending.isEmpty else { return }
        var rides = demo ? [] : prefs.rides, changed = false
        // With the history locked, a deletion that was never saved looks like one that was: everything waits.
        let deleted = historyUnavailable ? [] : deletions.entries
        let items: [WatchHeartRate?] = arrived.isEmpty ? [nil] : arrived
        for item in items {
            if inbox.receive(item, rides: &rides, deleted: deleted, at: .now) { changed = true }
        }
        heldHeartRate = inbox.saved ? [] : Array(arrived.suffix(HeartRateInbox.capacity))
        if changed, !demo { prefs.rides = rides }
    }

    /// Runs once at launch, whether or not heart rate is on: readings kept inside rides would go into iPhone backups.
    func settleHeartRate(enabled: Bool, deletionDue: Bool, store: RouteStore = .shared, defaults: UserDefaults = .standard) {
        guard !deletionDue else { forgetHeartRate(store: store); return }
        migrateHeartRate(store: store, defaults: defaults)
        guard !enabled else { return }
        // A rider may still be reviewing a new policy. Expire old transfers without attaching any.
        var inbox = HeartRateInbox(store: store)
        inbox.expire(at: .now)
    }

    /// Moves heart rate that early lane builds kept in defaults into files: readings saved inside
    /// rides, and payloads still waiting for their ride. Runs at launch; does nothing once done.
    /// Never deletes a reading, whatever the settings say: only the rider's own request does (`forgetHeartRate`).
    func migrateHeartRate(store: RouteStore = .shared, defaults: UserDefaults = .standard) {
        guard !demo else { return }
        if let data = defaults.data(forKey: HeartRateInbox.legacyKey) {
            let waiting = (try? JSONDecoder().decode([WatchHeartRate].self, from: data)) ?? []
            do {
                if !waiting.isEmpty {
                    var merged = try store.loadHeartRateInbox()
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
            if let summary = HeartRateSummary(trace) {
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
    /// Returns false when some of the files are left.
    @discardableResult
    func forgetHeartRate(store: RouteStore = .shared) -> Bool {
        guard !demo else { return false }
        heldHeartRate = []
        let deleted = store.deleteAllHeartRates()
        if !deleted {
            message = SessionAlert(title: "Some heart rate readings couldn’t be deleted. Unlock your iPhone and reopen Coastal to retry.")
        }
        guard prefs.rides.contains(where: { $0.heartSummary != nil || $0.heartRate != nil }) else { return deleted }
        var rides = prefs.rides
        for index in rides.indices {
            rides[index].heartSummary = nil
            rides[index].heartRate = nil
        }
        prefs.rides = rides
        RideAnalysisCache.removeAll()
        return deleted
    }
}
