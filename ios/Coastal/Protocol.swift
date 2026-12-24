import Foundation

enum Field: String, CaseIterable, Identifiable {
    case model = "7DC59643", modeCount = "7DC55DEC", mode = "7DC55F22"
    case speed = "7DC56B34", odometer = "7DC56594", name = "7DC5BB39"
    case power = "7DC56BFC", motorFirmware = "7DC5C202", motorID = "7DC5C201", boardUnits = "7DC5C19D"
    case battery = "65A8EEAE", capacity = "65A8F3C2", charging = "65A8F5D4"
    case packFirmware = "65A8F833", packID = "65A8F834", packModel = "65A8F831"
    case lights = "EA32DCAC", startup = "EA32B761", brightness = "EA326B96", pattern = "EA324D8C"
    case firmware = "2A26", hardware = "2A27", serial = "2A25", product = "2A24", maker = "2A29"

    static let base = "-C61F-11E5-9912-BA0BE0483C18"
    static let beamBase = "-D410-42E2-848A-1218201468FC"
    static let vehicle = BoardAdvertisement.vehicle
    var id: String { rawValue }
    var beams: Bool { rawValue.hasPrefix("EA32") }
    var uuid: String { rawValue.count == 4 ? rawValue : rawValue + (beams ? Self.beamBase : Self.base) }
    var service: String {
        if beams { return "EA32B817" + Self.beamBase }
        if rawValue.hasPrefix("65A8") { return "65A8EAA8" + Self.base }
        return rawValue.count == 4 ? "180A" : Self.vehicle
    }
    /// Every field Coastal may ever write. Mode count, name, units and power are never on this list.
    static let settable: Set<Field> = [.mode, .lights, .startup, .brightness, .pattern]
    var live: Bool { [.battery, .charging, .mode, .speed, .odometer, .lights, .power].contains(self) }
    var label: String {
        switch self {
        case .model: "Controller model"
        case .modeCount: "Modes reported"
        case .mode: "Ride mode"
        case .speed: "Speed"
        case .odometer: "Odometer ticks"
        case .name: "Board name"
        case .power: "Motor output (raw)"
        case .motorFirmware: "Motor firmware"
        case .motorID: "Motor ID"
        case .boardUnits: "Controller units"
        case .battery: "Charge"
        case .capacity: "Capacity (raw)"
        case .charging: "Charging"
        case .packFirmware: "Battery firmware"
        case .packID: "Battery ID"
        case .packModel: "Battery model"
        case .lights: "Beams"
        case .startup: "Lights at startup"
        case .brightness: "Brightness"
        case .pattern: "Blink when braking"
        case .firmware: "ESC firmware"
        case .hardware: "Hardware"
        case .serial: "Serial number"
        case .product: "Product"
        case .maker: "Manufacturer"
        }
    }
}

/// AGENTS.md rule 1. Only add an exact combination after a named real-board test and
/// independent review. Evidence never replaces the identity, parked or freshness checks.
struct BoardControlTest: Sendable {
    let model: BoardModel
    let firmware: String
    let field: Field
    let evidence: String

    static let reviewed: [Self] = []

