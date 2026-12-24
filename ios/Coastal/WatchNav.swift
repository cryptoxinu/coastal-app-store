import Foundation

/// Trip navigation for the Watch: the current leg, next turn and a short piece of the accepted line.
/// Sent as a live message while the Watch is reachable, and without its tap in the application context,
/// so the Watch app shows the leg when opened. Never saved to HealthKit or complications.
struct WatchNav: Codable, Equatable, Sendable {
    static let paused = "Turns paused. Stop safely."
    /// The phone's words at the end of a trip, which tell an arrival from any other end.
    static let arrived = "You’ve arrived"
    static let key = "coastal.nav"
    static let version = 1
    static let maximumBytes = 8_192
    static let maximumPoints = 40
    /// About five lines on the smallest Watch. Apple's instructions and stop names are rarely longer.
    static let maximumText = 80
    /// A tap older than this would arrive after the turn, so it isn't played.
    static let tapWindow: TimeInterval = 4
    /// The trip ends on the phone. A Watch that heard nothing for this long stops showing it.
    static let forgetAfter: TimeInterval = 30 * 60
    /// "Arrived", or why the trip ended, stays this long, as on the phone.
    static let farewellFor: TimeInterval = 60
    /// While a trip holds the Watch's workout, the phone repeats its last packet this often, so a long ride without a
    /// fix, underground, never looks like a phone gone quiet.
    static let keepAlive: TimeInterval = 10 * 60

    enum Leg: String, Codable, Sendable { case skate, walk, transit }

    struct Point: Codable, Equatable, Sendable {
        let lat: Double
        let lon: Double
    }

    struct Transit: Codable, Equatable, Sendable {
        let line: String
        let board: String
        let exit: String
        let stops: Int?
        /// Only from stops actually passed. Nil when unknown, as underground.
        let stopsLeft: Int?
        // S21, optional so a Watch with the older decoder still reads the packet, and the version stays 1.
        /// "Board", "Ride" or "Exit".
        var action: String? = nil
        var toward: String? = nil
        /// The run's departure from the boarding stop.
        var departs: Date? = nil
        /// "live", "live boarding" or "scheduled": where `departs` comes from.
        var source: String? = nil
        /// The next stop's name, known from stops counted or a live arrival. Otherwise see `nextAbout`.
        var next: String? = nil
        /// The run's arrival at the exit, shown instead of `departs` once aboard. Live only when `source` is "live".
        var arrives: Date? = nil
        /// The next stop by the timetable's times alone: an estimate, shown as one.
        var nextAbout: String? = nil
        /// A line the live feed swapped in goes to the stop to get off, not toward its terminal.
        var to: String? = nil
        /// When the live times were fetched. Nil for scheduled ones.
        var fetched: Date? = nil
        /// Set on the Watch once the times have expired: whole minutes since they were last seen, shown with an estimate
        /// and no action. The phone never sends it.
        var lastSeen: Int? = nil
        /// The zone the times are told in, by identifier, as on the phone. Nil from an older phone: the Watch's own.
        var zone: String? = nil

        /// Live times last this long after their fetch, as on the phone (`LiveTransit.staleAfter`). A phone that says
        /// nothing for as long leaves its times aged too, live or not.
        static let feedLife: TimeInterval = 300

        /// The times as an estimate last seen at `asOf`: no action, since Board, Ride or Exit may no longer hold, no source
        /// word and no next stop. Aboard, the arrival; before, the departure.
        func aged(asOf: Date, now: Date) -> Transit {
            var aged = self
            let aboard = action == "Ride" || action == "Exit"
            // Aboard, a departure already past is no use, even with no arrival to show.
            if aboard { aged.departs = nil } else { aged.arrives = nil }
            aged.action = nil
            aged.source = nil
            aged.next = nil
            aged.nextAbout = nil
            aged.lastSeen = Int(now.timeIntervalSince(asOf) / 60)
            return aged
        }

