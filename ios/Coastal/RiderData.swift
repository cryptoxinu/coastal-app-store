import ActivityKit
import Foundation
import UserNotifications

struct RiderData {
    let support: URL
    let caches: URL
    let defaults: UserDefaults
    let domain: String

    static func remove(_ file: URL) throws {
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile { return }
    }

    /// Only Coastal's own files. In particular, don't empty the system's Library or Caches directories.
    func erase(everything: Bool) throws {
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: nil) }
        catch CocoaError.fileReadNoSuchFile { files = [] }
        for file in files {
            let name = file.lastPathComponent
            let history = name == "Rides.json" || name.hasPrefix("Rides.json.unreadable-")
            let photo = name.hasPrefix("Board-") && name.hasSuffix(".png")
            if history || (everything && photo) { try Self.remove(file) }
        }
        for name in ["Routes", "trip.json", "Plan/transitComparisons.json"] {
            try Self.remove(support.appending(path: name))
        }
        try Self.remove(caches.appending(path: "RouteThumbnails"))
        if everything {
            for name in Set(RegionPack.all.map(\.cache) + ["Timetable", "Plan"]) {
                try Self.remove(support.appending(path: name))
            }
            try Self.remove(caches.appending(path: "Plan"))
            defaults.removePersistentDomain(forName: domain)
        } else {
            let keys = defaults.persistentDomain(forName: domain)?.keys.map { $0 } ?? []
            for key in keys where key.hasPrefix("plan.timing.") || key.hasPrefix("garageBackup-")
                || ["inProgress", HeartRateInbox.legacyKey, "plan.promise", "plan.checks",
                    WatchPacketStore.latestKey, WatchPacketStore.readingsKey].contains(key) {
                defaults.removeObject(forKey: key)
            }
        }
    }
}

extension CoastalState {
    var canErase: Bool { session.canSwitchBoard && trips.guide == nil && !access.erasing }

    /// The caller replaces this state on success. Keep the old callbacks silent until then.
    func erase(everything: Bool) async throws {
        guard canErase, let domain = Bundle.main.bundleIdentifier else { throw CocoaError(.fileWriteUnknown) }
        access.erasing = true
        do {
            plan.close()
            if !session.demo { session.disconnect() }
            if everything {
                ScheduleStatus.shared.clearForDeletion()
                for pack in RegionPack.all { await pack.store.stopForDeletion() }
                await BestForecast.shared.clearForDeletion()
                await AppleTransitLimit.shared.clearForDeletion()
                URLCache.shared.removeAllCachedResponses()
            }
            for item in Activity<RideAttributes>.activities { await item.end(nil, dismissalPolicy: .immediate) }
            for item in Activity<TripAttributes>.activities { await item.end(nil, dismissalPolicy: .immediate) }
            let center = UNUserNotificationCenter.current()
            if everything { center.removeAllPendingNotificationRequests() }
            center.removeAllDeliveredNotifications()

            TripStore.shared.flush()
            try TransitComparisons.shared.removeAll()
            try RouteStore.shared.eraseRecordings()
            RideAnalysisCache.removeAll()
            try WidgetBridge.shared.clearForDeletion()
            try RiderData(support: .applicationSupportDirectory, caches: .cachesDirectory, defaults: .standard,
                          domain: domain).erase(everything: everything)
            if !everything {
                var kept = session.riderPreferences
                kept.trips = nil
                kept.calibration = nil
                kept.calibrationHistory = nil
                kept.calibrationDismissals = nil
                UserDefaults.standard.set(try JSONEncoder().encode(kept), forKey: "garage")
            }
            promises.retire()
            session.retireStorage()
            if everything {
                UserDefaults.standard.removePersistentDomain(forName: "coastal.trial")
                BoardPhoto.cancelImports()
            }
            watch.retireForDeletion()
            WatchReset.record(.now)
        } catch {
            access.erasing = false
            throw error
        }
    }
}
