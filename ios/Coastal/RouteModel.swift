import CoreLocation
import Foundation
import OSLog

/// One kept GPS fix plus the board readings at that moment. Stored only on this iPhone.
struct RoutePoint: Codable, Equatable, Sendable {
    var time: Date
    var latitude: Double
    var longitude: Double
    /// Meters above sea level, kept only with a usable vertical accuracy.
    var altitude: Double?
    var verticalAccuracy: Double?
    var horizontalAccuracy: Double
    /// Core Location ground speed in m/s, when valid.
    var gpsSpeed: Double?
    var battery: Int?
    /// Calibrated board speed in mph.
    var boardMPH: Double?
    /// "Motor output (raw)": unverified units, used only as a relative weight.
    var power: Int?
    var mode: Int?

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

    func meters(to other: RoutePoint) -> Double { location.distance(from: other.location) }

    /// Initial bearing in degrees from this point to `other`.
    func bearing(to other: RoutePoint) -> Double {
        let lat1 = latitude * .pi / 180, lat2 = other.latitude * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    private enum CodingKeys: String, CodingKey {
        case time = "t", latitude = "la", longitude = "lo", altitude = "al", verticalAccuracy = "va"
        case horizontalAccuracy = "ha", gpsSpeed = "s", battery = "b", boardMPH = "v", power = "p", mode = "m"
    }
}

/// A ride's route file. `finished` stays false until the ride ends normally, so a
/// checkpoint left by a crash or kill shows as a partial route.
struct RideRoute: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version = Self.currentVersion
    var rideID: UUID
    var start: Date
    var points: [RoutePoint] = []
    var finished = false
    var interrupted = false

    var partial: Bool { !finished || interrupted }
}

/// Keeps a point when the rider moved, time passed, the heading turned or the charge changed.
struct RouteSampler {
    static let minimumMeters = 5.0
    static let minimumSeconds = 5.0
    static let turnDegrees = 30.0
    static let turnMeters = 2.0
    static let maximumPoints = 20_000
    /// GPS fixes faster than this are jumps. Matches GPSRideTrack.
    static let maximumMetersPerSecond = 23.0

    private(set) var kept: [RoutePoint] = []

    init(kept: [RoutePoint] = []) { self.kept = kept }

    /// Applies Coastal's GPS quality thresholds (shared with GPSRideTrack) before sampling.
    static func usable(_ fix: CLLocation, rideStart: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(fix.timestamp)
        return fix.timestamp >= rideStart && fix.timestamp <= now && age <= GPSRideTrack.maximumFixAge
            && (0...GPSRideTrack.maximumHorizontalAccuracy).contains(fix.horizontalAccuracy)
            && CLLocationCoordinate2DIsValid(fix.coordinate)
    }

    @discardableResult
    mutating func consider(_ point: RoutePoint) -> Bool {
        guard let last = kept.last else { kept.append(point); return true }
        let seconds = point.time.timeIntervalSince(last.time)
        guard seconds > 0 else { return false }
        let meters = point.meters(to: last)
        guard meters / seconds <= Self.maximumMetersPerSecond else { return false }
        var keep = meters >= Self.minimumMeters || seconds >= Self.minimumSeconds
        if !keep, point.battery != nil, point.battery != last.battery { keep = true }
        if !keep, meters >= Self.turnMeters, kept.count >= 2 {
            let before = kept[kept.count - 2].bearing(to: last)
            let after = last.bearing(to: point)
            let turn = abs((after - before + 540).truncatingRemainder(dividingBy: 360) - 180)
            keep = turn >= Self.turnDegrees
        }
        guard keep else { return false }
        kept.append(point)
        if kept.count > Self.maximumPoints { thin() }
        return true
    }

    /// Halves the interior points, keeping the first and last, and every charge change.
    private mutating func thin() {
        guard kept.count > 2 else { return }
        var result = [kept[0]]
        for index in 1..<(kept.count - 1) {
            let point = kept[index]
            if index.isMultiple(of: 2) || point.battery != result.last?.battery { result.append(point) }
        }
        result.append(kept[kept.count - 1])
        kept = result
    }
}

enum RouteStoreError: Error, Equatable {
    case corrupt
    case mismatchedRide
    /// An append found no journal to add to, so the next checkpoint must write the whole ride again.
    case journalMissing
}

/// What a ride checkpoint adds: the route points, board readings and GPS samples kept since the last one. One JSON
/// line each, appended to `<ride>.journal`, so a checkpoint costs what it adds instead of the whole ride so far.
/// The first line, and any line written after thinning, holds everything, and replaces the journal.
struct RideChunk: Codable, Equatable, Sendable {
    var rideID: UUID
    var start: Date
    var points: [RoutePoint] = []
    var board: [BoardSample] = []
    var gps: [GPSSpeedSample] = []