        /// The leg in words, for VoiceOver: the action first, then the line and where it goes, then the time with
        /// its source word (the departure, or the arrival once aboard), the stop to get off at, stops left and the next stop, known or about. The time is formatted on the Watch, in its own locale.
        func rows(stopsLeft shownLeft: Int?) -> [String] {
            var rows: [String] = []
            if let action { rows.append(action) }
            rows.append(toward.map { "\(line) toward \($0)" } ?? to.map { "\(line) to \($0)" } ?? line)
            let zone = zone.flatMap { TimeZone(identifier: $0) } ?? .current
            // Aboard, the useful time is the arrival. The words match the phone's.
            // Aged, in the phone's words: "about 1:45 AM · last seen 6 min ago".
            if let lastSeen, let time = arrives ?? departs {
                let about = "about \(RegionClock.time(time, in: zone)) · last seen \(lastSeen) min ago"
                rows.append(arrives == nil ? about : "Arrive \(about)")
            } else if action == "Ride" || action == "Exit", let arrives {
                rows.append("Arrive \(RegionClock.time(arrives, in: zone))"
                            + (source.map { $0 == "live boarding" ? " · scheduled" : " · \($0)" } ?? ""))
            } else if let departs {
                rows.append("\(RegionClock.time(departs, in: zone))"
                            + (source.map { $0 == "live boarding" ? " · live · arrival scheduled" : " · \($0)" } ?? ""))
            }
            rows.append("Get off at \(exit)")
            // Never a guess: with no stop count from the timetable, no number shows.
            if let count = shownLeft.map({ "\($0) stop\($0 == 1 ? "" : "s") left" })
                ?? stops.map({ "\($0) stop\($0 == 1 ? "" : "s") total" }) { rows.append(count) }
            if let next {
                rows.append("Next: \(next)")
            } else if let nextAbout {
                rows.append("Next stop about \(nextAbout)")
            }
            return rows
        }
    }

