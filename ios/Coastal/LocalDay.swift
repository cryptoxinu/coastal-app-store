import Foundation

extension Date {
    /// "2026-12-23" where the rider is. `.iso8601` alone answers in GMT, which is already tomorrow on a US evening.
    func localDay(in zone: TimeZone = .current) -> String {
        formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day())
    }
}
