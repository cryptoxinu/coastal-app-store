import Foundation

/// Transit and plan times, told by the clocks where the trip is and not by the phone's own setting, so "1:45 AM" is
/// what the station's sign says. The iPhone and the Watch both format with it, so they agree.
enum RegionClock {
    /// A time on another date and farther off than this names its day: tomorrow's first train, but not the 12:05 AM one
    /// at 11:50 PM.
    static let namesDayAfter: TimeInterval = 3 * 3600

    /// "1:45 AM". With `now`, "Thu 5:12 AM" for another day's. The zone is named, "1:45 AM EST", only when the phone's
    /// clock reads differently at that moment.
    static func time(_ date: Date, in zone: TimeZone, now: Date? = nil, phone: TimeZone = .current) -> String {
        let text = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone)) + suffix(date, in: zone, phone: phone)
        guard let now, abs(date.timeIntervalSince(now)) > namesDayAfter else { return text }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard !calendar.isDate(date, inSameDayAs: now) else { return text }
        return date.formatted(Date.FormatStyle(timeZone: zone).weekday(.abbreviated)) + " " + text
    }

    /// "Times in EST", said once above a list of bare times. Nil when the phone's clock reads the same.
    static func zoneNote(at date: Date, in zone: TimeZone, phone: TimeZone = .current) -> String? {
        let name = suffix(date, in: zone, phone: phone)
        return name.isEmpty ? nil : "Times in" + name
    }

    /// "3 PM", for weather that comes by the hour.
    static func hour(_ date: Date, in zone: TimeZone, phone: TimeZone = .current) -> String {
        date.formatted(Date.FormatStyle(timeZone: zone).hour()) + suffix(date, in: zone, phone: phone)
    }

    private static func suffix(_ date: Date, in zone: TimeZone, phone: TimeZone) -> String {
        guard zone.secondsFromGMT(for: date) != phone.secondsFromGMT(for: date) else { return "" }
        return zone.abbreviation(for: date).map { " " + $0 } ?? ""
    }
}
