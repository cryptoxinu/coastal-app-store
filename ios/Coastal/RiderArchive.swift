import Foundation
import OSLog

/// An allowlist. Raw preferences, ride sources, balance sources and controller records contain hardware identifiers.
struct RiderArchive: Encodable {
    struct Board: Codable {
        let id: UUID
        let name: String
        let model: String?
        let reportedModel: BoardModel?
        let modelOverride: BoardModel?
        let activeSetup: UUID?
        let reservePercent: Int
        let calibration: [String: Double]
        let startingRange: [String: ChosenRange]
        let look: BoardLook
        let undersideFirst: Bool
        let photoPNG: Data?
        let mileage: Mileage?
    }

    struct Point: Codable {
        let time: Date
        let latitude, longitude: Double
        let altitudeMeters, verticalAccuracy: Double?
        let horizontalAccuracy: Double
        let gpsMetersPerSecond, boardMPH: Double?
        let battery, mode, power: Int?

        init(_ point: RoutePoint) {
            time = point.time
            latitude = point.latitude
            longitude = point.longitude
            altitudeMeters = point.altitude
            verticalAccuracy = point.verticalAccuracy
            horizontalAccuracy = point.horizontalAccuracy
            gpsMetersPerSecond = point.gpsSpeed
            boardMPH = point.boardMPH
            battery = point.battery
            mode = point.mode
            power = point.power
        }
    }

    struct Pulse: Codable {
        let time: Date
        let bpm: Int
    }

    struct Recording: Codable {
        let id: UUID
        let start: Date
        let end: Date
        let startTicks: UInt32
        let ticks: UInt32
        let clean: Bool
        let pack: Int?
        let gpsCheck: GPSCheck?
        let segments: [ModeSegment]?
        let board: UUID?
        let trip: UUID?
        let setup: Setup
        let setupName: String?
        let model: String?
        let summary: RideExport
        let route: [Point]?
        let partialRoute: Bool?
        let log: RideLog?
        let heartRate: [Pulse]?
    }

    struct Balance: Encodable {
        let board: UUID?
        let date: Date
        let millivolts: Int
    }

    struct PassiveHistory: Codable {
        let trips: [PassiveTrip]
        let charges: [PassiveCharge]
    }

    struct PassiveTrip: Codable {
        let board: UUID?
        let setup: Setup
        let mode: Int
        let miles: Double
        let initial, remaining: Int
        let start, end: Date
        let hidden: Double
        let celsius: Double?
    }

    struct PassiveCharge: Codable {
        let board: UUID?
        let date: Date
        let from, to: Int
        let minutes: Double?
        let kind: ChargeEvent.Kind
    }

    let version = 1
    let passiveHistory: PassiveHistory?
    let selectedBoard: UUID?
    let termsDecision: RiderAccess.Decision?
    let boards: [Board]
    let setups: [WheelSetup]
    let rides: [Recording]
    let trips: [TripRecord]
    let recentPlaces: [PlanPlace]
    let batteryNotes: [Balance]
    let metric: Bool
    let dashboard: DashboardLayout
    let watch: WatchDashboard?
    let gpsSpeed: Bool
    let saveRoutes: Bool
    let reserveAlerts: Bool?

    struct Output {
        let data: Data
        /// Photos, routes, logs and heart rate files that couldn't be read. One of them never stops the export.
        let leftOut: Int
    }

