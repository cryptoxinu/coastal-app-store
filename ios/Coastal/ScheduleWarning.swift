import Foundation
import Observation
import OSLog
import UserNotifications

/// Says when the transit timetables are about to run out, so they get updated before Plan's times go wrong.
/// Each timetable part names the last day it covers. An optional timetable server can supply newer parts.
struct ScheduleWarning: Equatable, Sendable {
    /// Days of warning before a schedule ends.
    static let lead = 7

    /// One mode's timetable and its last day.
    struct Mode: Equatable, Sendable {
        let line: String
        let last: Date
        let ended: Bool
    }

    /// Every mode whose schedule ends within `lead` days or has ended, soonest first. Never empty.
    let modes: [Mode]
    var zone = RegionPack.bundled.timeZone

    /// "Bus schedule ended Jan 2. Subway schedule ends Jan 10. Plan's bus times are out of date until it's updated."
    var text: String {
        var sentences: [String] = []
        for last in modes.map(\.last).uniqued() {
            let same = modes.filter { $0.last == last }, lines = same.map(\.line)
            let day = last.formatted(Date.FormatStyle(timeZone: zone).month(.abbreviated).day())
            let verb = same[0].ended ? "ended" : lines.count == 1 ? "ends" : "end"
            sentences.append("\(Self.list(lines)) \(lines.count == 1 ? "schedule" : "schedules") \(verb) \(day).")
        }
        let ended = modes.filter(\.ended).map(\.line).uniqued()
        if ended.isEmpty {
            sentences.append("Plan’s times may be wrong after that.")
        } else {
            sentences.append("Plan’s \(Self.list(ended).lowercased()) times are out of date until \(ended.count == 1 ? "it’s" : "they’re") updated.")
        }
        return sentences.joined(separator: " ")
    }

    private static func list(_ lines: [String]) -> String {
        lines.enumerated().map { $0 == 0 ? $1 : $1.lowercased() }.joined(separator: " and ")
    }

    /// Each schedule that runs out within `lead` days of `now` or already has. An ended one never hides the next.
    static func check(_ ends: [TransitPart: ServiceDay], now: Date, calendar: Calendar = ServiceDay.calendar) -> ScheduleWarning? {
        let today = calendar.startOfDay(for: now)
        let modes = dated(ends, calendar: calendar).compactMap { part, last -> Mode? in
            let days = calendar.dateComponents([.day], from: today, to: last).day ?? 0
            return days <= lead ? Mode(line: line(part), last: last, ended: days < 0) : nil
        }
        return modes.isEmpty ? nil : ScheduleWarning(modes: modes, zone: calendar.timeZone)
    }

    /// Each part's last day as a New York date, soonest first, then bus before subway.
    private static func dated(_ ends: [TransitPart: ServiceDay], calendar: Calendar) -> [(TransitPart, Date)] {
        ends.compactMap { part, through in day(String(through.value), calendar: calendar).map { (part, $0) } }
            .sorted { ($0.1, line($0.0)) < ($1.1, line($1.0)) }
    }

    private static let calendar = ServiceDay.calendar
    static let dayFormat = Date.FormatStyle(timeZone: calendar.timeZone).month(.abbreviated).day()

    static func line(_ part: TransitPart) -> String { part == .bus ? "Bus" : "Subway" }

    /// "20270102" to the start of that day in New York.
    static func day(_ through: String, calendar: Calendar = ServiceDay.calendar) -> Date? {
        guard through.count == 8, let year = Int(through.prefix(4)), let month = Int(through.dropFirst(4).prefix(2)),
              let day = Int(through.suffix(2)) else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    static func day(_ through: ServiceDay) -> Date? { day(String(through.value)) }

    // MARK: Reminders

    /// Every reminder's identifier starts with this. Builds before 20 used it alone for their single reminder.
    private static let reminderID = "schedule-ends"

    /// A reminder at 9 AM three days before each schedule ends, one per last day, each with its own identifier. Only
    /// when notifications are already allowed: Coastal doesn't ask for permission just for this. Reminders for days no
    /// longer wanted, such as a part a newer timetable replaced, are removed whether or not notifications are allowed.
    static func scheduleReminders(_ ends: [TransitPart: ServiceDay], now: Date = .now, center: ReminderCenter = .live,
                                  calendar: Calendar = ServiceDay.calendar) async {
        let wanted = reminders(ends, now: now, calendar: calendar)
        let ids = Set(wanted.map(\.identifier))
        // Removal runs on a background thread, so a wanted identifier is never removed: adding it again replaces it.
        let stale = await center.pending().filter { ($0 == reminderID || $0.hasPrefix(reminderID + "-")) && !ids.contains($0) }
        if !stale.isEmpty { center.remove(stale) }
        guard await center.allowed() else { return }
        for request in wanted {
            do { try await center.add(request) } catch {
                Logger(subsystem: "Coastal", category: "Plan").error("Schedule reminder not added, code \((error as NSError).code).")
            }
        }
    }

    /// One reminder per last day whose 9 AM three days before is still ahead. Modes ending the same day share one.
    static func reminders(_ ends: [TransitPart: ServiceDay], now: Date, calendar: Calendar = ServiceDay.calendar) -> [UNNotificationRequest] {
        let dates = dated(ends, calendar: calendar)
        return Set(ends.values).sorted { $0.value < $1.value }.compactMap { through in
            // 9 on the clock, also on the Sunday the clocks change.
            guard let last = day(String(through.value), calendar: calendar), let before = calendar.date(byAdding: .day, value: -3, to: last),
                  let remind = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: before), remind > now else { return nil }
            let content = UNMutableNotificationContent()
            content.title = "Transit schedule ends soon"
            content.body = ScheduleWarning(modes: dates.filter { $0.1 == last }.map { Mode(line: line($0.0), last: last, ended: false) }, zone: calendar.timeZone).text
            // The trigger otherwise reads the parts in the phone's own zone, which moves the reminder when the owner travels.
            var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: remind)
            parts.timeZone = calendar.timeZone
            return UNNotificationRequest(identifier: "\(reminderID)-\(through.value)", content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
        }
    }
}

