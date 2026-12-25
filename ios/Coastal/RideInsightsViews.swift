import SwiftUI

/// A ride's saved files and analysis. Built off the main thread when a ride opens.
struct LoadedRide: Sendable {
    enum RouteState: Sendable { case none, corrupt, saved(RideRoute) }
    let state: RouteState
    let analysis: RideAnalysis
    var route: RideRoute? { if case .saved(let route) = state { route } else { nil } }
    var corrupt: Bool { if case .corrupt = state { true } else { false } }
}

/// Counts deletions of saved ride files. Views that show loaded files reload when it changes.
@MainActor @Observable
final class RideFilesGeneration {
    static let shared = RideFilesGeneration()
    fileprivate(set) var value = 0
}

/// Keeps the last few analyses so reopening a ride doesn't redo the work.
@MainActor
enum RideAnalysisCache {
    private static var items: [String: LoadedRide] = [:]
    private static var order: [String] = []
    private static let limit = 12

    /// Observable, so an open ride reloads after its route is deleted anywhere.
    static var generation: Int { RideFilesGeneration.shared.value }

    static func load(_ ride: Ride, demo: Bool, metric: Bool, store: RouteStore = .shared) async -> LoadedRide {
        // Heart rate can reach a saved ride later, from the Watch.
        let key = "\(ride.id)|\(metric)|\(ride.remaining)|\(ride.end.timeIntervalSince1970)|\(ride.heartSummary?.count ?? 0)"
        if let hit = items[key] { return hit }
        let started = generation
        let result = await Task.detached(priority: .userInitiated) { () -> LoadedRide in
            let state: LoadedRide.RouteState
            var log: RideLog?
            var heartRate: HeartRateTrace?
            if demo {
                heartRate = DemoRoute.heartRate(for: ride)
                state = .saved(DemoRoute.make(for: ride))
                log = DemoRoute.log(for: ride)
            } else {
                do { state = try store.load(ride.id).map(LoadedRide.RouteState.saved) ?? .none }
                catch { state = .corrupt }
                log = try? store.loadLog(ride.id)
                // Only rides with a summary have a file; an unreadable one just hides heart rate.
                if ride.heartSummary != nil { heartRate = try? store.loadHeartRate(ride.id) }
            }
            let route: RideRoute? = if case .saved(let route) = state { route } else { nil }
            return LoadedRide(state: state, analysis: RideAnalysis(ride: ride, route: route, log: log, heartRate: heartRate,
                                                                   bandEdges: RideAnalysis.bandEdges(metric: metric)))
        }.value
        // A delete during the read means this result may hold removed data. Don't keep it.
        guard started == generation else { return result }
        items[key] = result
        order.append(key)
        if order.count > limit { items[order.removeFirst()] = nil }
        return result
    }

    static func removeAll() {
        items = [:]
        order = []
        RouteThumbnails.forgetLatest()
        RideFilesGeneration.shared.value += 1
    }

    static func invalidate(_ id: UUID) {
        RouteThumbnails.forgetLatest()
        RideFilesGeneration.shared.value += 1
        let prefix = id.uuidString
        items = items.filter { !$0.key.hasPrefix(prefix) }
        order.removeAll { $0.hasPrefix(prefix) }
    }
}

/// One number on a plain row. An estimate says so in sight and aloud.
struct RideRow: View {
    let title: String
    let value: String
    var estimate = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
        layout {
            Text(title).foregroundStyle(Color.quiet).layoutPriority(1)
            if !large { Spacer(minLength: 0) }
            Text(estimate ? "≈" + value : value).monospacedDigit()
                .multilineTextAlignment(large ? .leading : .trailing)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(estimate ? "\(title), estimated" : title)
        .accessibilityValue(value.spokenFigure)
    }
}

/// A row that opens in place.
struct RideDisclosure<Content: View>: View {
    let title: String
    var detail: String?
    let identifier: String
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { open.toggle() }
            } label: {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).foregroundStyle(Color.ink)
                        if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.quiet) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.quiet)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .padding(.vertical, 12)
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue([detail, open ? "Expanded" : "Collapsed"].compactMap { $0 }.joined(separator: ", "))
            .accessibilityIdentifier(identifier)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }
            if open { content() }
        }
    }
}

/// The technical numbers, most useful first. Only those the ride has.
struct RideMoreRows: View {
    let session: BoardSession
    let ride: Ride
    let analysis: RideAnalysis
    private var prefs: Preferences { session.prefs }