    /// `id` tells a repeat from a new cue; `kind` tells a turn ahead from leaving the route.
    struct Tap: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable { case turn, alert }
        let id: String
        let kind: Kind
    }

    var version = Self.version
    let trip: UUID
    /// Grows with every message of a trip, so an older one arriving late is dropped. Int64, because `Int` is 32 bits on
    /// Watches that run the arm64_32 slice; the phone also keeps it small (tenths of a second since the trip began).
    let sequence: Int64
    let sentAt: Date
    /// The distance is shown until then. A turn expires at predicted passage.
    let validUntil: Date
    var ended = false
    var leg: Leg
    var title: String
    var symbol: String
    var distance: String?
    var text: String
    var status: String?
    var progress: Double
    var path: [Point] = []
    var position: Point?
    var transit: Transit?
    /// Set on the message that should tap the wrist, once per cue.
    var tap: Tap?
    /// The trip is a Watch workout the phone started: the Watch keeps it through a ride on the way
    /// and ends it with the trip. Nil for a trip without one, and from older phones.
    var workout: Bool?
    /// The phone's attempt at the trip's workout: a Resume opens a new one under the same trip, and a late end of an
    /// earlier attempt can't end it. Nil without a workout, and from older phones.
    var attempt: Int?
    // Optional, so an older Watch still reads the packet and the version stays 1. Without them the Watch does with the text.
    /// The street the turn leads to, by itself.
    var street: String? = nil
    /// The turn after this one, as `symbol`, sent only when it follows so closely that there's no time to look again.
    var thenSymbol: String? = nil
    /// The maneuver is a roundabout, and `symbol` is the way out of it.
    var roundabout: Bool? = nil

    /// A trip's last packet: who, which message, that it ended and why, and what the Watch's workout needs. No leg,
    /// line, position, distance or station.
    static func end(trip: UUID, sequence: Int64, at now: Date, text: String, tap: Tap?, workout: Bool?, attempt: Int?) -> WatchNav {
        var nav = WatchNav(trip: trip, sequence: sequence, sentAt: now, validUntil: now, ended: true, leg: .skate, title: "",
                           symbol: "flag.checkered", text: clip(text), progress: 0, tap: tap)
        nav.workout = workout
        nav.attempt = attempt
        return nav
    }

    func isFresh(at now: Date) -> Bool { now < validUntil }

    /// When the train or bus times stop holding: the live feed's expiry, or the phone's silence.
    var transitExpires: Date? { transit.map { ($0.fetched ?? sentAt) + Transit.feedLife } }

    /// When the page redraws: the distance ages, the train's times expire, then each minute "last seen" counts on, for
    /// an hour.
    var redraws: [Date] {
        guard let transit, let expires = transitExpires else { return [validUntil] }
        let seen = transit.fetched ?? sentAt
        let minutes = (Int(Transit.feedLife / 60) + 1)...(Int(Transit.feedLife / 60) + 60)
        // The minutes to a departure count down by themselves.
        let countdown = transit.action == "Board" ? transit.departs.map { departs in (-1...60).map { departs - Double($0) * 60 } } ?? [] : []
        return ([validUntil, expires] + minutes.map { seen + Double($0) * 60 } + countdown).sorted()
    }

    /// The same, led by `now`. SwiftUI draws a timeline as if its first date had come, so one that starts later shows
    /// a current turn as already old.
    func redraws(from now: Date) -> [Date] { [now] + redraws.filter { $0 > now } }

    /// The train or bus as the Watch shows it now: as sent, or once expired an aged estimate.
    func shownTransit(at now: Date) -> Transit? {
        guard let transit, let expires = transitExpires, now >= expires else { return transit }
        return transit.aged(asOf: transit.fetched ?? sentAt, now: now)
    }

    /// What the Watch shows at a moment. Only a distance ages: once it is old, the arrow and instruction give way
    /// to a pause warning, so an old turn is never taken as current. A leg,
    /// a train or a Maps step keep their words, so a train underground isn't flagged (Screens M7, RidesWatch M1).
    /// A stop count, counted from stops passed, is hidden once old.
    struct Shown: Equatable, Sendable {
        var symbol: String
        /// True for an arrow that is still current, drawn in the accent color.
        var current: Bool
        var distance: String?
        var text: String
        var status: String?
        var stopsLeft: Int?
    }

    func shown(at now: Date) -> Shown {
        guard !isFresh(at: now) else {
            return Shown(symbol: symbol, current: true, distance: distance, text: text, status: status, stopsLeft: transit?.stopsLeft)
        }
        guard distance != nil else { return Shown(symbol: symbol, current: true, text: text) }
        return Shown(symbol: "location.slash", current: false, text: Self.paused)
    }

    func encoded() throws -> Data { try JSONEncoder().encode(self) }

    /// The trip's entry in the application context after this message, without its tap. An end stays there, so a
    /// Watch that was out of reach when the trip ended clears it the next time it reads the context (RidesWatch M2).
    /// The context lasts, so it holds no coordinate, station or street: those go only in live messages. Words name places too, so only the leg stays, and the Watch says to check iPhone until a live message comes.
    var contextEntry: WatchNav {
        var quiet = self
        quiet.tap = nil
        quiet.path = []
        quiet.position = nil
        quiet.transit = nil
        quiet.distance = nil
        quiet.status = nil
        quiet.street = nil
        quiet.thenSymbol = nil
        quiet.roundabout = nil
        guard !ended else {
            // An end's words are Coastal's own: why it ended.
            quiet.title = ""
            return quiet
        }
        quiet.title = switch leg {
        case .skate: "Skating"
        case .walk: "Walking"
        case .transit: "On transit"
        }
        quiet.symbol = leg == .transit ? "iphone" : "location.slash"
        quiet.text = leg == .transit ? "Check iPhone" : Self.paused
        return quiet
    }

    /// Says anything of where the rider is or goes. Only an end, built by `end(...)`, says nothing of a place.
    var holdsPlace: Bool {
        !ended || !title.isEmpty || distance != nil || status != nil || !path.isEmpty || position != nil || transit != nil || street != nil
    }

    /// Cut at a word, with an ellipsis, when longer than `maximumText`.
    static func clip(_ text: String) -> String {
        guard text.count > maximumText else { return text }
        let cut = text.prefix(maximumText - 1)
        let words = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return words.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }
}

// MARK: - What the Watch draws

extension WatchNav {
    /// A turn as the Watch draws it: one family of arrows, a pin at the end.
    struct Maneuver: Equatable, Sendable {
        enum Shape: Equatable, Sendable, CaseIterable { case straight, slight, turn, sharp, uTurn, arrive }
        var shape: Shape
        var left = false
        var roundabout = false

