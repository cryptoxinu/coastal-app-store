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
        /// Worked out from the battery's capacity when the board didn't report its pack.
        let inferredPack: Int?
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
    let savedPlaces: [SavedPlace]
    let batteryNotes: [Balance]
    let metric: Bool
    let dashboard: DashboardLayout
    let watch: WatchDashboard?
    let gpsSpeed: Bool
    let saveRoutes: Bool
    let reserveAlerts: Bool?

    /// Saves one file, or several when the rides don't fit in one that Coastal can import. Each imports alone: it has
    /// every setup and trip, and the boards its rides belong to.
    /// Returns how many photos, routes, logs and heart rate files couldn't be read. One of them never stops the export.
    static func export(_ prefs: Preferences, recent: [PlanPlace], saved: [SavedPlace] = [], decision: RiderAccess.Decision? = nil, routes: RouteStore = .shared,
                       limit: Int = BackupImport.byteLimit, save: (Data) throws -> Void) throws -> Int {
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
        func recording(_ ride: Ride) -> Recording {
            let route = read { try routes.load(ride.id) }
            let log = read { try routes.loadLog(ride.id) }
            let heart = read { try routes.loadHeartRate(ride.id) } ?? ride.heartRate
            return Recording(id: ride.id, start: ride.start, end: ride.end, startTicks: ride.startTicks, ticks: ride.ticks,
                             clean: ride.clean, pack: ride.pack, inferredPack: ride.inferredPack, gpsCheck: ride.gpsCheck, segments: ride.segments,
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
        let dashboard = DashboardLayout.read(UserDefaults.standard.data(forKey: DashboardLayout.key) ?? Data())
        func archive(_ boards: [Board], _ rides: [Recording], selected: UUID?) -> RiderArchive {
            RiderArchive(passiveHistory: history, selectedBoard: selected,
                         termsDecision: decision,
                         boards: boards, setups: prefs.setups, rides: rides, trips: prefs.trips ?? [],
                         recentPlaces: recent, savedPlaces: saved, batteryNotes: notes, metric: prefs.metric, dashboard: dashboard,
                         watch: prefs.watchDashboard,
                         gpsSpeed: prefs.useGPS, saveRoutes: prefs.keepRoutes, reserveAlerts: prefs.reserveAlerts)
        }
        let encoder = JSONEncoder()
        // Compact, so a file is exactly as long as its pieces and the commas between them.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        // Naming the selected board takes room too, in whichever file has it.
        let empty = try encoder.encode(archive([], [], selected: prefs.selected)).count
        var partBoards: [Board] = [], partRides: [Recording] = [], size = empty

        /// Starts another file first when these don't fit in this one.
        func add(_ board: Board?, _ ride: Recording?) throws {
            let rideSize = try ride.map { try encoder.encode($0).count + 1 } ?? 0
            let boardSize = try board.map { try encoder.encode($0).count + 1 } ?? 0
            func missing() -> Board? { board.flatMap { board in partBoards.contains { $0.id == board.id } ? nil : board } }
            let full = size + rideSize + (missing() == nil ? 0 : boardSize) > limit
                || partBoards.count == BackupImport.boardLimit && missing() != nil || partRides.count == BackupImport.rideLimit
            if full, !(partBoards.isEmpty && partRides.isEmpty) { try finish() }
            if let board = missing() {
                partBoards.append(board)
                size += boardSize
            }
            if let ride {
                partRides.append(ride)
                size += rideSize
            }
        }
        func finish() throws {
            try save(encoder.encode(archive(partBoards, partRides, selected: partBoards.first { $0.id == prefs.selected }?.id)))
            partBoards = []
            partRides = []
            size = empty
        }
        for board in boards { try add(board, nil) }
        for ride in prefs.rides {
            try Task.checkCancellation()
            let item = recording(ride)
            try add(boards.first { $0.id == item.board }, item)
        }
        try finish()
        return leftOut
    }

    private static let folder = FileManager.default.temporaryDirectory.appending(path: "CoastalExport")

    static func write(_ prefs: Preferences, decision: RiderAccess.Decision?) async throws -> (urls: [URL], leftOut: Int) {
        // Riders see the file's name, so it says what and when. Its own folder keeps two exports of one day apart.
        let place = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let name = "Coastal backup " + Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        var urls: [URL] = []
        let leftOut = try export(prefs, recent: RecentPlaces.local.read(), saved: SavedPlaceStore.local.read(), decision: decision) { data in
            try Task.checkCancellation()
            let url = place.appending(path: urls.isEmpty ? "\(name).json" : "\(name) part \(urls.count + 1).json")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            urls.append(url)
        }
        return (urls, leftOut)
    }

    static func cleanUp() {
        do { try RiderData.remove(folder) }
        catch { Logger(subsystem: "Coastal", category: "Privacy").error("Could not remove temporary export.") }
    }
}