    var body: some View {
        let a = analysis
        RideRow(title: "Charge", value: "\(ride.initial)% → \(ride.remaining)%")
        if let capacity = a.packWattHours {
            RideRow(title: "Pack size", value: "\(Int(capacity)) Wh", estimate: !a.packReported)
        }
        if let energy = a.energyWh {
            RideRow(title: "Energy", value: "\(energy.formatted(.number.precision(.fractionLength(0)))) Wh", estimate: true)
        }
        if a.whPerMile != nil { RideRow(title: "Efficiency", value: rate(a.whPerMile), estimate: true) }
        if let compared = RideInsights.comparedToTypical(a.whPerMile, typical: RideInsights.typicalWhPerMile(prefs.rides, like: ride)) {
            // A percent or two is noise, so it isn't worth a number.
            let same = abs(compared) < 0.03
            RideRow(title: "Energy vs usual", value: same ? "About the same" : "\(percent(compared)) \(compared > 0 ? "more" : "less")",
                    estimate: !same)
        }
        if let perMile = a.batteryPerMile {
            RideRow(title: prefs.metric ? "Battery per km" : "Battery per mile",
                    value: (perMile / prefs.conversion).formatted(.number.precision(.fractionLength(1))) + "%")
        }
        if let range = a.projectedRange {
            RideRow(title: "Range on a full charge", value: "\(prefs.number(range.full)) \(prefs.unit)", estimate: true)
            RideRow(title: "Range left", value: "\(prefs.number(range.left)) \(prefs.unit)", estimate: true)
        }
        ForEach(a.gradeEnergy) { grade in
            RideRow(title: "\(grade.kind.rawValue) efficiency", value: rate(grade.whPerMile), estimate: true)
        }
        if let loss = a.elevationLoss { RideRow(title: "Descent", value: prefs.elevation(loss)) }
        if !a.modeSeconds.isEmpty { RideRow(title: a.modeSeconds.count == 1 ? "Mode" : "Modes", value: modes) }
        if a.chargingSeen { RideRow(title: "Charger", value: "Detected") }
        gps
    }

    @ViewBuilder private var gps: some View {
        let a = analysis
        if let moving = a.movingTime { RideRow(title: "GPS moving time", value: RideDetail.clock(moving)) }
        if let moving = a.movingMPH { RideRow(title: "GPS moving average", value: "\(prefs.number(moving)) \(prefs.speedUnit)") }
        if let miles = a.gpsMiles { RideRow(title: "GPS distance", value: "\(prefs.number(miles, digits: 2)) \(prefs.unit)") }
        if let check = a.gpsCheck {
            if let ratio = check.distanceRatio {
                RideRow(title: "GPS distance vs board",
                        value: ((ratio - 1) * 100).formatted(.number.precision(.fractionLength(0)).sign(strategy: .always())) + "%")
            }
            RideRow(title: "Board speed vs GPS", value: difference(check))
            RideRow(title: "Compared over", value: "\(prefs.number(check.miles)) \(prefs.unit)")
        }
        let cause = a.gpsCheck.flatMap { check in
            abs(check.ratio - 1) >= CalibrationAdvisor.minimumChange
                ? CalibrationAdvisor.likelyCause(ratio: check.ratio, setup: ride.setup) : nil
        }
        if a.gpsMiles != nil || cause != nil {
            Text([a.gpsMiles == nil ? nil : "The ride’s distance comes from the board, not GPS.", cause]
                .compactMap { $0 }.joined(separator: " "))
                .font(.footnote).foregroundStyle(Color.quiet).padding(.top, 12)
        }
    }

    private func difference(_ check: GPSCheck) -> String {
        let change = check.ratio - 1
        guard abs(change) >= CalibrationAdvisor.minimumChange else { return "Matches" }
        return "\(percent(change)) \(change > 0 ? "slow" : "fast")"
    }

    private func rate(_ whPerMile: Double?) -> String { "\(prefs.efficiency(whPerMile)) \(prefs.efficiencyUnit)" }

    private var modes: String {
        let total = analysis.modeSeconds.values.reduce(0, +)
        return analysis.modeSeconds.sorted { $0.value > $1.value }.map { slot, seconds in
            let name = Snapshot.modes.indices.contains(slot) ? Snapshot.modes[slot] : "Slot \(slot + 1)"
            return "\(name) \(Int((seconds / total * 100).rounded()))%"
        }.joined(separator: "\n")
    }