    func covers(_ board: Snapshot, field requested: Field) -> Bool {
        Field.settable.contains(requested) && requested == field && board.model == model &&
            board.supportedESCVersion == firmware && !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct Snapshot {
    private(set) var values: [Field: [UInt8]] = [:]
    private(set) var dates: [Field: Date] = [:]
    private var stillSince: Date?
    static let modes = ["Beginner", "Eco", "Expert", "Pro", "Hyper"]

    mutating func ingest(_ field: Field, _ bytes: [UInt8], at time: Date = .now) {
        let valid: Bool
        switch field {
        case .speed: valid = bytes.count == 2
        case .odometer: valid = bytes.count == 4
        case .battery: valid = bytes.count == 1 && bytes[0] <= 100
        case .modeCount: valid = bytes.count == 1 && (1...5).contains(bytes[0])
        case .mode: valid = bytes.count == 1 && bytes[0] < 5
        case .capacity: valid = bytes.count == 4
        case .charging, .boardUnits, .lights, .pattern, .startup, .brightness, .model: valid = bytes.count == 1
        default: valid = (1...64).contains(bytes.count)
        }
        if field == .speed {
            let gap = time.timeIntervalSince(dates[.speed] ?? .distantPast)
            if bytes != [0, 0] { stillSince = nil }
            else if gap > 3 || gap < 0 || stillSince == nil { stillSince = time }
        }
        values[field] = valid ? bytes : nil
        dates[field] = valid ? time : nil
    }

    func fresh(_ field: Field, at time: Date = .now, seconds: Double = 3) -> Bool {
        (0...seconds).contains(time.timeIntervalSince(dates[field] ?? .distantPast))
    }

    /// The odometer can't move while parked, so its slow refresh gets a longer limit there.
    static func odometerLimit(parked: Bool) -> Double { parked ? 40 : 10 }

    /// How long a reading stays usable. Parked poll periods in PollPolicy stay below these.
    static func telemetryLimits(parked: Bool) -> [Field: Double] {
        [.speed: 3, .odometer: odometerLimit(parked: parked), .lights: 12, .battery: 35,
         .charging: 25, .mode: 35, .modeCount: 35, .power: 15]
    }

    mutating func expireTelemetry(at time: Date, parked: Bool = false) {
        for (field, seconds) in Self.telemetryLimits(parked: parked) where values[field] != nil && !fresh(field, at: time, seconds: seconds) {
            values[field] = nil
            if field == .speed { stillSince = nil }
        }
    }

    func stopped(at time: Date) -> Bool {
        guard let stillSince, fresh(.speed, at: time), rawSpeed == 0 else { return false }
        return (dates[.speed] ?? .distantPast).timeIntervalSince(stillSince) >= 1.5
    }

    func byte(_ field: Field) -> Int? { values[field]?.first.map(Int.init) }
    /// The board reports zero for not charging and any other value for charging.
    var isCharging: Bool? { byte(.charging).map { $0 != 0 } }
    /// Nil for the Rev, the first generation and unknown codes. Coastal doesn't support them.
    var model: BoardModel? { byte(.model).flatMap(BoardModel.init(rawValue:)) }
    var modeName: String? { selection.map { Self.modes[$0] } }
    var ticks: UInt32? { uint32(.odometer) }
    var packSerial: UInt32? { values[.packID]?.count == 4 ? uint32(.packID) : nil }
    var capacityCount: UInt32? { uint32(.capacity) }
    private func uint32(_ field: Field) -> UInt32? {
        values[field]?.reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }
    var hasLiveCharge: Bool { hasLiveCharge(at: .now) }
    func hasLiveCharge(at time: Date) -> Bool { byte(.battery) != nil && fresh(.battery, at: time, seconds: 35) }
    var canShowDashboard: Bool { canShowDashboard(at: .now) }
    func canShowDashboard(at time: Date) -> Bool { model != nil && (hasLiveCharge(at: time) || selection != nil) }
    var stockMiles: Double? {
        guard let ticks, let code = byte(.model), model != nil else { return nil }
        return Mileage.miles(ticks: ticks, model: code)
    }
    var rawSpeed: Int16? {
        guard let b = values[.speed], model != nil else { return nil }
        return Int16(bitPattern: UInt16(b[0]) | UInt16(b[1]) << 8)
    }

    var stockMPH: Double? { stockMPH(for: model) }

    /// Use the same stock wheel scale as distance, before applying fitted parts and calibration.
    func stockMPH(for chosen: BoardModel?) -> Double? {
        guard let rawSpeed, let chosen = chosen ?? model else { return nil }
        return Double(rawSpeed) / 352 * (chosen.milesPerTick / 0.000036128)
    }

    func display(_ field: Field) -> String {
        guard let b = values[field] else { return "—" }
        let hex = b.map { String(format: "%02X", $0) }.joined()
        switch field {
        case .packModel where b == [1]: return "SR (reported code 1)"
        case .packModel where b == [2]: return "XR (reported code 2)"
        case .name, .firmware, .hardware, .maker, .product, .packModel, .serial:
            if let string = String(bytes: b.prefix { $0 != 0 }, encoding: .utf8),
               !string.isEmpty, string.rangeOfCharacter(from: .controlCharacters) == nil { return string }
        case .motorFirmware, .packFirmware:
            if b.count >= 3 { return b.prefix(3).map(String.init).joined(separator: ".") }
        case .model: return model.map { "\($0.name) (\(b[0]))" } ?? "Unknown (\(b[0]))"
        case .mode: return modeName ?? "—"
        case .battery: return "\(b[0])%"
        case .charging: return b[0] == 0 ? "No" : "Yes"
        case .boardUnits: return b[0] == 0 ? "Miles" : "Kilometers"
        case .capacity: return capacityCount.map(String.init) ?? "—"
        case .lights, .startup: return [0: "Off", 1: "On", 2: "Automatic"][b[0]] ?? "Unknown (\(b[0]))"
        case .pattern: return [0: "Off", 1: "On"][b[0]] ?? "Unknown (\(b[0]))"
        case .odometer: return ticks.map(String.init) ?? "—"
        case .speed: return stockMPH.map { String(format: "%.1f mph · stock", $0) } ?? "—"
        case .modeCount: return String(b[0])
        case .brightness: return b[0] <= 100 ? "\(b[0])%" : "Unknown (\(b[0]))"
        default: break
        }
        return hex
    }

    var knownBeamsFirmware: Bool { supportedESCVersion != nil }

    /// Compare the complete packet, never a display string truncated at an embedded NUL.
    var supportedESCVersion: String? {
        guard let raw = values[.firmware] else { return nil }
        var version = raw[...]
        while version.last == 0 { version = version.dropLast() }
        if version.first == 118 || version.first == 86 { version = version.dropFirst() }
        return ["2.7.0", "2.7.1", "2.7.2"].first { version.elementsEqual($0.utf8) }
    }

    func canUseBeams(at time: Date) -> Bool {
        guard let count = byte(.modeCount), count >= 3, let mode = byte(.mode), mode < count,
              fresh(.modeCount, at: time, seconds: 35), fresh(.mode, at: time, seconds: 35) else { return false }
        return knownBeamsFirmware && stopped(at: time) && byte(.charging) == 0 &&
            fresh(.charging, at: time, seconds: 25) && fresh(.lights, at: time, seconds: 12)
    }

    // A modified ESC may present another model. Never infer permission from its name.
    func permits(_ field: Field, _ bytes: [UInt8]) -> Bool {
        guard knownBeamsFirmware, model != nil, let current = byte(field), bytes.count == 1,
              let state = byte(.lights), state <= 2 else { return false }
        // Changing a setting must leave the rider able to put it back.
        func supported(_ value: UInt8) -> Bool {
            switch field {
            case .brightness: value <= 100 && value.isMultiple(of: 5)
            case .lights, .startup, .pattern: value <= 1
            default: false
            }
        }
        return supported(UInt8(current)) && supported(bytes[0])
    }

    static var demo: Snapshot {
        var s = Snapshot()
        let packets: [Field: [UInt8]] = [
            .model: [6], .modeCount: [3], .mode: [2], .speed: [0, 0], .battery: [82],
            .charging: [0], .lights: [1], .brightness: [80], .startup: [0], .pattern: [1],
            .firmware: Array("v2.7.2".utf8), .packFirmware: [2,5,1,0],
            .packModel: Array("B2XR".utf8), .odometer: [0x00, 0x40, 0x9c, 0],
            .name: Array("Mini X".utf8), .boardUnits: [0]
        ]
        for (field, bytes) in packets { s.ingest(field, bytes) }
        return s
    }
}

struct ControllerRecord: Codable, Equatable {
    let model: Int
    let modeCount: Int
    let firmware: String
    let motorFirmware: String
    private let motorVersionBytes: [UInt8]?
    private let escVersionBytes: [UInt8]?
    let motorID: String

    init?(_ board: Snapshot) {
        guard let model = board.byte(.model), board.model != nil,
              let count = board.byte(.modeCount), board.values[.firmware] != nil else { return nil }
        self.model = model
        modeCount = count
        firmware = board.display(.firmware)
        motorFirmware = board.display(.motorFirmware)
        motorVersionBytes = board.values[.motorFirmware]
        escVersionBytes = board.values[.firmware]
        motorID = board.display(.motorID)
    }

    // A controller can omit the motor characteristic. Encode that observation explicitly
    // so a missing key in a damaged or older record can never authorize a connection.
    private enum CodingKeys: String, CodingKey {
        case model, modeCount, firmware, motorFirmware, motorVersionBytes, escVersionBytes, motorID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = try c.decode(Int.self, forKey: .model)
        modeCount = try c.decode(Int.self, forKey: .modeCount)
        firmware = try c.decode(String.self, forKey: .firmware)
        motorFirmware = try c.decode(String.self, forKey: .motorFirmware)
        motorVersionBytes = try c.decode([UInt8]?.self, forKey: .motorVersionBytes)
        escVersionBytes = try c.decode([UInt8].self, forKey: .escVersionBytes)
        motorID = try c.decode(String.self, forKey: .motorID)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(model, forKey: .model)
        try c.encode(modeCount, forKey: .modeCount)
        try c.encode(firmware, forKey: .firmware)
        try c.encode(motorFirmware, forKey: .motorFirmware)
        try c.encode(motorVersionBytes, forKey: .motorVersionBytes)
        try c.encode(escVersionBytes, forKey: .escVersionBytes)
        try c.encode(motorID, forKey: .motorID)
    }

    func conflicts(with board: Snapshot) -> Bool {
        if let value = board.byte(.model), value != model { return true }
        if let value = board.byte(.modeCount), value != modeCount { return true }
        if let raw = board.values[.motorFirmware], raw != motorVersionBytes { return true }
        if let raw = board.values[.firmware], raw != escVersionBytes { return true }
        let expected: [Field: String] = [.firmware: firmware, .motorID: motorID, .motorFirmware: motorFirmware]
        return expected.contains { field, value in
            board.values[field] != nil && board.display(field) != value
        }
    }

    /// Both controllers gave an ID, and they aren't the same one. A missing ID proves nothing.
    func differentMotor(from other: Self) -> Bool {
        motorID != "—" && other.motorID != "—" && motorID != other.motorID
    }

    func differences(from other: Self) -> [String] {
        var changes: [String] = []
        if model != other.model { changes.append("controller model") }
        if modeCount != other.modeCount { changes.append("mode count") }
        if firmware != other.firmware || escVersionBytes != other.escVersionBytes { changes.append("ESC firmware") }
        if motorFirmware != other.motorFirmware || motorVersionBytes != other.motorVersionBytes { changes.append("motor firmware") }
        if motorID != other.motorID { changes.append("motor identifier") }
        return changes
    }
}