        init(_ shape: Shape, left: Bool = false, roundabout: Bool = false) {
            self.shape = shape
            self.left = left
            self.roundabout = roundabout
        }

        /// From the symbol the phone names. Nil for a symbol that isn't a turn.
        init?(symbol: String, roundabout: Bool = false) {
            switch symbol {
            case "arrow.up": self.init(.straight)
            case "arrow.up.left": self.init(.slight, left: true)
            case "arrow.up.right": self.init(.slight)
            case "arrow.turn.up.left": self.init(.turn, left: true)
            case "arrow.turn.up.right": self.init(.turn)
            case "arrow.turn.down.left": self.init(.sharp, left: true)
            case "arrow.turn.down.right": self.init(.sharp)
            case "arrow.uturn.down": self.init(.uTurn)
            case "mappin.and.ellipse": self.init(.arrive)
            default: return nil
            }
            self.roundabout = roundabout && shape != .uTurn && shape != .arrive
        }

        /// For VoiceOver.
        var name: String {
            let side = left ? "left" : "right"
            return switch shape {
            case .straight: "straight"
            case .slight: "slight \(side)"
            case .turn: side
            case .sharp: "sharp \(side)"
            case .uTurn: "U-turn"
            case .arrive: "arrive"
            }
        }
    }

    /// The next turn, read in half a second: which way, how far, which street.
    struct Turn: Equatable, Sendable {
        var maneuver: Maneuver
        /// "350" and "ft", so the unit can step back.
        var amount: String
        var unit: String
        var place: String
        /// Close enough to act on. The page changes color.
        var near: Bool
        /// How much of the approach is done, 0 while the turn is still far off.
        var approach: Double
        var then: Maneuver?
        var note: String?
        var spoken: String
    }

    /// A train or bus leg: when it leaves and from where, then where to get off.
    struct Ride: Equatable, Sendable {
        enum Stage: Equatable, Sendable { case board, aboard, getOff }
        var stage: Stage
        var line: String
        /// "to 8 Av" before boarding, "2 stops left" once aboard.
        var beside: String?
        /// What leads: "5" and "min", "Get off next stop", or the stop to get off at.
        var lead: String
        var unit: String?
        /// "Live · 12:22 AM", or how old the time is.
        var time: String?
        /// Under the lead: where to board, or where to get off when that isn't the lead.
        var stop: String?
        /// The time is an estimate from a while ago.
        var old: Bool
        var note: String?
        var spoken: String
    }

    /// Anything without a turn or a train: one symbol, a few words.
    struct Notice: Equatable, Sendable {
        enum Mood: Equatable, Sendable { case plain, caution, arrived }
        var symbol: String
        var title: String
        var detail: String?
        var mood: Mood
        var spoken: String { [title, detail].compactMap { $0 }.joined(separator: ", ") }
    }

    enum Face: Equatable, Sendable { case turn(Turn), ride(Ride), notice(Notice) }

    func face(at now: Date) -> Face {
        guard !ended else { return .notice(farewell) }
        let shown = shown(at: now)
        if let transit = shownTransit(at: now) {
            // Nothing more is coming, in the phone's title: "L from Bedford Av · no trains listed".
            if transit.action == nil, transit.lastSeen == nil, let none = title.range(of: " · no ") {
                return .notice(Notice(symbol: "clock.badge.xmark", title: "No \(title[none.upperBound...])",
                                      detail: String(title[..<none.lowerBound]), mood: .caution))
            }
            var ride = transit.face(stopsLeft: shown.stopsLeft, fresh: isFresh(at: now), at: now)
            ride.note = shown.status
            return .ride(ride)
        }
        if shown.current, let distance = shown.distance, let maneuver = Maneuver(symbol: symbol, roundabout: roundabout == true) {
            return .turn(turn(maneuver, distance: distance, note: shown.status))
        }
        return .notice(notice(shown))
    }

    /// The next turn while it is current, for the corner of the other pages.
    func nextTurn(at now: Date) -> Turn? {
        if case .turn(let turn) = face(at: now) { turn } else { nil }
    }