    private func percent(_ value: Double) -> String {
        abs(value * 100).formatted(.number.precision(.fractionLength(0))) + "%"
    }
}

/// Hard starts and brakes, stops and bursts of speed. A tap shows one on the map.
struct RideEvents: View {
    let behavior: RideBehavior
    let prefs: Preferences
    let mapped: Bool
    @Binding var onMap: Bool
    let select: (RideEvent) -> Void
    /// Grows with the text, as the marks do, so the widest one never covers the words beside it.
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24

    /// "2 hard brakes · 1 stop". Kinds that didn't happen are left out.
    static func summary(_ behavior: RideBehavior) -> String {
        let names: [(RideEventKind, String, String)] = [
            (.hardBrake, "hard brake", "hard brakes"), (.hardStart, "hard start", "hard starts"),
            (.topSpeed, "top-speed run", "top-speed runs"), (.stop, "stop", "stops"),
        ]
        return names.compactMap { kind, one, many in
            let count = behavior.count(kind)
            return count == 0 ? nil : "\(count) \(count == 1 ? one : many)"
        }.joined(separator: " · ")
    }

    var body: some View {
        let listed = behavior.events.filter { $0.kind != .stop }
        if !behavior.events.isEmpty {
            RideDisclosure(title: "Events", detail: Self.summary(behavior), identifier: "rideEvents") {
                if mapped && !listed.isEmpty { Toggle("Show on map", isOn: $onMap).frame(minHeight: 48) }
                ForEach(listed) { event in
                    Button { select(event) } label: { row(event) }.buttonStyle(.plain).disabled(!mapped)
                }
                let stops = behavior.events.filter { $0.kind == .stop }
                if !stops.isEmpty {
                    let seconds = stops.reduce(0) { $0 + $1.peak }
                    RideRow(title: "Time stopped", value: Duration.seconds(seconds)
                        .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)))
                }
            }
        }
    }

    private func row(_ event: RideEvent) -> some View {
        HStack(spacing: 12) {
            // The same mark as on the map.
            Image(systemName: event.kind.symbol).frame(width: iconWidth).foregroundStyle(event.kind.tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.kind.label)
                Text(detail(event)).font(.subheadline.monospacedDigit()).foregroundStyle(Color.quiet)
                Text(event.start, format: .dateTime.hour().minute().second()).font(.subheadline).foregroundStyle(Color.quiet)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 48).contentShape(Rectangle())
        .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityHint(mapped ? "Shows it on the map" : "")
    }

    private func detail(_ event: RideEvent) -> String {
        switch event.kind {
        case .topSpeed: return "\(prefs.number(event.peak)) \(prefs.speedUnit)"
        case .stop: return Duration.seconds(event.peak).formatted(.units(width: .narrow))
        case .hardStart, .hardBrake:
            return "\(prefs.number(event.fromMPH, digits: 0)) → \(prefs.number(event.toMPH, digits: 0)) \(prefs.speedUnit) · " +
                "\(prefs.number(event.peak)) \(prefs.speedUnit)/s"
        }
    }
}

extension RideEventKind {
    var tint: Color {
        switch self {
        case .hardStart: .orange
        case .hardBrake: .red
        case .topSpeed: .mint
        case .stop: .gray
        }
    }
}

/// How long the ride spent in each speed band, and standing still.
struct SpeedBands: View {
    let behavior: RideBehavior
    let prefs: Preferences

    var body: some View {
        let total = max(1, behavior.bands.reduce(0) { $0 + $1.seconds })
        RideDisclosure(title: "Time at speed", identifier: "speedBands") {
            ForEach(behavior.bands.filter { $0.seconds >= 1 }) { band in
                RideRow(title: label(band), value: "\(Int((band.seconds / total * 100).rounded()))%")
            }
            RideRow(title: "Time idle", value: Duration.seconds(behavior.idleSeconds)
                .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)))
            RideRow(title: "Measured by", value: behavior.source == .board ? "Board" : "GPS")
        }
    }

    private func label(_ band: SpeedBand) -> String {
        if band.upper == RideBehavior.stoppedMPH { return "Idle" }
        let low = prefs.number(band.lower, digits: 0)
        guard let upper = band.upper else { return "\(low)+ \(prefs.speedUnit)" }
        return "\(low)–\(prefs.number(upper, digits: 0)) \(prefs.speedUnit)"
    }
}
