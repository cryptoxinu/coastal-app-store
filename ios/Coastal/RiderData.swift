import ActivityKit
import Foundation
import UIKit
import UserNotifications

struct RiderData {
    let support: URL
    let caches: URL
    let defaults: UserDefaults
    let domain: String
    let temporary: URL
    let widget: URL?
    static let trial = "coastal.trial"

    /// Everything in the app defaults domain is removed on a full reset, including future keys.
    /// These are the files and the subset of keys to also remove when only rides are deleted.
    private enum Store {
        case support(String), cache(String), temporary(String), widget(String), key(String)
    }

    private static let history: [Store] = [
        .support("Rides.json"), .support("Rides-*.json"), .support("Rides.json.next"), .support("Rides-*.json.next"),
        .support("Rides.json.unreadable-*"), .support("Rides-*.json.unreadable-*"),
        .support("Routes"), .cache("RouteThumbnails"), .support("trip.json"),
        .support("Plan/transitComparisons.json"), .temporary("CoastalExport"), .widget("widget.json"),
        .key("inProgress"), .key("inProgressEnded"), .key(DeletedRides.key), .key(HeartRateInbox.legacyKey), .key("garageBackup-*"),
        .key("plan.promise"), .key("plan.checks"), .key("plan.timing.*"),
        .key(WatchPacketStore.latestKey), .key(WatchPacketStore.readingsKey), .key("widgetBoard")
    ]
    private static let other: [Store] = [
        .key(DashboardLayout.key),
        .support("Garage.open"), .support("Board-*.png"), .cache("Plan/recent.json"), .cache("Plan"),
        .support("Plan/places.json"), .support("Plan"), .support("Timetable")
    ] + RegionPack.all.map { .support($0.cache) }

    static func remove(_ file: URL) throws {
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile { return }
    }

    /// Only Coastal's own files. In particular, don't empty the system's Library or Caches directories.
    func erase(everything: Bool) throws {
        let keys = defaults.persistentDomain(forName: domain)?.keys.map { $0 } ?? []
        for store in Self.history + (everything ? Self.other : []) {
            switch store {
            case .support(let pattern) where pattern.contains("*"):
                let files: [URL]
                do { files = try FileManager.default.contentsOfDirectory(at: support, includingPropertiesForKeys: nil) }
                catch CocoaError.fileReadNoSuchFile { continue }
                for file in files where fnmatch(pattern, file.lastPathComponent, 0) == 0 { try Self.remove(file) }
            case .support(let path): try Self.remove(support.appending(path: path))
            case .cache(let path): try Self.remove(caches.appending(path: path))
            case .temporary(let path): try Self.remove(temporary.appending(path: path))
            case .widget(let path):
                if let widget { try Self.remove(widget.appending(path: path)) }
            case .key(let pattern):
                for key in keys where fnmatch(pattern, key, 0) == 0 { defaults.removeObject(forKey: key) }
            }
        }
        if everything { defaults.removePersistentDomain(forName: domain) }
    }
}

extension CoastalState {
    var canErase: Bool {
        session.canSwitchBoard && !session.importing && trips.guide == nil && !access.erasing && UIApplication.shared.isProtectedDataAvailable
    }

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
            try LegacyTransitHistory.remove(LegacyTransitHistory.file)
            RouteStore.shared.flush()
            RideAnalysisCache.removeAll()
            guard UIApplication.shared.isProtectedDataAvailable else { throw CocoaError(.fileWriteNoPermission) }
            if !everything {
                let garage = GarageStore(defaults: .standard)
                _ = garage.load()
                guard !garage.settingsUnavailable, !garage.blocked, !session.riderDataUnavailable else {
                    throw CocoaError(.fileReadNoPermission)
                }
                var kept = session.riderPreferences
                kept.rides = []
                kept.trips = nil
                kept.calibration = nil
                kept.calibrationHistory = nil
                kept.calibrationDismissals = nil
                try garage.save(kept)
            }
            try RiderData(support: .applicationSupportDirectory, caches: .cachesDirectory, defaults: .standard,
                          domain: domain, temporary: FileManager.default.temporaryDirectory,
                          widget: WidgetStore.shared.url?.deletingLastPathComponent()).erase(everything: everything)
            WidgetBridge.shared.forgetDisplay()
            promises.retire()
            session.retireStorage()
            if everything {
                UserDefaults.standard.removePersistentDomain(forName: RiderData.trial)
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