    private func turn(_ maneuver: Maneuver, distance: String, note: String?) -> Turn {
        let parts = distance.split(separator: " ", maxSplits: 1).map(String.init)
        // About five seconds out, on a board or on foot, and the stretch before it that the bar fills over.
        let close = leg == .walk ? 20.0 : 50, lead = leg == .walk ? 100.0 : 300
        let meters = Self.meters(distance) ?? .infinity
        let then = thenSymbol.flatMap { Maneuver(symbol: $0) }
        return Turn(maneuver: maneuver, amount: parts.first ?? distance, unit: parts.dropFirst().first ?? "",
                    place: maneuver.shape == .arrive ? destination : street ?? Self.street(in: text) ?? text,
                    near: meters <= close, approach: min(1, max(0, 1 - (meters - close) / (lead - close))), then: then, note: note,
                    spoken: ([distance, text] + [then.map { "then \($0.name)" }, note].compactMap { $0 }).joined(separator: ", "))
    }

    /// Where the leg ends: the title without "Skate to", which the page already says.
    private var destination: String {
        for verb in ["Skate to ", "Walk to "] where title.hasPrefix(verb) { return String(title.dropFirst(verb.count)) }
        return title.isEmpty ? text : title
    }

    private var farewell: Notice {
        guard text != Self.arrived else { return Notice(symbol: "checkmark.circle.fill", title: "Arrived", mood: .arrived) }
        let words = Self.split(text)
        return Notice(symbol: "flag.slash.fill", title: words.title, detail: words.rest, mood: .plain)
    }

    private func notice(_ shown: Shown) -> Notice {
        let words = Self.split(shown.text == title ? destination : shown.text)
        let caution = ["location.slash", "exclamationmark.triangle.fill"].contains(shown.symbol)
        return Notice(symbol: shown.symbol, title: words.title, detail: shown.status ?? words.rest, mood: caution ? .caution : .plain)
    }

    /// "Turns paused. Stop safely." and "Trip ended · No movement" as a title and the rest.
    private static func split(_ text: String) -> (title: String, rest: String?) {
        for mark in [". ", " · "] {
            guard let range = text.range(of: mark) else { continue }
            let rest = text[range.upperBound...]
            return (String(text[..<range.lowerBound]), String(rest.hasSuffix(".") ? rest.dropLast() : rest))
        }
        return (text, nil)
    }

    /// Meters in the phone's own words for a distance: "350 ft", "0.3 mi", "50 m", "1.2 km".
    static func meters(_ distance: String) -> Double? {
        let parts = distance.split(separator: " ")
        guard parts.count == 2, let amount = Double(parts[0].replacingOccurrences(of: ",", with: "")) else { return nil }
        switch parts[1] {
        case "ft": return amount * 0.3048
        case "mi": return amount * 1609.344
        case "m": return amount
        case "km": return amount * 1000
        default: return nil
        }
    }

    /// "Kent Ave" from "Turn left onto Kent Ave": the arrow already says left. A roundabout's exit stays, "2nd exit, Kent
    /// Ave", since no arrow says which. Nil when the instruction names no street, so its own words show.
    static func street(in text: String) -> String? {
        for mark in [" onto ", " toward ", " on "] {
            guard let range = text.range(of: mark, options: .caseInsensitive) else { continue }
            var name = String(text[range.upperBound...])
            if mark == " onto ", let end = name.range(of: " toward ", options: .caseInsensitive) { name = String(name[..<end.lowerBound]) }
            // "on your left" is no street.
            guard !name.lowercased().hasPrefix("your "), !name.isEmpty else { continue }
            if name.hasPrefix("the "), name.dropFirst(4).first?.isUppercase == true { name = String(name.dropFirst(4)) }
            if name.hasSuffix(".") { name = String(name.dropLast()) }
            if mark == " toward " { name = "Toward \(name)" }
            return exit(in: text[..<range.lowerBound]).map { "\($0) exit, \(name)" } ?? name
        }
        return nil
    }

    private static func exit(in text: Substring) -> String? {
        let words = text.lowercased()
        let ordinals = [("first", "1st"), ("second", "2nd"), ("third", "3rd"), ("fourth", "4th"), ("fifth", "5th")]
        return ordinals.first { words.contains("\($0.0) exit") || words.contains("\($0.1) exit") }?.1
    }

