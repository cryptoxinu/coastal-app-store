import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Deliberately decode only portable rider data. No pairing, controls, consent or phone settings.
struct BackupImport: Sendable {
    /// What one file may hold. An export too big for one is split to fit.
    static let byteLimit = 64 * 1024 * 1024, boardLimit = 256, rideLimit = 50_000
    enum Problem: Error { case invalid, changed }

    private struct File: Decodable {
        let version: Int
        let boards: [RiderArchive.Board]
        let setups: [WheelSetup]
        let rides: [RiderArchive.Recording]
        let trips: [TripRecord]?
        let savedPlaces: [SavedPlace]?
    }

    struct Preview: Equatable {
        let boards, setups, rides, trips, places, skipped: Int
        var empty: Bool { boards + setups + rides + trips + places == 0 }
    }

    private let imported: Preferences
    private let photos: [UUID: Data]
    private let routes: [RideRoute]
    private let logs: [RideLog]
    private let places: [SavedPlace]

    init(data: Data) throws {
        guard data.count <= Self.byteLimit else { throw Problem.invalid }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(File.self, from: data)
        let trips = file.trips ?? [], places = file.savedPlaces ?? []
        guard file.version == 1, file.boards.count <= Self.boardLimit, file.setups.count <= 1024,
              file.rides.count <= Self.rideLimit, trips.count <= 50_000,
              places.count <= SavedPlaceStore.limit, places.allSatisfy(\.valid),
              Set(places.map(\.id)).count == places.count,
              Set(file.rides.map(\.id)).count == file.rides.count,
              Set(trips.map(\.id)).count == trips.count,
              trips.allSatisfy({ $0.destination.count <= 512 && ($0.end ?? $0.start) >= $0.start }) else { throw Problem.invalid }
        var prefs = Preferences()
        prefs.setups = file.setups
        prefs.trips = trips
        var photos: [UUID: Data] = [:]
        for board in file.boards {
            var profile = BoardProfile(id: board.id, restored: true, reported: board.reportedModel,
                                       override: board.modelOverride, name: board.name, look: board.look,
                                       underneath: board.undersideFirst, activeSetup: board.activeSetup,
                                       reserve: board.reservePercent, tuning: board.calibration, startingRange: board.startingRange)
            if let data = board.photoPNG {
                guard profile.look.photoID != nil else { throw Problem.invalid }
                let photo = UUID()
                photos[photo] = try Self.photo(data)
                profile.look = .photo(photo)
            } else if profile.look.photoID != nil { throw Problem.invalid }
            if let mileage = board.mileage {
                guard BoardModel(rawValue: mileage.model) != nil, mileage.originSetup?.valid != false,
                      (0.2...5).contains(mileage.originFactor ?? 1) else { throw Problem.invalid }
                if prefs.mileage == nil { prefs.mileage = [:] }
                prefs.mileage?[profile.historyKey] = mileage
            }
            prefs.profiles.append(profile)
        }
        guard prefs.valid else { throw Problem.invalid }
        let boards = Set(prefs.profiles.map(\.id))
        var routes: [RideRoute] = []
        var logs: [RideLog] = []
        for item in file.rides {
            guard item.board.map(boards.contains) ?? true else { throw Problem.invalid }
            prefs.rides.append(try Ride(importing: item))
            if let points = item.route {
                guard points.count <= RouteSampler.maximumPoints else { throw Problem.invalid }
                let route = RideRoute(rideID: item.id, start: item.start, points: try points.map(RoutePoint.init(importing:)),
                                      finished: item.partialRoute == false, interrupted: item.partialRoute ?? true)
                routes.append(route)
            }
            if let log = item.log {
                guard log.rideID == item.id, log.validForImport else { throw Problem.invalid }
                logs.append(log)
            }
        }
        self.imported = prefs
        self.routes = routes
        self.logs = logs
        self.photos = photos
        self.places = places
    }

    private static func photo(_ data: Data) throws -> Data {
        guard data.count <= 12 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier, CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              (1...Int(BoardPhoto.maxSide)).contains(width), (1...Int(BoardPhoto.maxSide)).contains(height) else { throw Problem.invalid }
        guard CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil
        else { throw Problem.invalid }
        return data
    }

    private func additions<T: Identifiable>(_ incoming: [T], to existing: [T]) -> [T] {
        let ids = Set(existing.map(\.id))
        return incoming.filter { !ids.contains($0.id) }
    }

