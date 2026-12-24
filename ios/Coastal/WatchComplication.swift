import Foundation

/// The small summary complications show. The watch app writes it to the shared App Group
/// container; the widget extension only reads it.
struct WatchComplication: Codable, Equatable, Sendable {
    static let appGroup = "group.org.example.coastal"
    static let key = "coastal.complication"
    static let kind = "CoastalBoard"
    /// After this, complications show the values as last known with their time.
    static let staleAfter: TimeInterval = 30 * 60

    var battery: Int?
    var range: String?
    var odometer: String?
    var unit: String
    var asOf: Date
    var riding: Bool
    var accent: WatchAccent
    var focus: WatchComplicationFocus
    /// The rider's low-battery level. Optional so summaries saved by an older build still decode.
    var reserve: Int?

    init(battery: Int?, range: String?, odometer: String?, unit: String, asOf: Date, riding: Bool,
         accent: WatchAccent, focus: WatchComplicationFocus, reserve: Int? = nil) {
        self.battery = battery.map { min(100, max(0, $0)) }
        self.range = range
        self.odometer = odometer
        self.unit = unit
        self.asOf = asOf
        self.riding = riding
        self.accent = accent
        self.focus = focus
        self.reserve = reserve
    }

    /// Built from the latest packet that carried board readings. Nil until one arrives.
    init?(readings packet: WatchPacket?, settings: WatchDashboard) {
        guard let packet, packet.connected else { return nil }
        let battery = packet.lastKnown(.battery).flatMap { Int($0.value) }
        let range = packet.lastKnown(.range)
        let odometer = packet.lastKnown(.odometer)
        guard battery != nil || range != nil || odometer != nil else { return nil }
        self.init(battery: battery, range: range?.value, odometer: odometer?.value,
                  unit: range?.unit ?? odometer?.unit ?? "", asOf: packet.sentAt,
                  riding: packet.rideStart != nil, accent: settings.accent, focus: settings.complication,
                  reserve: packet.reserve)
    }

    /// At or below the rider's low-battery level, or 15% from an older iPhone.
    var isLow: Bool { battery.map { $0 <= (reserve ?? WatchPacket.defaultReserve) } ?? false }

    /// About four characters, like the iPhone's circular Lock Screen widget: "now", "25m", "9h", "3d".
    func shortAge(at time: Date) -> String {
        let age = max(0, time.timeIntervalSince(asOf))
        switch age {
        case ..<300: return "now"
        case ..<3600: return "\(Int(age / 300) * 5)m"
        case ..<86400: return "\(Int(age / 3600))h"
        default: return "\(min(99, Int(age / 86400)))d"
        }
    }

    /// The rectangular complication's line for old values. A clock time alone could be from any day.
    func lastRead(at time: Date) -> String {
        let age = shortAge(at: time)
        return age == "now" ? "Last read just now" : "Last read \(age) ago"
    }

    /// Times after it goes stale when the short age changes. Entries cost no reloads.
    func ageSteps(after now: Date) -> [Date] {
        let stale = asOf.addingTimeInterval(Self.staleAfter)
        let steps = (1...23).map { asOf.addingTimeInterval(Double($0) * 3600) } +
            (1...7).map { asOf.addingTimeInterval(Double($0) * 86400) }
        return ([stale] + steps).filter { $0 >= stale && $0 > now }.sorted()
    }

    func isStale(at time: Date) -> Bool {
        time.timeIntervalSince(asOf) >= Self.staleAfter
    }

    static let unknown = "—"

    /// The value of the chosen reading, or a dash. The unit stands alone under it, and goes with a missing value.
    var focusValue: String { focused ?? Self.unknown }
    var focusUnit: String { focused == nil || focus == .battery ? "" : unit }
    /// The chosen reading with its unit. Nil when the board hasn't reported it. A range is an estimate and looks like one.
    var focusText: String? {
        focused.map { focus == .battery ? "\($0)%" : focus == .range ? "≈\($0) \(unit)" : "\($0) \(unit)" }
    }

    private var focused: String? {
        switch focus {
        case .battery: battery.map(String.init)
        case .range: range
        case .odometer: odometer
        }
    }