    // MARK: Map

    /// The accepted line split at the rider, and the way it runs from there, for a map with the way ahead on top.
    struct Course: Equatable, Sendable {
        var passed: [Point]
        var ahead: [Point]
        /// Degrees clockwise from north.
        var heading: Double
    }

    var course: Course? {
        guard path.count > 1, let position else { return nil }
        let scale = cos(position.lat * .pi / 180)
        // Meters east and north of the rider.
        let local = path.map { (x: ($0.lon - position.lon) * 111_320 * scale, y: ($0.lat - position.lat) * 110_540) }
        var best = (index: 0, share: 0.0, off: Double.infinity)
        for i in local.indices.dropLast() {
            let a = local[i], b = local[i + 1], dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
            guard length > 0 else { continue }
            let share = min(1, max(0, -(a.x * dx + a.y * dy) / length))
            let off = hypot(a.x + dx * share, a.y + dy * share)
            if off < best.off { best = (i, share, off) }
        }
        guard best.off < .infinity else { return nil }
        let from = path[best.index], to = path[best.index + 1]
        let here = Point(lat: from.lat + (to.lat - from.lat) * best.share, lon: from.lon + (to.lon - from.lon) * best.share)
        let start = (x: (here.lon - position.lon) * 111_320 * scale, y: (here.lat - position.lat) * 110_540)
        // The first point far enough off to give a steady direction, else the last one, else the segment itself.
        let rest = local[(best.index + 1)...]
        let target = rest.first { hypot($0.x - start.x, $0.y - start.y) >= 8 }
        let a = target == nil ? local[best.index] : start, b = target ?? local[best.index + 1]
        let heading = atan2(b.x - a.x, b.y - a.y) * 180 / .pi
        return Course(passed: Array(path[...best.index]) + [here], ahead: [here] + Array(path[(best.index + 1)...]),
                      heading: heading < 0 ? heading + 360 : heading)
    }
}

extension WatchNav.Transit {
    /// `fresh`: the phone was heard from in the last seconds, so "next stop" still holds.
    func face(stopsLeft shownLeft: Int?, fresh: Bool, at now: Date) -> WatchNav.Ride {
        let zone = zone.flatMap { TimeZone(identifier: $0) } ?? .current
        let clock = { (date: Date) in RegionClock.time(date, in: zone) }
        let old = lastSeen != nil
        let said = lastSeen.map { "Last seen \($0) min ago" } ?? sourceWord
        let words = rows(stopsLeft: shownLeft).joined(separator: ", ").replacingOccurrences(of: " · ", with: ", ")
        let heading = toward.map { "to \($0)" } ?? to.map { "to \($0)" }

        if action == "Board" || (action == nil && arrives == nil && departs != nil) {
            var face = WatchNav.Ride(stage: .board, line: line, beside: heading, lead: "No time yet", time: said, stop: "At \(board)",
                                     old: old, spoken: "\(words), from \(board)")
            guard let departs else { return face }
            // Down to the last whole minute, never up: a rider must not think there's more time than there is.
            let minutes = Int((departs.timeIntervalSince(now) / 60).rounded(.up)) - 1
            if !old, (0..<60).contains(minutes) || (minutes == -1 && departs + 60 > now) {
                face.lead = minutes > 0 ? "\(minutes)" : "Now"
                face.unit = minutes > 0 ? "min" : nil
                face.time = [said, clock(departs)].compactMap { $0 }.joined(separator: " · ")
                face.spoken = (minutes > 0 ? "\(minutes) minute\(minutes == 1 ? "" : "s"), " : "Now, ") + face.spoken
            } else {
                // The clock's own space may be a narrow one.
                let parts = clock(departs).split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
                face.lead = (old ? "≈" : "") + (parts.first ?? "")
                face.unit = parts.dropFirst().first
            }
            return face
        }

        let count = shownLeft.map { "\($0) stop\($0 == 1 ? "" : "s") left" } ?? stops.map { "\($0) stop\($0 == 1 ? "" : "s") total" }
        if action == "Exit" {
            let lead = !fresh ? "Get off at" : shownLeft == 0 ? "Get off now" : "Get off next stop"
            return WatchNav.Ride(stage: .getOff, line: line, lead: lead, stop: exit, old: false, spoken: "\(lead), \(exit), \(line)")
        }
        let arrival = arrives.map { old ? "≈\(clock($0))" : "Arrive \(clock($0))" }
        return WatchNav.Ride(stage: .aboard, line: line, beside: count, lead: exit,
                             time: arrives == nil && !old ? nil : [arrival, said].compactMap { $0 }.joined(separator: " · "),
                             old: old, spoken: words)
    }

