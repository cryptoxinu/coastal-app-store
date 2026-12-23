import SwiftUI

enum BoardCard: String, CaseIterable, Codable {
    case setup, mode, lights, trip, odometer, speed, batteryDetails, weather, lastRide

    var title: String {
        switch self {
        case .setup: "Setup"
        case .mode: "Ride mode"
        case .lights: "Beams"
        case .trip: "Trip distance"
        case .odometer: "Odometer"
        case .speed: "Speed"
        case .batteryDetails: "Battery details"
        case .weather: "Weather and road"
        case .lastRide: "Last ride"
        }
    }

    var reading: Field? {
        switch self {
        case .mode: .mode
        case .lights: .lights
        case .trip, .odometer: .odometer
        case .speed: .speed
        case .batteryDetails: .battery
        default: nil
        }
    }
}

enum BoardAccent: String, CaseIterable, Codable, Sendable {
    case ember, sky, lilac, rose

    func rgb(dark: Bool) -> Int {
        switch self {
        case .ember: dark ? 0xFF671D : 0xA63900
        case .sky: dark ? 0x75BEFF : 0x005DA5
        case .lilac: dark ? 0xC2A1FF : 0x6632AE
        case .rose: dark ? 0xFF91C0 : 0xA61E60
        }
    }

    static let foreground = Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? .white : .black })

    var color: Color {
        Color(uiColor: UIColor { traits in
            let value = rgb(dark: traits.userInterfaceStyle != .light)
            return UIColor(red: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}

/// Only optional details have identifiers. Charge, notices and ride controls live outside this list.
struct DashboardLayout: Codable, Equatable {
    static var key: String {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-test-dashboard") { return "test.dashboardLayout" }
        #endif
        return "dashboardLayout"
    }
    private(set) var version = 1
    private(set) var order = BoardCard.allCases.map(\.rawValue)
    private var hidden: Set<String> = ["speed", "batteryDetails", "weather", "lastRide"]
    var accent = BoardAccent.ember

    init() {}

    static func read(_ data: Data) -> Self {
        guard var value = try? JSONDecoder().decode(Self.self, from: data), value.version > 0,
              !value.order.isEmpty, Set(value.order).count == value.order.count else { return Self() }
        for card in BoardCard.allCases where !value.order.contains(card.rawValue) {
            value.order.append(card.rawValue)
            if !Self().shows(card) { value.hidden.insert(card.rawValue) }
        }
        return value
    }

    var cards: [BoardCard] { order.compactMap(BoardCard.init(rawValue:)) }
    func shows(_ card: BoardCard) -> Bool { !hidden.contains(card.rawValue) }

    mutating func toggle(_ card: BoardCard) {
        if shows(card) { hidden.insert(card.rawValue) } else { hidden.remove(card.rawValue) }
    }

    mutating func move(_ offsets: IndexSet, to destination: Int) {
        var known = cards
        known.move(fromOffsets: offsets, toOffset: destination)
        replaceKnown(with: known)
    }

    private mutating func replaceKnown(with cards: [BoardCard]) {
        var next = cards.makeIterator()
        order = order.map { name in
            guard BoardCard(rawValue: name) != nil else { return name }
            return next.next()?.rawValue ?? name
        }
    }

    mutating func reset() {
        replaceKnown(with: BoardCard.allCases)
        hidden = hidden.filter { BoardCard(rawValue: $0) == nil }.union(Self().hidden)
        accent = .ember
    }

    func rows(beams: Bool) -> [[BoardCard]] {
        var rows = [[BoardCard]]()
        for card in cards where shows(card) && (card != .lights || beams) {
            switch (rows.last?.first, card) {
            case (.mode, .lights), (.lights, .mode), (.trip, .odometer), (.odometer, .trip):
                rows[rows.count - 1].append(card)
            default: rows.append([card])
            }
        }
        return rows
    }
}
