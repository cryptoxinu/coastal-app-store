import Foundation

/// Wheels and driven pulley the rider fitted in place of the model's stock parts.
struct Parts: Codable, Hashable, Sendable {
    var mm: Int
    var teeth: Int
}

/// What turns odometer ticks and board speed into distance: the model's stock parts or the rider's own,
/// and a fine adjustment from GPS or a measured course.
struct Setup: Codable, Equatable, Sendable {
    let model: BoardModel?
    /// Nil for the model's stock wheels and pulley.
    var parts: Parts?
    var calibration = 1.0
    var id: UUID?

    var stock: Bool { parts == nil }
    var diameter: Int { parts?.mm ?? model?.wheelMM ?? 0 }
    var teeth: Int { parts?.teeth ?? model?.pulleyTeeth ?? 0 }
    var detail: String { stock && model == nil ? "Model unknown" : "\(diameter) mm · \(teeth)T" }
    /// For rides and labels without the rider's name for the parts.
    var title: String { stock ? "Stock · " + detail : detail }
    var valid: Bool {
        model != nil && (40...100).contains(teeth) && (60...130).contains(diameter) && (0.6...1.5).contains(calibration)
    }
    /// Distance and speed against the model's stock parts: exactly 1 on stock.
    var factor: Double {
        guard let model else { return 1 }
        return Double(diameter) / Double(model.wheelMM) * Double(model.pulleyTeeth) / Double(teeth) * calibration
    }
    func miles(ticks: Double) -> Double { ticks * (model?.milesPerTick ?? .nan) * factor }
    func ticks(miles: Double) -> Double { miles / (model?.milesPerTick ?? .nan) / factor }

    var key: String { id?.uuidString ?? model.map { "stock-\($0.rawValue)" } ?? "stock" }
    func sameParts(as other: Setup) -> Bool {
        id == other.id && parts == other.parts && diameter == other.diameter && teeth == other.teeth
    }

    func calibrated(referenceMiles: Double, measuredMiles: Double) -> Setup? {
        guard measuredMiles >= 1, referenceMiles > 0 else { return nil }
        let correction = calibration * referenceMiles / measuredMiles
        guard (0.6...1.5).contains(correction) else { return nil }
        var result = self
        result.calibration = correction
        return result
    }
}

/// Where a ride entered a mode: the odometer and battery at that moment.
struct ModeSegment: Codable, Equatable {
    let mode: Int
    let ticks: UInt32
    let battery: Int
}

struct Ride: Codable, Identifiable, Equatable {
    var id = UUID()
    var start: Date
    var end: Date
    var setup: Setup
    var setupName: String?
    var setupTitle: String { setupName.map { $0 + " · " + setup.detail } ?? setup.title }
    var source: String
    var mode: Int?
    var startTicks: UInt32
    var ticks: UInt32
    var initial: Int
    var remaining: Int
    var peak = 0.0
    var interrupted = false
    var gpsMiles: Double?
    var gpsReliable = false
    var clean = true
    /// Reported battery pack: 1 = SR, 2 = XR. Nil when the pack didn't report.
    var pack: Int?
    /// Kept separate so a capacity estimate never becomes a reported pack.
    var inferredPack: Int?
    var estimatedPack: Int? { pack ?? inferredPack }
    /// GPS ÷ board speed on steady stretches, when GPS was on.
    var gpsCheck: GPSCheck?
    /// The planned trip this ride was a skate leg of. Nil for ordinary rides and for rides saved before trips existed.
    var tripID: UUID?
    /// That the ride has Apple Watch heart rate: a reading count, no bpm. The readings live in a
    /// file beside the route (`RouteStore.heartRateURL`), excluded from backup. Optional so older
    /// rides decode.
    var heartSummary: HeartRateSummary?
    /// Readings saved inside the ride by an early test version. Decoded only so
    /// `BoardSession.migrateHeartRate()` can move them to their file; always nil afterwards.
    var heartRate: HeartRateTrace?
    /// Every mode the ride used, oldest first, starting with `mode` at the start. Nil while it stays in one mode,
    /// and in rides saved before modes were split. A switch to Hyper for a hill no longer throws the ride away.
    var segments: [ModeSegment]?
    /// The forecast temperature when the ride started, from Board's start check or the plan it was started from.
    /// Nil when neither knew it, and in rides saved before it was kept. The range model learns the cold from it.
    var celsius: Double?
    /// How far the phone's clock went back during the ride. The ride keeps counting on the clock it started with, so
    /// its time and distance stay right. Nil for almost every ride.
    var clockShift: TimeInterval?
    /// Temperatures a forecast can sensibly give. Anything else is ignored.
    static let temperatures = -45.0...50.0
    var miles: Double { setup.miles(ticks: max(0, Double(ticks) - Double(startTicks))) }
    var duration: Double { max(0, end.timeIntervalSince(start)) }
    var spent: Int { initial - remaining }
    var eligible: Bool {
        !interrupted && clean && mode != nil && segments == nil && spent >= 10 && miles >= 0.5 &&
        duration > 0 && miles / duration * 3600 <= 45 && (1...25).contains(fullRange)
    }
    var fullRange: Double { miles * 100 / Double(max(1, spent)) }
    var milesPerTenPercent: Double { fullRange / 10 }

