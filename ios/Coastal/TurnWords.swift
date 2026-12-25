import Foundation

/// How turns are written and said, the same on the phone, the Lock Screen and the Watch.
enum TurnWords {
    /// Rounded the way a navigator says it: "200 ft", "0.3 mi", "150 m", "1.2 km".
    static func distance(_ meters: Double, metric: Bool) -> String {
        let (amount, unit) = parts(meters, metric: metric)
        return "\(amount) \(unit)"
    }

    static func spoken(_ meters: Double, metric: Bool) -> String {
        let (amount, unit) = parts(meters, metric: metric)
        let one = amount == "1"
        switch unit {
        case "ft": return "\(amount) feet"
        case "mi": return "\(amount) \(one ? "mile" : "miles")"
        case "m": return "\(amount) meters"
        default: return "\(amount) \(one ? "kilometer" : "kilometers")"
        }
    }

    private static func parts(_ meters: Double, metric: Bool) -> (String, String) {
        let meters = max(0, meters)
        if metric {
            if meters < 950 { return ("\(Int(rounded(meters, to: meters < 100 ? 10 : 50)))", "m") }
            return (decimal(meters / 1000), "km")
        }
        let feet = meters * 3.28084
        if feet < 1000 { return ("\(Int(rounded(feet, to: feet < 100 ? 10 : 50)))", "ft") }
        return (decimal(meters / 1609.344), "mi")
    }

    private static func rounded(_ value: Double, to step: Double) -> Double { max(step, (value / step).rounded() * step) }

    private static func decimal(_ value: Double) -> String {
        let tenth = (value * 10).rounded() / 10
        return tenth == tenth.rounded() ? "\(Int(tenth))" : String(format: "%.1f", tenth)
    }

    /// "In 200 feet, turn left onto Kent Ave". Apple's instruction is kept, only its first letter lowered.
    static func approach(_ text: String, meters: Double, metric: Bool) -> String {
        "In \(spoken(meters, metric: metric)), \(text.prefix(1).lowercased() + text.dropFirst())"
    }

    enum Side { case left, right }

    /// The way an English instruction says to turn. Nil when it names none or both. "Keep left" is no turn: the road
    /// itself may still bend right.
    static func side(in text: String) -> Side? {
        func says(_ side: String) -> Bool {
            text.range(of: #"\bturn (slight |slightly |sharp |sharply )?\#(side)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
        switch (says("left"), says("right")) {
        case (true, false): return .left
        case (false, true): return .right
        default: return nil
        }
    }

    /// "Dismount, use the crosswalk" and "Turn left onto Grand Ave", from the sentence that holds both.
    static func split(_ text: String) -> (first: String?, turn: String) {
        guard let end = text.range(of: " and turn ", options: .caseInsensitive) else { return (nil, text) }
        return (String(text[..<end.lowerBound]), "Turn " + text[end.upperBound...])
    }

    /// Both end by turning "onto" one street, so they are the same turn told twice.
    static func sameStreet(_ a: String, _ b: String) -> Bool {
        func street(_ text: String) -> Substring? { text.range(of: " onto ", options: .backwards).map { text[$0.upperBound...] } }
        guard let a = street(a), let b = street(b) else { return false }
        return a == b
    }

    /// The words for a bend whose instruction belongs to the next one. Only English instructions are ever moved.
    static func go(_ turn: RouteCue.Turn) -> String {
        turn == .straight ? "Go straight" : "Go \(turn.name.lowercased())"
    }

    /// "Turn left onto Kent Ave, then turn right onto N 3rd St", for two turns too close together to say apart.
    static func then(_ text: String, _ second: String?) -> String {
        guard let second, !second.isEmpty else { return text }
        return "\(text), then \(second.prefix(1).lowercased() + second.dropFirst())"
    }
}

extension RouteCue.Turn {
    var side: TurnWords.Side? {
        switch self {
        case .slightLeft, .left, .sharpLeft: .left
        case .slightRight, .right, .sharpRight: .right
        case .straight, .uTurn, .arrive: nil
        }
    }

    var symbol: String {
        switch self {
        case .straight: "arrow.up"
        case .slightLeft: "arrow.up.left"
        case .left: "arrow.turn.up.left"
        case .sharpLeft: "arrow.turn.down.left"
        case .slightRight: "arrow.up.right"
        case .right: "arrow.turn.up.right"
        case .sharpRight: "arrow.turn.down.right"
        case .uTurn: "arrow.uturn.down"
        case .arrive: "mappin.and.ellipse"
        }
    }

    /// For VoiceOver, where the arrow alone says nothing.
    var name: String {
        switch self {
        case .straight: "Straight"
        case .slightLeft: "Slight left"
        case .left: "Left"
        case .sharpLeft: "Sharp left"
        case .slightRight: "Slight right"
        case .right: "Right"
        case .sharpRight: "Sharp right"
        case .uTurn: "U-turn"
        case .arrive: "Arrive"
        }
    }
}

extension TripLeg {
    var symbol: String {
        switch kind {
        case .skate: "skateboard.fill"
        case .walk: "figure.walk"
        case .ride: ride?.bus == true ? "bus.fill" : "tram.fill"
        }
    }
}