    static func data(prefs: Preferences, recent: [PlanPlace], decision: RiderAccess.Decision? = nil, routes: RouteStore = .shared) throws -> Output {
        var leftOut = 0
        func read<T>(_ load: () throws -> T?) -> T? {
            do { return try load() } catch {
                Logger(subsystem: "Coastal", category: "Privacy").error("Export left out a file, code \((error as NSError).code)")
                leftOut += 1
                return nil
            }
        }
        func boardID(_ source: String) -> UUID? {
            guard let key = source.split(separator: "/").first else { return nil }
            if key.hasPrefix("profile:"), let id = UUID(uuidString: String(key.dropFirst("profile:".count))) {
                return prefs.profiles.first { $0.id == id }?.id
            }
            guard let id = UUID(uuidString: String(key)) else { return nil }
            return prefs.profiles.first { $0.peripheral == id }?.id
        }
        let boards = prefs.profiles.map { profile in
            // Phone backups leave photos out, so a restored iPhone can have the look without its picture.
            let photo = profile.look.photoID.flatMap { id in read { try Data(contentsOf: BoardPhoto.file(id)) } }
            let look = profile.look.photoID != nil && photo == nil ? BoardLook.stock : profile.look
            return Board(id: profile.id, name: profile.name, model: profile.model?.name,
                         reportedModel: profile.reported, modelOverride: profile.override,
                         activeSetup: profile.activeSetup, reservePercent: profile.reserve, calibration: profile.tuning,
                         startingRange: profile.startingRange, look: look, undersideFirst: profile.underneath,
                         photoPNG: photo, mileage: prefs.mileage?[profile.peripheral?.uuidString ?? "profile:" + profile.id.uuidString])
        }
        let rides = try prefs.rides.map { ride in
            try Task.checkCancellation()
            let route = read { try routes.load(ride.id) }
            let log = read { try routes.loadLog(ride.id) }
            let heart = read { try routes.loadHeartRate(ride.id) } ?? ride.heartRate
            return Recording(id: ride.id, start: ride.start, end: ride.end, startTicks: ride.startTicks, ticks: ride.ticks,
                             clean: ride.clean, pack: ride.pack, gpsCheck: ride.gpsCheck, segments: ride.segments,
                             board: boardID(ride.source), trip: ride.tripID, setup: ride.setup, setupName: ride.setupName,
                             model: ride.setup.model?.name, summary: RideExport(ride), route: route?.points.map(Point.init),
                             partialRoute: route?.partial, log: log,
                             heartRate: heart?.samples.map { Pulse(time: $0.time, bpm: $0.bpm) })
        }
        let notes = prefs.balanceNotes.map { Balance(board: boardID($0.source), date: $0.date, millivolts: $0.millivolts) }
        let history = prefs.calibration.map { calibration in
            let trips = calibration.trips.map {
                PassiveTrip(board: boardID($0.source), setup: $0.setup, mode: $0.mode, miles: $0.miles,
                            initial: $0.initial, remaining: $0.remaining, start: $0.start, end: $0.end,
                            hidden: $0.hidden, celsius: $0.celsius)
            }
            let charges = calibration.charges.map {
                PassiveCharge(board: boardID($0.source), date: $0.date, from: $0.from, to: $0.to, minutes: $0.minutes, kind: $0.kind)
            }
            return PassiveHistory(trips: trips, charges: charges)
        }
        let archive = RiderArchive(passiveHistory: history, selectedBoard: boards.first { $0.id == prefs.selected }?.id,
                                   termsDecision: decision,
                                   boards: boards, setups: prefs.setups, rides: rides, trips: prefs.trips ?? [],
                                   recentPlaces: recent, batteryNotes: notes, metric: prefs.metric,
                                   dashboard: .read(UserDefaults.standard.data(forKey: DashboardLayout.key) ?? Data()),
                                   watch: prefs.watchDashboard,
                                   gpsSpeed: prefs.useGPS, saveRoutes: prefs.keepRoutes, reserveAlerts: prefs.reserveAlerts)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return Output(data: try encoder.encode(archive), leftOut: leftOut)
    }

    private static let folder = FileManager.default.temporaryDirectory.appending(path: "CoastalExport")

    static func write(_ prefs: Preferences, decision: RiderAccess.Decision?) async throws -> (url: URL, leftOut: Int) {
        let output = try data(prefs: prefs, recent: RecentPlaces.local.read(), decision: decision)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "Coastal-\(UUID()).json")
        try output.data.write(to: url, options: [.atomic, .completeFileProtection])
        return (url, output.leftOut)
    }

    static func cleanUp() {
        do { try RiderData.remove(folder) }
        catch { Logger(subsystem: "Coastal", category: "Privacy").error("Could not remove temporary export.") }
    }
}