    init?(board: Snapshot, source: String, setup: Setup, at time: Date) {
        guard let battery = board.byte(.battery), let counter = board.ticks,
              setup.valid, board.model != nil, board.byte(.charging) == 0 else { return nil }
        start = time
        end = time
        self.source = source
        self.setup = setup
        initial = battery
        remaining = battery
        startTicks = counter
        ticks = counter
        mode = board.selection
        pack = board.packCode
        if pack == nil { inferredPack = board.estimatedPack }
    }

    var canCalibrate: Bool { miles >= 1 && !interrupted && clean }

    mutating func finish(_ board: Snapshot, at time: Date, interrupted: Bool) {
        let accepted = observe(board, at: time)
        self.interrupted = interrupted || !accepted || board.byte(.charging) != 0
    }

    /// A clock set back by less than this is an ordinary correction.
    private static let clockSlack: TimeInterval = 5

    /// The readings as they were at `earlier`, when what came after belonged to another battery. The rest stays.
    func readings(from earlier: Ride) -> Ride {
        var ride = self
        ride.ticks = earlier.ticks
        ride.remaining = earlier.remaining
        ride.end = earlier.end
        ride.peak = earlier.peak
        ride.segments = earlier.segments
        return ride
    }

    @discardableResult
    mutating func observe(_ board: Snapshot, at time: Date) -> Bool {
        guard let counter = board.ticks, let charge = board.byte(.battery) else {
            clean = false
            return false
        }
        // Reject resets and impossible jumps, including an ESC swap.
        var now = time.addingTimeInterval(clockShift ?? 0)
        if now < end - Self.clockSlack {
            clockShift = (clockShift ?? 0) + end.timeIntervalSince(now)
            now = end
        }
        let elapsed = max(0, now.timeIntervalSince(start))
        let distance = setup.miles(ticks: Double(counter) - Double(startTicks))
        guard counter >= ticks, distance <= 0.03 + elapsed * 50 / 3600 else {
            clean = false
            return false
        }
        if board.byte(.charging) != 0 || charge > remaining + 2 { clean = false }
        let riding = segments?.last?.mode ?? mode
        if board.selection != riding {
            if let selection = board.selection, let riding {
                segments = (segments ?? [ModeSegment(mode: riding, ticks: startTicks, battery: initial)])
                    + [ModeSegment(mode: selection, ticks: counter, battery: charge)]
            } else { clean = false }
        }
        ticks = counter
        remaining = charge
        end = max(end, now)
        if let speed = board.stockMPH(for: setup.model), board.fresh(.speed, at: time) {
            let mph = abs(speed) * setup.factor
            if mph < 50 { peak = max(peak, mph) }
        }
        return true
    }
}

extension Ride {
    /// The last 12 rides that count toward range in one mode, on one pack and setup, oldest first. Rides on the same
    /// parts at another calibration count, measured at this one.
    static func rangeTrend(_ history: [Ride], source: String, setup: Setup, mode: Int) -> [Ride] {
        history.map { $0.measured(for: setup) }
            .filter { $0.eligible && $0.source == source && $0.setup == setup && $0.mode == mode }
            .sorted { $0.start > $1.start }.prefix(12).reversed()
    }