private extension Sequence where Element: Equatable {
    /// The elements in order, each once.
    func uniqued() -> [Element] { reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
}

/// The parts of `UNUserNotificationCenter` the reminder uses, so tests can stand in for it.
struct ReminderCenter: Sendable {
    /// Whether notifications are already allowed. Coastal never asks just for the reminder.
    var allowed: @Sendable () async -> Bool
    /// The identifiers of the app's pending requests.
    var pending: @Sendable () async -> [String]
    var remove: @Sendable ([String]) -> Void
    var add: @Sendable (UNNotificationRequest) async throws -> Void

    static let live = ReminderCenter(
        allowed: { [.authorized, .provisional].contains(await UNUserNotificationCenter.current().notificationSettings().authorizationStatus) },
        pending: { await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier) },
        remove: { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: $0) },
        add: { try await UNUserNotificationCenter.current().add($0) })
}

/// The current warning, shared by the Board and Plan tabs. Checked when the app comes forward and after a
/// new timetable arrives.
@MainActor @Observable
final class ScheduleStatus {
    static let shared = ScheduleStatus(region: {
        RegionPack.lastLocation.flatMap { RegionPack.covering($0) }
    }, defaults: .standard)
    private let defaults: UserDefaults?
    private let region: () -> RegionPack?
    private var pack: RegionPack?
    private var revision = 0
    private static let lastKey = "plan.region"

    /// Keep only an identifier, never either endpoint, for the next launch.
    @discardableResult
    func planned(in next: RegionPack?, now: Date = .now) -> Task<Void, Never>? {
        defaults?.set(next?.id, forKey: Self.lastKey)
        guard select(next) else { return nil }
        return Task { await check(now: now) }
    }

    @discardableResult private func select(_ next: RegionPack?) -> Bool {
        guard next?.id != pack?.id else { return false }
        pack = next
        warning = nil
        cached = nil
        revision += 1
        return true
    }
    private var deletions = 0

    func clearForDeletion() {
        deletions += 1
        revision += 1
        pack = nil
        warning = nil
        cached = nil
    }

    private(set) var warning: ScheduleWarning?
    /// Goes up each time a check here activates a newer timetable, so Plan knows to reload its copy.
    private(set) var updates = 0
    /// Reads every timetable part's last day. The answer is kept until a newer part is activated.
    @ObservationIgnored private let read: @Sendable (RegionPack) async -> [TransitPart: ServiceDay]
    @ObservationIgnored private var cached: (generation: Int, ends: [TransitPart: ServiceDay])?
    /// Checks for a newer timetable when one is due. True when one was activated.
    @ObservationIgnored private let refresh: @Sendable (RegionPack) async -> Bool
    @ObservationIgnored private let center: ReminderCenter

    init(region: @escaping () -> RegionPack?, defaults: UserDefaults? = nil, center: ReminderCenter = .live,
         ends: @escaping @Sendable (RegionPack) async -> [TransitPart: ServiceDay] = { await $0.store.ends() },
         refresh: @escaping @Sendable (RegionPack) async -> Bool = { pack in
             guard let url = pack.updates else { return false }
             return await pack.store.refreshIfDue(base: url, at: .now)
         }) {
        self.region = region
        self.defaults = defaults
        self.read = ends
        self.refresh = refresh
        self.center = center
    }

    convenience init(ends read: @escaping @Sendable () async -> [TransitPart: ServiceDay],
                     refresh: @escaping @Sendable () async -> Bool = { false }, center: ReminderCenter = .live) {
        self.init(region: { .bundled }, center: center, ends: { _ in await read() }, refresh: { _ in await refresh() })
    }

    /// While a warning shows, also checks for a newer timetable when one is due, so the warning clears once the
    /// update is out without waiting for Plan to be opened. An unreachable timetable server changes nothing here.
    func check(now: Date = .now) async {
        let started = deletions
        let last = defaults?.string(forKey: Self.lastKey)
        select(RegionPack.all.first { $0.id == last } ?? region())
        let version = revision
        guard let pack else {
            await ScheduleWarning.scheduleReminders([:], now: now, center: center)
            if revision != version, started == deletions { await check(now: now) }
            return
        }
        let current = await ends(for: pack)
        guard revision == version else { return }
        warning = ScheduleWarning.check(current, now: now, calendar: pack.calendar)
        if warning != nil, await refresh(pack) { updates += 1 }
        guard revision == version else { return }
        let latest = await ends(for: pack)
        guard revision == version else { return }
        warning = ScheduleWarning.check(latest, now: now, calendar: pack.calendar)
        await ScheduleWarning.scheduleReminders(latest, now: now, center: center, calendar: pack.calendar)
        if revision != version, started == deletions { await check(now: now) }
    }

    /// The parts' last days, read again only after a newer part was activated.
    private func ends(for pack: RegionPack) async -> [TransitPart: ServiceDay] {
        let generation = TimetableStore.activations
        if let cached, cached.generation == generation { return cached.ends }
        let version = revision
        let result = await read(pack)
        if version == revision { cached = (generation, result) }
        return result
    }
}