    /// "82% · ≈6.8 mi left". Only what is known, so a missing range never reads as "— left".
    var mainText: String { joined([battery.map { "\($0)%" }, range.map { "≈\($0) \(unit) left" }]) ?? "Charge not read yet" }

    /// One line above the clock: the charge, then the range, or the age once it is old.
    func inlineText(at time: Date) -> String {
        joined([battery.map { "\($0)%" }, isStale(at: time) ? shortAge(at: time) : range.map { "≈\($0) \(unit)" }]) ?? "Coastal"
    }

    var spokenText: String {
        joined([battery.map { "Battery \($0) percent" }, range.map { "about \($0) \(unit) left" }], by: ", ") ?? "Charge not read yet"
    }

    private func joined(_ parts: [String?], by separator: String = " · ") -> String? {
        let known = parts.compactMap { $0 }
        return known.isEmpty ? nil : known.joined(separator: separator)
    }

    static func load(from defaults: UserDefaults?) -> WatchComplication? {
        guard let data = defaults?.data(forKey: key), data.count <= 4096 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save(to defaults: UserDefaults?) {
        guard let defaults, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

/// WidgetKit gives a frequently viewed widget roughly 40 to 70 reloads a day, and reloads while
/// the app is in the foreground do not count. Reload only for a visible change, and space out
/// background reloads so a long ride cannot use the day's budget.
struct ComplicationReloadPolicy: Equatable, Sendable {
    static let backgroundSpacing: TimeInterval = 20 * 60
    static let foregroundSpacing: TimeInterval = 60
    static let batteryStep = 5
    /// At most about two reloads an hour for unchanged values.
    static let refreshBeforeStale = WatchComplication.staleAfter - 5 * 60

    private(set) var shown: WatchComplication?
    private(set) var reloadedAt: Date?

    mutating func shouldReload(_ next: WatchComplication, at now: Date, foreground: Bool) -> Bool {
        guard let shown, let reloadedAt else { return commit(next, now) }
        let visible = shown.focus != next.focus || shown.accent != next.accent ||
            shown.unit != next.unit || shown.riding != next.riding || shown.reserve != next.reserve
        if visible { return commit(next, now) }
        // Identical readings still move "as of". Reload before the timeline marks them old.
        if next.asOf.timeIntervalSince(shown.asOf) >= Self.refreshBeforeStale { return commit(next, now) }
        let changed = shown.battery != next.battery || shown.range != next.range || shown.odometer != next.odometer
        guard changed else { return false }
        let elapsed = now.timeIntervalSince(reloadedAt)
        if foreground { return elapsed >= Self.foregroundSpacing ? commit(next, now) : false }
        let jump = abs((shown.battery ?? 0) - (next.battery ?? 0)) >= Self.batteryStep
        return jump || elapsed >= Self.backgroundSpacing ? commit(next, now) : false
    }

    private mutating func commit(_ next: WatchComplication, _ now: Date) -> Bool {
        shown = next
        reloadedAt = now
        return true
    }
}

/// `transferCurrentComplicationUserInfo` has a small daily budget, and Apple engineers report it
/// does not wake WidgetKit complications, so it is a best-effort extra. Send only meaningful
/// changes and keep a reserve.
struct ComplicationTransferPolicy: Equatable, Sendable {
    static let reserve = 5
    static let spacing: TimeInterval = 30 * 60
    static let batteryStep = 5

    private var sent: WatchComplication?
    private var sentAt: Date?

    /// `force` sends the final snapshot when the board disconnects, budget permitting.
    mutating func shouldSend(_ next: WatchComplication, at now: Date, enabled: Bool, remaining: Int,
                             force: Bool = false) -> Bool {
        guard enabled, remaining > Self.reserve, sent != next else { return false }
        if !force, let sent, let sentAt {
            let jump = abs((sent.battery ?? 0) - (next.battery ?? 0)) >= Self.batteryStep
            let state = sent.riding != next.riding || sent.focus != next.focus || sent.accent != next.accent
            let due = now.timeIntervalSince(sentAt) >= Self.spacing && sent.battery != next.battery
            guard jump || state || due else { return false }
        }
        sent = next
        sentAt = now
        return true
    }
}