    /// This ride with its ticks measured at `setup`'s calibration, when it was ridden on the same wheels and pulley.
    /// A calibration corrects how the board's ticks become miles on those parts, so it applies to earlier rides too:
    /// applying a GPS suggestion keeps what range and pace learned, as the trip meter does (R2). Other parts are
    /// left as they were.
    func measured(for setup: Setup) -> Ride {
        guard self.setup.sameParts(as: setup), self.setup.calibration != setup.calibration else { return self }
        var ride = self
        ride.setup.calibration = setup.calibration
        return ride
    }
}

struct Preferences: Codable {
    enum StorageError: Error { case newerVersion }
    static let currentVersion = 1
    private(set) var version = Self.currentVersion
    private(set) var recovered = false
    var watchDashboard: WatchDashboard?
    var profiles: [BoardProfile] = []
    var selected = UUID()
    var setups: [WheelSetup] = []
    var mileage: [String: Mileage]?
    var controllerRecords: [String: ControllerRecord] = [:]
    var remoteCheck: RemoteCheck?
    var remoteChargedAt: Date?

    func remoteRideTime(active: Ride?) -> TimeInterval? {
        guard let remoteChargedAt else { return nil }
        func recorded(_ ride: Ride) -> TimeInterval {
            max(0, ride.end.timeIntervalSince(max(remoteChargedAt, ride.start)))
        }
        return rides.reduce(active.map(recorded) ?? 0) { $0 + recorded($1) }
    }

    var reserveAlerts: Bool?
    var metric = Locale.current.measurementSystem == .metric
    var useGPS = false
    var saveRoutes: Bool?
    var calibrationHistory: [CalibrationChange]?
    var calibrationDismissals: [String: Date]?
    var keepRoutes: Bool {
        get { saveRoutes ?? true }
        set { saveRoutes = newValue }
    }
    /// The rider's weight, only if they chose to give it. It sharpens battery health and Plan's hills. It stays in
    /// this file: never in a log, a diagnostics file or an export.
    var riderKilograms: Double?

    // Ride history lives in its own protected file. Only a mutation of the array dirties it.
    var rides: [Ride] = [] { didSet { rideRevision = UUID() } }
    private(set) var rideRevision = UUID()
    var trips: [TripRecord]?
    var calibration: PassiveCalibration?
    var balanceNotes: [BalanceNote] = []

    private enum CodingKeys: String, CodingKey {
        case version, watchDashboard, profiles, selected, setups, mileage, controllerRecords, remoteCheck, remoteChargedAt
        case reserveAlerts, metric, useGPS, saveRoutes, calibrationHistory, calibrationDismissals, riderKilograms
        case trips, calibration, balanceNotes
    }

    static let chosenMiles = 1.0...25.0
    static let chosenModes = 0...4

    var unit: String { metric ? "km" : "mi" }
    var speedUnit: String { metric ? "km/h" : "mph" }
    var conversion: Double { metric ? 1.609344 : 1 }
    func number(_ miles: Double?, digits: Int = 1) -> String {
        guard let miles else { return "—" }
        return (miles * conversion).formatted(.number.precision(.fractionLength(digits)))
    }
}

/// A trip from Plan: skate legs are rides carrying `tripID`, and this keeps what rides don't, the
/// destination and the door-to-door time.
struct TripRecord: Identifiable, Codable, Equatable {
    static let kept = 50
    let id: UUID
    let destination: String
    let start: Date
    var end: Date?
}

struct BalanceNote: Identifiable, Codable {
    var id = UUID()
    let date: Date
    let millivolts: Int
    var source: String
}

extension Setup {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = try c.decodeIfPresent(BoardModel.self, forKey: .model)
        parts = try c.decodeIfPresent(Parts.self, forKey: .parts)
        calibration = try c.saved(.calibration, default: 1)
        id = try c.decodeIfPresent(UUID.self, forKey: .id)
    }
}