    /// Where the time shown comes from. A feed with only a boarding time says nothing live about the arrival.
    private var sourceWord: String? {
        switch source {
        case "live": "Live"
        case "live boarding": action == "Board" ? "Live" : "Scheduled"
        case "scheduled": "Scheduled"
        default: nil
        }
    }
}

/// What the wrist feels, told apart without looking. Taps are best effort.
enum WatchNavFeel: Equatable, Sendable { case ready, turn, getOff, arrived, ended, alert }

/// Turns the phone's taps into what the wrist feels, and adds one the phone doesn't send: the stop to get off is next.
struct WatchNavFeels: Sendable {
    private var gotOff: [String] = []

    /// `nav` is the packet the tap came with. Each stop to get off at is felt once.
    mutating func feel(_ nav: WatchNav?, tap: WatchNav.Tap.Kind?, now: Date) -> WatchNavFeel? {
        guard let nav else { return nil }
        if let tap {
            guard tap == .turn else { return .alert }
            if nav.ended { return nav.text == WatchNav.arrived ? .arrived : .ended }
            // The phone names a cue's stage last: "3.2.approach", then "3.2.now".
            return nav.tap?.id.hasSuffix(".approach") == true ? .ready : .turn
        }
        guard !nav.ended, let transit = nav.transit, transit.action == "Exit", nav.isFresh(at: now),
              now.timeIntervalSince(nav.sentAt) <= WatchNav.tapWindow else { return nil }
        let key = "\(nav.trip):\(transit.line):\(transit.exit)"
        guard !gotOff.contains(key) else { return nil }
        gotOff = Array((gotOff + [key]).suffix(10))
        return .getOff
    }
}

/// Watch side: accepts only newer messages of a trip, and plays each tap at most once, on time.
struct WatchNavInbox: Sendable {
    private(set) var current: WatchNav?
    /// The last packet taken, an end included, for the workout link.
    private(set) var latest: WatchNav?
    private var played: [String] = []
    /// Trips the phone has ended, with the end's sequence. A packet of one still in transit, older than the end, can't
    /// bring it back; a newer one is the trip resumed under the same ID.
    private var ended: [UUID: Int64] = [:]

    /// Returns the tap the wrist should feel now, if any. State and tap are taken separately: the same message
    /// can come as the application context, without its tap, as a live message and as a queued repeat, in any order,
    /// and its state counts once while its tap still plays once, if on time.
    mutating func receive(_ data: Data, now: Date) -> WatchNav.Tap.Kind? {
        guard data.count <= WatchNav.maximumBytes, let nav = try? JSONDecoder().decode(WatchNav.self, from: data),
              nav.version <= WatchNav.version, nav.path.count <= WatchNav.maximumPoints,
              nav.sentAt <= now.addingTimeInterval(5), (0...1).contains(nav.progress) else { return nil }
        if let end = ended[nav.trip], nav.sequence <= end { return nav.sequence == end ? play(nav, now: now) : nil }
        if let current {
            if current.trip == nav.trip, nav.sequence < current.sequence { return nil }
            if current.trip == nav.trip, nav.sequence == current.sequence {
                // The context came first, without the streets and turns only a live message carries.
                if nav != current, current == nav.contextEntry {
                    self.current = nav
                    latest = nav
                }
                return play(nav, now: now)
            }
            if current.trip != nav.trip, nav.sentAt <= current.sentAt { return nil }
        }
        // An end too old to matter: the Watch forgot the trip by then.
        guard now.timeIntervalSince(nav.sentAt) < WatchNav.forgetAfter else { return nil }
        guard !nav.ended else {
            if let current, current.trip != nav.trip {
                // Another trip's late end: noted, so it can't come back, but the trip on screen stays.
                remember(end: nav)
                return nil
            }
            latest = nav
            current = nil
            played.removeAll { $0.hasPrefix("\(nav.trip):") }
            remember(end: nav)
            // The end's own tap, the last the wrist feels of the trip.
            return play(nav, now: now)
        }
        // Only a packet taken reaches the workout: a late backlog can't hold one.
        latest = nav
        ended[nav.trip] = nil
        current = nav
        return play(nav, now: now)
    }