    private enum CodingKeys: String, CodingKey { case rideID = "r", start = "s", points = "p", board = "b", gps = "g" }
}

/// Route files live in Application Support/Routes/<ride-uuid>.json, outside the
/// "garage" defaults blob. They are excluded from backup so routes never leave the phone.
final class RouteStore: Sendable {
    static let shared = RouteStore(
        directory: URL.applicationSupportDirectory.appending(path: "Routes", directoryHint: .isDirectory),
        thumbnails: URL.cachesDirectory.appending(path: "RouteThumbnails", directoryHint: .isDirectory))

    let directory: URL
    let thumbnails: URL
    private let queue = DispatchQueue(label: "Coastal.RouteStore")

    init(directory: URL, thumbnails: URL) {
        self.directory = directory
        self.thumbnails = thumbnails
    }

    func url(for id: UUID) -> URL { directory.appending(path: id.uuidString + ".json") }
    /// Board telemetry without coordinates. Kept when only the route is deleted.
    func logURL(for id: UUID) -> URL { directory.appending(path: id.uuidString + ".log.json") }
    func thumbnailURL(for id: UUID) -> URL { thumbnails.appending(path: id.uuidString + ".png") }
    /// Apple Watch heart rate. Health data, so it stays here, excluded from backup, rather than
    /// in the "garage" defaults blob, which iCloud and computer backups include.
    func heartRateURL(for id: UUID) -> URL { directory.appending(path: id.uuidString + Self.heartRateSuffix) }
    /// The recording ride's checkpoints. Removed once its final files are saved, or rebuilt into them at launch.
    func journalURL(for id: UUID) -> URL { directory.appending(path: id.uuidString + Self.journalSuffix) }
    static let journalSuffix = ".journal"
    /// Watch heart rate waiting for its ride to be saved.
    var heartRateInboxURL: URL { directory.appending(path: "heart-rate-inbox.json") }
    static let heartRateSuffix = ".heart.json"
    func exists(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: url(for: id).path) }

    /// Writes synchronously, after any queued checkpoint.
    func save(_ route: RideRoute) throws {
        try queue.sync { try write(route, to: url(for: route.rideID)) }
    }

    func save(_ log: RideLog) throws {
        try queue.sync { try write(log, to: logURL(for: log.rideID)) }
    }

    func save(_ heartRate: HeartRateTrace, for id: UUID) throws {
        try queue.sync {
            try write(heartRate, to: heartRateURL(for: id))
            try Self.excludeFromBackup(heartRateURL(for: id))
        }
    }

    /// Returns nil when the ride has no heart rate. Throws `.corrupt` for an unreadable file.
    func loadHeartRate(_ id: UUID) throws -> HeartRateTrace? {
        try read(HeartRateTrace.self, from: heartRateURL(for: id))
    }

    func saveHeartRateInbox(_ pending: [WatchHeartRate]) throws {
        try queue.sync {
            if pending.isEmpty {
                guard Self.remove(heartRateInboxURL) else { throw CocoaError(.fileWriteNoPermission) }
                return
            }
            try write(pending, to: heartRateInboxURL)
            try Self.excludeFromBackup(heartRateInboxURL)
        }
    }

    /// Empty without a file. Throws when the file is there and can't be read: that isn't the same as nothing waiting.
    func loadHeartRateInbox() throws -> [WatchHeartRate] {
        try read([WatchHeartRate].self, from: heartRateInboxURL) ?? []
    }

    /// Removes every heart rate file and anything waiting to attach, when the rider turns
    /// heart rate off. Routes and board telemetry stay.
    func deleteAllHeartRates() -> Bool {
        queue.sync {
            let names: [String]
            do { names = try FileManager.default.contentsOfDirectory(atPath: directory.path) }
            catch CocoaError.fileReadNoSuchFile { return true }
            catch {
                Self.logger.error("Could not list heart rate files, code \((error as NSError).code).")
                return false
            }
            var removed = Self.remove(heartRateInboxURL)
            for name in names where name.hasSuffix(Self.heartRateSuffix) {
                if !Self.remove(directory.appending(path: name)) { removed = false }
            }
            return removed
        }
    }

    /// Adds a checkpoint to the ride's journal in the background, in call order. Returns at once. `replacing` starts
    /// the journal over with this chunk, which must then hold the whole ride so far.
    func journalLater(_ chunk: RideChunk, replacing: Bool, failed: @escaping @Sendable (Error) -> Void) {
        queue.async { [self] in
            do { try appendJournal(chunk, replacing: replacing) } catch { failed(error) }
        }
    }

    private func appendJournal(_ chunk: RideChunk, replacing: Bool) throws {
        try Self.prepare(directory)
        var line = try Self.encoder.encode(chunk)
        line.append(0x0A)
        let file = journalURL(for: chunk.rideID)
        if replacing {
            // Rides record with the phone locked, so the file must stay writable after first unlock.
            try line.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return
        }
        guard FileManager.default.fileExists(atPath: file.path) else { throw RouteStoreError.journalMissing }
        let handle = try FileHandle(forWritingTo: file)
        defer {
            do { try handle.close() } catch { Self.logger.error("Ride journal close failed, code \((error as NSError).code).") }
        }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }

    /// Removes a journal once the ride's final files are saved.
    func removeJournal(_ id: UUID) {
        queue.sync { _ = Self.remove(journalURL(for: id)) }
    }

    /// At launch: rebuilds the route and log files of every ride that ended without its final save, such as a kill
    /// mid-ride, from its journal, then removes the journal. The rebuilt route stays partial. Returns the rides rebuilt.
    @discardableResult
    func recoverJournals() -> [UUID] {
        // On the queue, after any write still pending.
        let names = queue.sync { (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] }
        let ids = names.compactMap { name in
            name.hasSuffix(Self.journalSuffix) ? UUID(uuidString: String(name.dropLast(Self.journalSuffix.count))) : nil
        }
        return ids.filter { id in
            queue.sync {
                do { return try recoverJournal(id) } catch {
                    Self.logger.error("Ride journal recovery failed, code \((error as NSError).code).")
                    return false
                }
            }
        }
    }

    private func recoverJournal(_ id: UUID) throws -> Bool {
        let file = journalURL(for: id)
        let data = try Data(contentsOf: file)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var route: RideRoute?
        var log: RideLog?
        var skipped = 0
        // A kill can cut the last line short. Every complete line still counts.
        for line in data.split(separator: 0x0A) {
            guard let chunk = try? decoder.decode(RideChunk.self, from: line), chunk.rideID == id else { skipped += 1; continue }
            route = route ?? RideRoute(rideID: id, start: chunk.start)
            log = log ?? RideLog(rideID: id, start: chunk.start)
            route?.points += chunk.points
            log?.board += chunk.board
            log?.gps += chunk.gps
        }
        if skipped > 0 { Self.logger.notice("Ride journal had \(skipped) unreadable lines.") }
        // The route and the log are saved one after the other, so either can be the only one that finished. A finished
        // file is complete and stays. The other is rebuilt from here.
        func saved<T: Decodable>(_ type: T.Type, _ file: URL) -> T? {
            (try? Data(contentsOf: file)).flatMap { try? decoder.decode(type, from: $0) }
        }
        var rebuilt = false
        if let route, !route.points.isEmpty, saved(RideRoute.self, url(for: id))?.finished != true {
            try write(route, to: url(for: id))
            rebuilt = true
        }
        if let log, !log.board.isEmpty || !log.gps.isEmpty, saved(RideLog.self, logURL(for: id))?.finished != true {
            try write(log, to: logURL(for: id))
            rebuilt = true
        }
        _ = Self.remove(file)
        return rebuilt
    }

    private static let logger = Logger(subsystem: "Coastal", category: "Route")
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private func write(_ value: some Encodable, to file: URL) throws {
        try Self.prepare(directory)
        // Rides record with the phone locked, so the file must stay writable after first unlock.
        try Self.encoder.encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func read<T: Decodable>(_ type: T.Type, from file: URL) throws -> T? {
        let data: Data
        do { data = try queue.sync { try Data(contentsOf: file) } }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let value = try? decoder.decode(T.self, from: data) else { throw RouteStoreError.corrupt }
        return value
    }

    /// Returns nil when no route was saved. Throws `.corrupt` for an unreadable file.
    func load(_ id: UUID) throws -> RideRoute? {
        guard let route = try read(RideRoute.self, from: url(for: id)) else { return nil }
        guard route.version <= RideRoute.currentVersion,
              route.points.allSatisfy({ CLLocationCoordinate2DIsValid($0.coordinate) }) else {
            throw RouteStoreError.corrupt
        }
        guard route.rideID == id else { throw RouteStoreError.mismatchedRide }
        return route
    }

    func loadLog(_ id: UUID) throws -> RideLog? {
        guard let log = try read(RideLog.self, from: logURL(for: id)) else { return nil }
        guard log.version <= RideLog.currentVersion else { throw RouteStoreError.corrupt }
        guard log.rideID == id else { throw RouteStoreError.mismatchedRide }
        return log
    }

    /// Removes the route (location) only. Board telemetry, heart rate and ride stats stay.
    /// Returns false when any of it is still there.
    @discardableResult
    func deleteRoute(_ id: UUID) -> Bool {
        remove([url(for: id), thumbnailURL(for: id), journalURL(for: id)])
    }

    /// Removes everything saved for a deleted ride, heart rate included. Returns false when any of it is still there.
    @discardableResult
    func delete(_ id: UUID) -> Bool {
        remove([url(for: id), thumbnailURL(for: id), journalURL(for: id), logURL(for: id), heartRateURL(for: id)])
    }

    /// Removes every saved route and thumbnail. Board telemetry and heart rate stay.
    /// Returns false when any of them is still there, or the folder can't be read to know.
    @discardableResult
    func deleteAllRoutes() -> Bool {
        let names: [String]
        // On the queue, after any write still pending.
        do { names = try queue.sync { try FileManager.default.contentsOfDirectory(atPath: directory.path) } }
        catch CocoaError.fileReadNoSuchFile { names = [] }
        catch {
            Self.logger.error("Could not list routes, code \((error as NSError).code).")
            return false
        }
        // A journal holds coordinates too.
        let routes = names.filter { Self.routeID($0) != nil || $0.hasSuffix(Self.journalSuffix) }
        return remove(routes.map { directory.appending(path: $0) } + [thumbnails])
    }

    /// Tries every file, even after one fails.
    private func remove(_ files: [URL]) -> Bool {
        queue.sync { files.filter { !Self.remove($0) }.isEmpty }
    }

    /// A file that is already gone is fine. Any other failure is logged, never silently ignored.
    /// Returns false when the item is still there.
    @discardableResult
    static func remove(_ url: URL) -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch CocoaError.fileNoSuchFile {
            return true
        } catch {
            Logger(subsystem: "Coastal", category: "Route")
                .error("Could not delete a ride file, code \((error as NSError).code).")
            return false
        }
    }

    func savedIDs() -> [UUID] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap(Self.routeID)
    }

    private static func routeID(_ name: String) -> UUID? {
        name.hasSuffix(".json") ? UUID(uuidString: String(name.dropLast(5))) : nil
    }

    /// Drain queued checkpoint writes before the privacy screen removes the store.
    func flush() { queue.sync {} }

    func saveThumbnail(_ data: Data, for id: UUID) throws {
        try queue.sync {
            guard exists(id) else { return }
            try Self.prepare(thumbnails)
            try data.write(to: thumbnailURL(for: id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    private static func prepare(_ folder: URL) throws {
        guard !FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try excludeFromBackup(folder)
    }

    /// The folder's flag covers its files. Health files set it again on every save, since Apple
    /// notes some file operations reset it ("Optimizing your app's data for iCloud backup").
    private static func excludeFromBackup(_ url: URL) throws {
        var excluded = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
    }
}

extension Snapshot {
    /// "Motor output (raw)" as a signed little-endian number. Units are unverified.
    func rawPower(at time: Date) -> Int? {
        guard fresh(.power, at: time, seconds: 3), let bytes = values[.power] else { return nil }
        switch bytes.count {
        case 1: return Int(Int8(bitPattern: bytes[0]))
        case 2: return Int(Int16(bitPattern: UInt16(bytes[0]) | UInt16(bytes[1]) << 8))
        case 4: return Int(Int32(bitPattern: bytes.reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }))
        default: return nil
        }
    }

    var estimatedPack: Int? { packCode ?? RangeModel.Boosted.inferredPack(capacity: capacityCount) }

    /// Battery pack: 1 = SR, 2 = XR. Field.packModel reports 1 or 2, or text such as "B3SR".
    /// Pack firmware 1.x is SR and 2.x is XR. Unknown when the two disagree.
    var packCode: Int? {
        var model: Int?
        if let bytes = values[.packModel] {
            let name = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self).uppercased()
            if bytes == [1] || bytes == [2] { model = Int(bytes[0]) }
            else if name.contains("XR") { model = 2 }
            else if name.contains("SR") { model = 1 }
        }
        var firmware: Int?
        if let bytes = values[.packFirmware], bytes.count >= 3, [1, 2].contains(bytes[0]) { firmware = Int(bytes[0]) }
        if let model, let firmware, model != firmware { return nil }
        return model ?? firmware
    }
}

extension RideRoute {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.saved(.version, default: Self.currentVersion)
        rideID = try c.decode(UUID.self, forKey: .rideID)
        start = try c.decode(Date.self, forKey: .start)
        finished = try c.saved(.finished, default: false)
        interrupted = try c.saved(.interrupted, default: false)
        points = try c.samples(.points, damaged: &interrupted)
    }
}
