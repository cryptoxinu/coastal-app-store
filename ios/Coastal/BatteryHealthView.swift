import Charts
import SwiftUI

/// How the battery health estimate is worked out. One tap below Battery & range.
/// The steps run from a new pack's miles down to today's, and a tap on one says what it is.
struct BatteryHealthView: View {
    @Bindable var session: BoardSession
    @State private var chosen: BatteryHealthReport.Step.Kind?
    private var p: Preferences { session.prefs }

    static let title = "Battery health"
    static let leadTitle = "Estimated from your rides"
    static let stepsTitle = "From new to now"
    /// Why the band is wide. Shown until a step is tapped.
    static let wide = "Extra weight or hills look like wear, so the estimate is wide."
    /// The same once the rider's weight is known.
    static let wideWeighed = "Extra hills or stops look like wear, so the estimate is wide."
    static let weightTitle = "Your weight"
    static let poundsPerKilogram = 2.20462
    static let steady = "No clear change"

    /// Why there is no estimate at all. A known board can still be missing its pack.
    static func unknown(model: BoardModel?) -> String {
        model == nil ? "Connect or choose a model to see battery health." : "Your board hasn’t reported its battery type yet."
    }

    static func whole(_ share: Double) -> Int { Int((share * 100).rounded()) }

    /// "≈78%" on Battery & range, "4 more rides" before there are enough, or "Not yet" for a board Coastal doesn’t know.
    static func figure(_ health: BatteryHealth?) -> String {
        guard let health else { return "Not yet" }
        return health.value.map { "≈\(whole($0))%" } ?? "\(health.needs) more ride\(health.needs == 1 ? "" : "s")"
    }

    /// "Likely 62 to 98%", the range eight packs in ten should fall in.
    /// Nil when both ends round to the same number.
    static func band(_ health: BatteryHealth) -> String? {
        guard health.value != nil, whole(health.low) < whole(health.high) else { return nil }
        return "Likely \(whole(health.low)) to \(whole(health.high))%"
    }

    /// "Needs 2 more rides that use 10% or more."
    static func needs(_ health: BatteryHealth) -> String {
        "Needs \(health.needs) more ride\(health.needs == 1 ? "" : "s") that use\(health.needs == 1 ? "s" : "") 10% or more."
    }

    /// "−18%", "+3%" or "0%".
    static func percent(_ change: Double) -> String {
        let points = whole(change)
        return points == 0 ? "0%" : (points > 0 ? "+" : "−") + "\(abs(points))%"
    }

    /// `ahead` is a rider who gets more than a new pack’s figure, so nothing about them is typical.
    static func name(_ kind: BatteryHealthReport.Step.Kind, ahead: Bool = false) -> String {
        switch kind {
        case .new: "New pack"
        case .wheels: "Your wheels"
        case .riding: ahead ? "Your riding" : "Typical riding"
        case .battery: "Battery"
        case .cold: "Cold lately"
        }
    }

    /// "82 kg", "181 lb" or "Not set".
    static func weight(_ kilograms: Double?, metric: Bool) -> String {
        guard let kilograms else { return "Not set" }
        return "\(Int(shown(kilograms, metric: metric))) \(metric ? "kg" : "lb")"
    }

    /// The weight in whole kilograms or pounds, as the stepper counts it.
    static func shown(_ kilograms: Double, metric: Bool) -> Double {
        (metric ? kilograms : kilograms * poundsPerKilogram).rounded()
    }

    static func kilograms(_ shown: Double, metric: Bool) -> Double { metric ? shown : shown / poundsPerKilogram }

    /// The whole kilograms or pounds a rider can pick, all inside `BatteryHealth.kilograms`.
    static func weights(metric: Bool) -> ClosedRange<Double> {
        let limits = BatteryHealth.kilograms, scale = metric ? 1 : poundsPerKilogram
        return (limits.lowerBound * scale).rounded(.up)...(limits.upperBound * scale).rounded(.down)
    }

    /// One short sentence for a tapped step. `ahead` is a rider who gets more than a new pack's figure.
    /// `weighed` is a rider who gave their weight.
    static func sentence(_ kind: BatteryHealthReport.Step.Kind, mode: String, ahead: Bool = false, weighed: Bool = false) -> String {
        switch kind {
        case .new: "Boosted’s figure for a new pack in \(mode)."
        case .wheels: "Your wheels and pulley change how far a charge goes."
        case .riding:
            ahead ? "Your rides go further than a typical rider’s."
                : weighed ? "Coastal uses your weight and assumes typical stops and hills."
                : "Coastal assumes a typical rider’s weight, stops and hills."
        case .battery: "Any range the rest can’t explain counts as battery wear."
        case .cold: "Cold costs range for now and doesn’t count against the battery."
        }
    }