extension Ride {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.saved(.end, default: start)
        setup = try c.decode(Setup.self, forKey: .setup)
        setupName = try c.decodeIfPresent(String.self, forKey: .setupName)
        source = try c.saved(.source, default: "unknown")
        mode = try c.decodeIfPresent(Int.self, forKey: .mode)
        startTicks = try c.decode(UInt32.self, forKey: .startTicks)
        ticks = try c.saved(.ticks, default: startTicks)
        initial = try c.decode(Int.self, forKey: .initial)
        remaining = try c.saved(.remaining, default: initial)
        peak = try c.saved(.peak, default: 0)
        interrupted = try c.saved(.interrupted, default: false)
        gpsMiles = try c.decodeIfPresent(Double.self, forKey: .gpsMiles)
        gpsReliable = try c.saved(.gpsReliable, default: false)
        clean = try c.saved(.clean, default: true)
        pack = try c.decodeIfPresent(Int.self, forKey: .pack)
        inferredPack = try c.decodeIfPresent(Int.self, forKey: .inferredPack)
        gpsCheck = try c.decodeIfPresent(GPSCheck.self, forKey: .gpsCheck)
        tripID = try c.decodeIfPresent(UUID.self, forKey: .tripID)
        heartSummary = try c.decodeIfPresent(HeartRateSummary.self, forKey: .heartSummary)
        heartRate = try c.decodeIfPresent(HeartRateTrace.self, forKey: .heartRate)
        segments = try c.decodeIfPresent([ModeSegment].self, forKey: .segments)
        celsius = try c.decodeIfPresent(Double.self, forKey: .celsius)
        clockShift = try c.decodeIfPresent(TimeInterval.self, forKey: .clockShift)
    }
}

extension TripRecord {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        destination = try c.saved(.destination, default: "Trip")
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decodeIfPresent(Date.self, forKey: .end)
    }
}

extension Preferences {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.saved(.version, default: 1) <= Self.currentVersion else { throw StorageError.newerVersion }
        // A bad optional section must not erase unrelated boards. Keep the original for recovery.
        func section<T: Decodable>(_ key: CodingKeys, as: T.Type = T.self) -> T? {
            do { return try c.decodeIfPresent(T.self, forKey: key) }
            catch { recovered = true; return nil }
        }
        func records<T: Decodable>(_ key: CodingKeys, as: T.Type) -> [T]? {
            guard let list: SavedRecords<T> = section(key) else { return nil }
            if list.damaged { recovered = true }
            return list.values
        }
        watchDashboard = section(.watchDashboard)
        let wheels = records(.setups, as: WheelSetup.self) ?? []
        var ids = Set<UUID>()
        setups = wheels.filter { $0.valid && ids.insert($0.id).inserted }
        if setups.count != wheels.count { recovered = true }
        for var board in records(.profiles, as: BoardProfile.self) ?? [] {
            // A broken setup must not take its board with it.
            if let active = board.activeSetup, !ids.contains(active) { board.activeSetup = nil; recovered = true }
            for key in Set(board.tuning.keys).union(board.startingRange.keys) {
                if let id = UUID(uuidString: key), !ids.contains(id) { board.clear(key); recovered = true }
            }
            profiles.append(board)
            if !valid { profiles.removeLast(); recovered = true }
        }
        selected = section(.selected) ?? profiles.first?.id ?? selected
        mileage = section(.mileage)
        // Never synthesize even one field of a trust record.
        controllerRecords = section(.controllerRecords) ?? [:]
        remoteCheck = section(.remoteCheck)
        remoteChargedAt = section(.remoteChargedAt)
        reserveAlerts = section(.reserveAlerts)
        metric = section(.metric) ?? metric
        useGPS = section(.useGPS) ?? false
        saveRoutes = section(.saveRoutes)
        riderKilograms = BatteryHealth.weight(section(.riderKilograms))
        calibrationHistory = records(.calibrationHistory, as: CalibrationChange.self)
        calibrationDismissals = section(.calibrationDismissals)
        trips = records(.trips, as: TripRecord.self)
        calibration = section(.calibration)
        balanceNotes = records(.balanceNotes, as: BalanceNote.self) ?? []
    }
}