    func preview(in prefs: Preferences, saved: [SavedPlace] = []) -> Preview {
        let boards = additions(imported.profiles, to: prefs.profiles).count
        let setups = additions(imported.setups, to: prefs.setups).count
        let rides = additions(imported.rides, to: prefs.rides).count
        let trips = additions(imported.trips ?? [], to: prefs.trips ?? []).count
        let total = imported.profiles.count + imported.setups.count + imported.rides.count + (imported.trips?.count ?? 0) + places.count
        let new = saved.missing(from: places).count
        return Preview(boards: boards, setups: setups, rides: rides, trips: trips, places: new,
                       skipped: total - boards - setups - rides - trips - new)
    }

    /// Photos, routes and board logs can take many seconds to write, so they go to disk away from the screen. The rides
    /// that need them join the garage last, and only if nothing changed meanwhile.
    @MainActor
    func apply(to session: BoardSession, plan: PlanModel? = nil, preview expected: Preview, store: RouteStore) async throws {
        guard !expected.empty else { return }
        // Two at once would share files, and the one that failed would delete them.
        guard !session.importing else { throw Problem.changed }
        session.importing = true
        defer { session.importing = false }
        let saved = plan?.saved ?? []
        let new = try additions(to: session, saved: saved, preview: expected)
        let created = try await Task.detached(priority: .userInitiated) {
            try write(photos: new.photos, rides: new.rides, store: store)
        }.value
        do {
            try session.installGarage(try additions(to: session, saved: plan?.saved ?? [], preview: expected).prefs)
        } catch {
            for url in created { RouteStore.remove(url) }
            throw error
        }
        // Last, in a file of their own. If this fails, importing again brings only the places.
        if expected.places > 0 { try plan?.importSaved(places) }
    }

    /// The rider's garage with this backup's new items in it, and the files those items need.
    @MainActor
    private func additions(to session: BoardSession, saved: [SavedPlace], preview expected: Preview) throws
        -> (prefs: Preferences, photos: [UUID], rides: Set<UUID>) {
        var prefs = session.prefs
        guard session.canSwitchBoard, !session.demo, !session.historyUnavailable,
              expected == preview(in: prefs, saved: saved) else { throw Problem.changed }
        let profiles = additions(imported.profiles, to: prefs.profiles)
        prefs.profiles += profiles
        prefs.setups += additions(imported.setups, to: prefs.setups)
        prefs.trips = (prefs.trips ?? []) + additions(imported.trips ?? [], to: prefs.trips ?? [])
        let keys = Dictionary(uniqueKeysWithValues: prefs.profiles.map { ("profile:" + $0.id.uuidString, $0.historyKey) })
        let rides = additions(imported.rides, to: prefs.rides).map { ride in
            var copy = ride
            if let key = keys[ride.source] { copy.source = key }
            return copy
        }
        let ids = Set(rides.map(\.id))
        prefs.rides = (prefs.rides + rides).sorted { $0.start > $1.start }
        for profile in profiles {
            if let mileage = imported.mileage?[profile.historyKey] {
                if prefs.mileage == nil { prefs.mileage = [:] }
                prefs.mileage?[profile.historyKey] = mileage
            }
        }
        guard prefs.valid else { throw Problem.invalid }
        return (prefs, profiles.compactMap { $0.look.photoID }, ids)
    }

    /// Gives back the files it made. A failure leaves none of them behind.
    private func write(photos needed: [UUID], rides ids: Set<UUID>, store: RouteStore) throws -> [URL] {
        // A file already here stays as it is. It can outlive its ride when the ride list was damaged or an import was cut
        // short, and it mustn't stop the ride from coming back.
        var created: [URL] = []
        func save(_ url: URL, write: () throws -> Void) throws {
            guard !FileManager.default.fileExists(atPath: url.path) else { return }
            created.append(url)
            try write()
        }
        do {
            for photo in needed {
                guard let data = photos[photo] else { throw Problem.invalid }
                var url = BoardPhoto.file(photo)
                try save(url) {
                    try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    var values = URLResourceValues()
                    values.isExcludedFromBackup = true
                    try url.setResourceValues(values)
                }
            }
            for route in routes where ids.contains(route.rideID) {
                try save(store.url(for: route.rideID)) { try store.save(route) }
            }
            for log in logs where ids.contains(log.rideID) {
                try save(store.logURL(for: log.rideID)) { try store.save(log) }
            }
            return created
        } catch {
            for url in created { RouteStore.remove(url) }
            throw error
        }
    }
}

extension BoardSession {
    func restore(_ backup: BackupImport, plan: PlanModel? = nil, preview: BackupImport.Preview, store: RouteStore = .shared) async throws {
        try await backup.apply(to: self, plan: plan, preview: preview, store: store)
    }
}