    private mutating func remember(end nav: WatchNav) {
        if ended.count >= 5, ended[nav.trip] == nil, let oldest = ended.min(by: { $0.value < $1.value })?.key {
            ended[oldest] = nil
        }
        ended[nav.trip] = nav.sequence
    }

    /// Each cue's tap once, on time. An end's tap is its own each time, since a resumed trip ends again.
    private mutating func play(_ nav: WatchNav, now: Date) -> WatchNav.Tap.Kind? {
        guard let tap = nav.tap, now.timeIntervalSince(nav.sentAt) <= WatchNav.tapWindow else { return nil }
        if !nav.ended, tap.kind == .turn, !nav.isFresh(at: now) { return nil }
        let key = nav.ended ? "\(nav.trip):end:\(nav.sequence)" : "\(nav.trip):\(tap.id)"
        guard !played.contains(key) else { return nil }
        played = Array((played + [key]).suffix(20))
        return tap.kind
    }

    /// The context says there's no trip. The ended trips are kept, so a late packet of one can't bring it back.
    mutating func forget() {
        current = nil
        played = []
    }

    /// The end just taken, for as long as the Watch says so. No trip is being followed by then.
    func farewell(at now: Date) -> WatchNav? {
        guard current == nil, let latest, latest.ended, now.timeIntervalSince(latest.sentAt) < WatchNav.farewellFor else { return nil }
        return latest
    }

    /// Shown while the trip is recent. A Watch out of reach keeps the last leg, marked as old.
    func showing(at now: Date) -> WatchNav? {
        guard let current, now.timeIntervalSince(current.sentAt) < WatchNav.forgetAfter else { return nil }
        return current
    }
}

/// The phone's side of trip packets. Live packets, with their coordinates, go only as live
/// messages while the Watch is reachable; a lost one is replaced by the next. An end goes live and also queued with
/// `transferUserInfo`, which delivers in order once the Watch app runs, so it arrives even when the live message is
/// lost; the Watch takes the repeat's state once. The application context keeps the trip's last state, without a tap,
/// coordinate or station. Nothing goes before the session activates: an end waits for it.
struct WatchNavOutbox: Sendable {
    enum Out: Equatable, Sendable {
        case message(WatchNav)
        case queue(WatchNav)
        /// The application context's trip entry. Nil takes it out.
        case context(WatchNav?)
    }

    /// The trip entry the application context holds.
    private(set) var context: WatchNav?
    /// An end the session wasn't active for.
    private var waitingEnd: WatchNav?

    mutating func send(_ nav: WatchNav, active: Bool, reachable: Bool) -> [Out] {
        // With the leg, not with each street, so the context's updates don't trace the rider's moves.
        let changed = nav.ended || context?.trip != nav.trip || context?.leg != nav.leg || context?.ended != nav.ended
        if changed { context = nav.contextEntry }
        guard active else {
            if nav.ended { waitingEnd = nav }
            return []
        }
        var out: [Out] = []
        if reachable { out.append(.message(nav)) }
        if nav.ended { out.append(.queue(nav)) }
        if changed { out.append(.context(context)) }
        return out
    }

    /// The session activated: an end that waited goes now, and the context catches up.
    mutating func activated() -> [Out] {
        defer { waitingEnd = nil }
        return (waitingEnd.map { [.queue($0)] } ?? []) + (context.map { [.context($0)] } ?? [])
    }

    /// Forget board: the trip's entry leaves the context. An end still waiting goes as planned; it holds no place.
    mutating func forget() -> [Out] {
        context = nil
        return [.context(nil)]
    }
}