    /// "−18% · 11.0 mi", or just the miles for a new pack.
    static func value(_ step: BatteryHealthReport.Step, prefs: Preferences) -> String {
        let miles = "\(prefs.number(step.miles)) \(prefs.unit)"
        return step.kind == .new ? miles : percent(step.change) + " · " + miles
    }

    /// What VoiceOver says in place of the trend chart.
    static func spokenTrend(_ trend: [BatteryHealthReport.Point]) -> String {
        guard let first = trend.first, let last = trend.last else { return "" }
        return "Battery health trend. \(whole(first.value)) percent on \(day(first.date, now: last.date)), "
            + "\(whole(last.value)) percent on \(day(last.date, now: last.date))."
    }

    /// "72% to 65%", the same figures as the line under it, or "No clear change".
    static func moved(_ trend: [BatteryHealthReport.Point], movement: Double) -> String {
        guard BatteryHealthReport.change(trend, movement: movement) != nil, let first = trend.first, let last = trend.last,
              whole(first.value) != whole(last.value) else { return steady }
        return "\(whole(first.value))% to \(whole(last.value))%"
    }

    /// "Nov 19", or "Nov 19, 2025" when that was another year.
    static func day(_ date: Date, now: Date = .now) -> String {
        let style = Date.FormatStyle().month().day()
        return date.formatted(Calendar.current.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    private func sentence(_ kind: BatteryHealthReport.Step.Kind, in report: BatteryHealthReport) -> String {
        Self.sentence(kind, mode: Snapshot.modes.indices.contains(report.mode) ? Snapshot.modes[report.mode] : "this mode",
                      ahead: report.health.value == 1, weighed: report.kilograms != nil)
    }

    /// Not set until the rider taps it. The first tap starts from a typical rider.
    private var weightEntry: Binding<Double> {
        Binding(get: { Self.shown(p.riderKilograms ?? BatteryHealth.usualKilograms, metric: p.metric) },
                set: { session.prefs.riderKilograms = BatteryHealth.weight(Self.kilograms($0, metric: p.metric)) })
    }

    var body: some View {
        let report = session.rangeModel.wear
        Form {
            Section {
                if let report, let value = report.health.value {
                    LeadFigure(title: Self.leadTitle, amount: "≈\(Self.whole(value))", unit: "%",
                               note: Self.band(report.health), plain: true, identifier: "batteryHealthFigure")
                } else {
                    Text(report.map { Self.needs($0.health) } ?? Self.unknown(model: p.shownModel))
                        .foregroundStyle(Color.quiet).listRowBackground(Color.clear)
                        .accessibilityIdentifier("batteryHealthNeeds")
                }
            }
            if let report {
                Section {
                    ForEach(Array(report.steps.enumerated()), id: \.element.kind) { index, step in
                        row(step, before: index > 0 ? report.steps[index - 1].miles : step.miles, in: report)
                    }
                } header: {
                    if report.health.value != nil { Text(Self.stepsTitle) }
                } footer: {
                    if let chosen { Text(sentence(chosen, in: report)) }
                    else if report.health.value != nil { Text(report.kilograms == nil ? Self.wide : Self.wideWeighed) }
                }
                trend(report)
                if report.rides > 0 {
                    Section {
                        LabeledContent("Rides counted", value: "\(report.rides)")
                        if let changed = report.changed {
                            LabeledContent("Counted from", value: changed.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                }
            }
            Section {
                StepperRow(value: weightEntry, bounds: Self.weights(metric: p.metric)) {
                    LabeledContent(Self.weightTitle, value: Self.weight(p.riderKilograms, metric: p.metric))
                }
                .accessibilityIdentifier("riderWeight")
                if p.riderKilograms != nil {
                    Button("Clear weight") { session.prefs.riderKilograms = nil }.accessibilityIdentifier("clearWeight")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.road)
        .navigationTitle(Self.title).navigationBarTitleDisplayMode(.inline)
    }

    /// One step: its name, what it changed, and a bar of the miles left after it. The faint part is what it took.
    private func row(_ step: BatteryHealthReport.Step, before: Double, in report: BatteryHealthReport) -> some View {
        let most = max(report.steps.map(\.miles).max() ?? step.miles, .leastNonzeroMagnitude)
        let value = Self.value(step, prefs: p), name = Self.name(step.kind, ahead: report.health.value == 1)
        return Button { chosen = chosen == step.kind ? nil : step.kind } label: {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent(name) { Text(value).monospacedDigit() }
                // Before an estimate, one full bar would look like a perfect pack.
                if report.health.value != nil {
                    GeometryReader { space in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.line).frame(width: max(8, space.size.width * max(before, step.miles) / most))
                            Capsule().fill(step.kind == .battery ? Color.charge : Color.quiet)
                                .frame(width: max(8, space.size.width * step.miles / most))
                        }
                    }
                    .frame(height: 8)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(chosen == step.kind ? Color.raised : nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name + ", " + value.spokenFigure)
        .accessibilityHint(sentence(step.kind, in: report))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("healthStep-\(step.kind.rawValue)")
    }

    @ViewBuilder private func trend(_ report: BatteryHealthReport) -> some View {
        let points = report.trend
        if let first = points.first, points.count > 1 {
            let floor = max(0, ((points.map(\.value).min() ?? 0) * 10).rounded(.down) * 10 - 10)
            Section("Trend") {
                LabeledContent("Since \(Self.day(first.date))",
                               value: Self.moved(points, movement: report.movement))
                Chart(points) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Health", point.value * 100))
                        .foregroundStyle(Color.charge)
                }
                .chartYScale(domain: floor...100)
                // The row above says when the line starts, and it ends today.
                .chartXAxis(.hidden)
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
                // Larger figures would run into each other at this height. VoiceOver reads the trend out.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(height: 108)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.spokenTrend(points))
            }
        }
    }
}

#if DEBUG
/// Ride histories for the screenshot tests: `-health-sample none`, `few` or `worn`, in Demo.
/// `-health-weight 95` sets the rider's weight in kilograms.
enum HealthSample {
    static func weight(arguments: [String] = ProcessInfo.processInfo.arguments) -> Double? {
        guard let flag = arguments.firstIndex(of: "-health-weight"), arguments.indices.contains(flag + 1) else { return nil }
        return BatteryHealth.weight(Double(arguments[flag + 1]))
    }

    static func rides(board: Snapshot, source: String, setup: Setup,
                      arguments: [String] = ProcessInfo.processInfo.arguments, now: Date = .now) -> [Ride]? {
        guard let flag = arguments.firstIndex(of: "-health-sample"), arguments.indices.contains(flag + 1) else { return nil }
        // Days ago, miles, points spent and the forecast that day.
        let plan: [(day: Int, miles: Double, spent: Int, celsius: Double?)]
        switch arguments[flag + 1] {
        case "few":
            plan = [(9, 2.6, 41, nil), (5, 3.1, 52, nil), (2, 2.2, 36, nil)]
        case "worn":
            // Fourteen months, the pack giving a little less each month, a winter in the middle.
            plan = (0..<40).map { index -> (day: Int, miles: Double, spent: Int, celsius: Double?) in
                let day = 420 - index * 10
                let wear = 1 + 0.2 * Double(index) / 39
                let winter = (150...270).contains(day)
                let wobble = 1 + 0.06 * sin(Double(index) * 2.3)
                let miles = 2.4 + 0.5 * Double(index % 4)
                let spent = Int((miles * 14.6 * wear * wobble * (winter ? 1.08 : 1)).rounded())
                return (day: day + 1, miles: miles, spent: spent, celsius: winter ? 4 : 19)
            }
        default:
            plan = []
        }
        let perTick = setup.miles(ticks: 1)
        guard perTick.isFinite, perTick > 0 else { return [] }
        return plan.compactMap { item -> Ride? in
            let start = now.addingTimeInterval(-Double(item.day) * 86400)
            guard var ride = Ride(board: board, source: source, setup: setup, at: start) else { return nil }
            ride.end = start.addingTimeInterval(item.miles * 300)
            ride.ticks += UInt32((item.miles / perTick).rounded())
            ride.initial = 96
            ride.remaining = 96 - item.spent
            ride.celsius = item.celsius
            return ride
        }
    }
}
#endif
