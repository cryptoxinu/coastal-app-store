import MapKit
import SwiftUI

extension Reach {
    var color: Color {
        switch self {
        case .ok: .charge
        case .tight: .yellow
        case .short: Color(red: 1, green: 0.38, blue: 0.36)
        }
    }
}

/// One wording for each state, with a word for tight and short, so none rests on colour alone.
extension Arrival {
    /// On a card or a mode: "16%", "16% · tight" or "Below reserve".
    var label: String {
        switch reach {
        case .ok: "\(middle)%"
        case .tight: "\(middle)% · tight"
        case .short: "Below reserve"
        }
    }

    /// Under the big number while riding.
    var caption: String {
        switch reach {
        case .ok: "on arrival, ±\(margin)"
        case .tight: "on arrival, tight"
        case .short: "below reserve"
        }
    }

    var spoken: String {
        switch reach {
        case .ok: "arrive with \(middle) percent"
        case .tight: "arrive with \(middle) percent, tight"
        case .short: "below reserve"
        }
    }
}

extension ModePlan {
    var arrivalLabel: String {
        switch oneWay.reach {
        case .short: "Below reserve, \(name)"
        case .tight: "\(oneWay.middle)% on arrival, \(name) · tight"
        case .ok: "\(oneWay.middle)% on arrival, \(name)"
        }
    }
}

extension View {
    /// At the largest text sizes, what scrolls under a page's title would read through it. This gives the title a solid back.
    func solidTitle() -> some View { modifier(SolidTitle()) }
}

private struct SolidTitle: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.scrollEdgeEffectStyle(typeSize.isAccessibilitySize ? .hard : nil, for: .top)
        } else { content }
    }
}

/// A stepper whose words sit above it at the largest text sizes. Beside it, they would break in the middle.
struct StepperRow<Value: Strideable, Label: View>: View {
    @Binding var value: Value
    let bounds: ClosedRange<Value>
    var step: Value.Stride = 1
    @ViewBuilder let label: Label
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                // The stepper below still says these words to VoiceOver.
                label.accessibilityHidden(true)
                stepper.labelsHidden()
            }
        } else { stepper }
    }

    private var stepper: some View { Stepper(value: $value, in: bounds, step: step) { label } }
}

struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// The battery now, what the trip uses, and what's left on arrival.
struct BatteryTrail: View {
    let charge: Int
    let arrival: Arrival?
    let reserve: Int

    var body: some View {
        GeometryReader { space in
            let width = space.size.width, left = arrival?.middle ?? charge
            let tint = arrival?.reach.color ?? .mint
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.08))
                // What the trip uses
                Capsule().fill(tint.opacity(0.22)).frame(width: max(14, width * Double(charge) / 100))
                Capsule().fill(tint).frame(width: max(14, width * Double(left) / 100))
                RoundedRectangle(cornerRadius: 1).fill(left > reserve ? Color.black.opacity(0.45) : .white.opacity(0.5)).frame(width: 2, height: 14)
                    .offset(x: width * Double(reserve) / 100)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

/// What the parts of `BatteryTrail` are: left on arrival, used on the way, and the reserve mark.
struct BatteryTrailKey: View {
    let charge: Int
    let arrival: Arrival
    let reserve: Int

    var body: some View {
        WrappingRow(spacing: 12) {
            part("Left \(arrival.label)") { Capsule().fill(arrival.reach.color).frame(width: 14, height: 8) }
            part("Used on the way") { Capsule().fill(arrival.reach.color.opacity(0.3)).frame(width: 14, height: 8) }
            part("Reserve \(reserve)%") { RoundedRectangle(cornerRadius: 1).fill(Color.ink.opacity(0.6)).frame(width: 2, height: 12) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery, \(charge)% now, \(arrival.label) on arrival. Reserve \(reserve)%.")
    }

    private func part(_ text: String, @ViewBuilder mark: () -> some View) -> some View {
        HStack(spacing: 6) {
            mark()
            Text(text).font(.caption).foregroundStyle(Color.quiet).monospacedDigit()
        }
    }
}

/// Names a bar in the details, with a way to read how its number is made.
struct BarTitle: View {
    let title: String
    let topic: HowTopic
    let session: BoardSession
    @State private var reading = false

    var body: some View {
        HStack(spacing: 0) {
            Text(title).font(.headline).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Button { reading = true } label: { Image(systemName: "info.circle").foregroundStyle(Color.quiet).tapArea() }
                .buttonStyle(.plain).accessibilityLabel("How this works").accessibilityIdentifier("explain-\(topic.rawValue)")
            Spacer(minLength: 0)
        }
        .padding(.vertical, -6)
        .sheet(isPresented: $reading) {
            NavigationStack {
                HowTopicPage(topic: topic, prefs: session.prefs)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { reading = false } } }
            }.preferredColorScheme(.dark).sessionAlerts(session)
        }
    }
}

/// One neutral label for every transit service.
struct LineBadge: View {
    let ride: TransitRide
    var size: CGFloat = 26

    var body: some View {
        Text(ride.line)
            .font(.caption.bold()).foregroundStyle(Color.ink)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .frame(minWidth: size + 12, minHeight: size)
            .background(Color.raised, in: Capsule())
            .overlay(Capsule().stroke(Color.quiet))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(ride.bus ? "\(ride.line) bus" : "\(ride.line) train")
    }
}

struct LiveMark: View {
    var label = "Live"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Image(systemName: "dot.radiowaves.up.forward").font(.caption2.weight(.bold)).foregroundStyle(.mint)
            .symbolEffect(.variableColor.iterative, isActive: !reduceMotion).accessibilityLabel(label)
    }
}

extension RoadScore.Grade {
    var color: Color {
        switch self {
        case .great: .mint
        case .good: Color(red: 0.55, green: 0.85, blue: 0.45)
        case .fair: .yellow
        case .rough: Reach.short.color
        }
    }
}

/// The street mix as one stacked bar, best surface on the left. Poor and unpaved stretches are hatched,
/// so they read without color. The parent gives the spoken summary.
struct StreetMixBar: View {
    let quality: RouteQuality
    /// The share with street data. The rest is drawn as a plain grey stretch at the end.
    var coverage = 1.0
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            var x = 0.0
            if coverage < 1 { context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.16))) }
            for kind in RouteQuality.order {
                let width = size.width * quality.share(kind) * coverage
                guard width > 0.5 else { continue }
                let box = CGRect(x: x, y: 0, width: width, height: size.height)
                context.fill(Path(box), with: .color(Color(kind.uiColor)))
                if kind == .poor || kind == .avoid {
                    var stripes = Path()
                    var at = box.minX - size.height
                    while at < box.maxX {
                        stripes.move(to: CGPoint(x: at, y: size.height))
                        stripes.addLine(to: CGPoint(x: at + size.height, y: 0))
                        at += 4
                    }
                    context.drawLayer { layer in
                        layer.clip(to: Path(box))
                        layer.stroke(stripes, with: .color(.black.opacity(0.55)), lineWidth: 1.2)
                    }
                }
                x += width
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

/// Plan and the first part of Guide use the same warning and detail as Board.
struct TripBatteryNotice: View {
    let title: String
    @State private var details = false

    var body: some View {
        Button { details = true } label: {
            Label(title, systemImage: "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.caution)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .tapArea()
        }
        .accessibilityHint("Read about braking downhill.")
        .accessibilityIdentifier("tripBatteryNotice")
        .alert(FullBatteryWarning.title, isPresented: $details) {
            Button("Close", role: .cancel) {}
        } message: { Text(FullBatteryWarning.detail) }
    }
}

/// Surface quality, with the share of each surface in the legend.
struct RoadBadge: View {
    let road: RoadScore
    static func text(_ road: RoadScore) -> String { "Pavement: \(road.title)" }
    var body: some View {
        Text(Self.text(road))
        .font(.caption.weight(.bold)).foregroundStyle(road.grade.color)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(road.grade.color.opacity(0.14), in: Capsule())
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Each kind on the route with its share, using the map's line style as the swatch.
struct StreetMixLegend: View {
    let quality: RouteQuality
    var coverage = 1.0
    @ScaledMetric(relativeTo: .caption) private var swatch: CGFloat = 18
    /// Grows with the text until one name has the row to itself. In two columns a large name breaks mid-word.
    @ScaledMetric(relativeTo: .caption) private var column: CGFloat = 150

    var body: some View {
        let mix = quality.percents(coverage: coverage)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: min(column, 240)), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(mix.known, id: \.kind) { item in
                HStack(spacing: 6) {
                    Canvas { context, size in
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: size.height / 2))
                        path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                        context.stroke(path, with: .color(Color(item.kind.uiColor)), style: StrokeStyle(
                            lineWidth: item.kind.width + 1.5, dash: (item.kind.dash ?? []).map { CGFloat(truncating: $0) }))
                    }.frame(width: swatch, height: 8)
                    Text("\(item.kind.shortTitle) \(item.percent)%").monospacedDigit()
                }
            }
            if mix.unknown > 0 {
                HStack(spacing: 6) {
                    Capsule().fill(.white.opacity(0.16)).frame(width: swatch, height: 6)
                    Text("No street data \(mix.unknown)%").monospacedDigit()
                }
            }
        }
        .font(.caption).foregroundStyle(Color.quiet)
        .accessibilityHidden(true)
    }
}

extension StreetKind {
    /// For the legend, where space is short.
    var shortTitle: String {
        switch self {
        case .greenway: "Greenway"
        case .protected: "Protected"
        case .painted: "Painted lane"
        case .shared: "Shared street"
        case .avoid: "Unpaved"
        case .poor: "Poor pavement"
        }
    }
}

/// The weather warning at the top of a plan. Text and an icon, so it doesn't rely on color.
struct WeatherBanner: View {
    let text: String
    let icy: Bool
    var body: some View {
        Label {
            Text(text).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: icy ? "snowflake" : "cloud.rain.fill").font(.title3)
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.yellow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("weatherWarning")
    }
}

/// Apple's transit card and a ruled-out skate leave Coastal for Apple Maps, with no chooser (S20). Every other way
/// starts a Coastal trip, whose chooser hands a leg to Maps.
enum PlanMaps {
    static let button = "Open Maps"

    /// Apple's transit option has no steps to follow, and a ruled-out skate shouldn't start a ride.
    static func opens(_ option: TripOption, blocked: Bool) -> Bool {
        option.kind == .apple || blocked && option.kind == .skate
    }

    /// The directions Maps opens with: cycling for a ruled-out skate, transit for Apple's card.
    static func mode(_ option: TripOption) -> String { option.kind == .skate ? "cycling" : "transit" }

    /// "Open Apple Maps, transit 32 min": where the tap goes, and which card it belongs to.
    static func label(_ option: TripOption) -> String {
        let name = "Open Apple Maps, \(mode(option))"
        return option.timeKnown ? "\(name) \(Int(option.minutes.rounded())) min" : name
    }

    /// What the tap does, as the VoiceOver hint.
    static func hint(_ option: TripOption) -> String { "Opens Apple Maps with \(mode(option)) directions." }
    static let failure = TripMaps.openFailure + " Check that Maps is installed."

    /// "Arrive 2:04 PM" on Apple's card, when MapKit gave its time: from when it was asked, so it doesn't slide as the
    /// plan's clock `now` moves. Once the plan is due to ask again, it claims no arrival (delta audit R1).
    static func arrival(_ option: TripOption, from now: Date) -> String? {
        guard option.kind == .apple, option.timeKnown, let asked = option.fixedAt, now.timeIntervalSince(asked) < PlanModel.planLife
        else { return nil }
        return "Arrive \(RegionClock.time(asked.addingTimeInterval(option.minutes * 60), in: option.zone))"
    }

    /// Door to door, from where the rider is or the typed start.
    static func request(_ option: TripOption, from origin: PlanPlace, to destination: PlanPlace) -> PlanMapsRequest {
        PlanMapsRequest(from: origin.isHere ? nil : origin, to: destination, mode: option.kind == .skate ? .cycling : .transit)
    }

    /// `-plan-maps-fails` stands in a Maps that refuses, so UI tests see the failure without leaving Coastal.
    @MainActor static var forLaunch: any PlanMapsOpening {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-plan-maps-fails") { return RefusingPlanMaps() }
        #endif
        return SystemPlanMaps()
    }
}

struct PlanMapsRequest: Equatable {
    enum Mode: Equatable { case transit, cycling }
    /// Nil is where the rider is.
    let from: PlanPlace?
    let to: PlanPlace
    let mode: Mode
}

/// Opens Apple Maps. The real one asks MapKit; tests use a fake, as trips do with `MapsOpening`.
@MainActor
protocol PlanMapsOpening {
    /// False when Maps didn't open: deleted, restricted or refused.
    func open(_ request: PlanMapsRequest) -> Bool
}

@MainActor
struct SystemPlanMaps: PlanMapsOpening {
    func open(_ request: PlanMapsRequest) -> Bool {
        let start = request.from.map { TripMaps.item($0.name, $0.spot) } ?? MKMapItem.forCurrentLocation()
        let mode = request.mode == .cycling ? MKLaunchOptionsDirectionsModeCycling : MKLaunchOptionsDirectionsModeTransit
        return MKMapItem.openMaps(with: [start, TripMaps.item(request.to.name, request.to.spot)],
                                  launchOptions: [MKLaunchOptionsDirectionsModeKey: mode])
    }
}

#if DEBUG
private struct RefusingPlanMaps: PlanMapsOpening {
    func open(_ request: PlanMapsRequest) -> Bool { false }
}
#endif

/// The Plan's handoffs to Apple Maps. A Maps that doesn't open is said on the card that asked, with a haptic and a
/// VoiceOver announcement, until another way is chosen. Nothing starts in Coastal either way.
@MainActor @Observable
final class PlanHandoff {
    @ObservationIgnored private let opener: any PlanMapsOpening
    /// The option whose handoff failed.
    private(set) var problem: String?
    /// Counts failures, for the error haptic.
    private(set) var failures = 0

    init(opener: any PlanMapsOpening) { self.opener = opener }

    func open(_ option: TripOption, from origin: PlanPlace, to destination: PlanPlace) {
        report(opener.open(PlanMaps.request(option, from: origin, to: destination)), for: option)
    }

    func selected(_ id: String?) {
        if problem != id { problem = nil }
    }

    private func report(_ opened: Bool, for option: TripOption) {
        guard !opened else { problem = nil; return }
        problem = option.id
        failures += 1
        AccessibilityNotification.Announcement(PlanMaps.failure).post()
    }
}

/// A ride's step in Plan, in the guide's words (§3.7.1 item 6): "Take the L toward 8 Av from Bedford Av · 1:45 AM",
/// its time's source as a word, then "Get off at 14 St-Union Sq · 3 stops".
enum PlanStep {
    /// The run's time: live when a current feed gives it, else the timetable run the re-timed trip still catches. Once
    /// the live time is over 5 minutes old, the same run's own timetable time when it has one.
    static func time(_ ride: TransitRide, now: Date) -> Date? {
        if aged(ride, now: now) != nil, let scheduled = ride.scheduledDeparts { return scheduled }
        return ride.departs ?? ride.timetableDeparts
    }

    /// Whole minutes since a live time was fetched, from 5 minutes on (S23), as the feed and the guide count it. Nil for a fresh or timetable time.
    static func aged(_ ride: TransitRide, now: Date) -> Int? {
        guard ride.source != .scheduled, ride.departs != nil, let fetched = ride.fetched else { return nil }
        let age = now.timeIntervalSince(fetched)
        return age >= LiveTransit.staleAfter ? Int(age / 60) : nil
    }

    /// An aged live time with no timetable counterpart is an estimate: "about 1:41 AM", never relabelled scheduled.
    static func board(_ ride: TransitRide, now: Date) -> String {
        let text = "Take the \(ride.line) \(ride.way) from \(ride.from.name)"
        guard let time = time(ride, now: now) else { return text }
        let estimate = aged(ride, now: now) != nil && ride.scheduledDeparts == nil
        // The list says the zone once when the phone's differs.
        return text + " · " + (estimate ? "about " : "") + RegionClock.time(time, in: ride.zone, now: now, phone: ride.zone)
    }

    static func getOff(_ ride: TransitRide) -> String {
        // The timetable's stops, or no number at all.
        "Get off at \(ride.to.name)" + (ride.stopCount.map { " · " + $0 } ?? "")
    }

    /// Where the time comes from, in a word: "Live", "Live · 3 min ago", "Live departure · arrival scheduled" or
    /// "Scheduled". Live data more than 5 minutes old is never called live (S23): it is the run's own timetable time
    /// when there is one, else "Last seen 6 min ago". Nil without a timetable run, when the card
    /// gives the usual gap instead.
    static func source(_ ride: TransitRide, now: Date) -> String? {
        guard time(ride, now: now) != nil else { return nil }
        if let age = aged(ride, now: now) { return ride.scheduledDeparts == nil ? "Last seen \(age) min ago" : "Scheduled" }
        guard ride.source != .scheduled, let fetched = ride.fetched else { return "Scheduled" }
        let age = now.timeIntervalSince(fetched)
        let live = ride.source.advisory ?? (ride.source == .live ? "Live" : "Live departure · arrival scheduled")
        return age >= 60 ? "\(live) · \(Int(age / 60)) min ago" : live
    }

    /// Under a ride drawn straight from stop to stop.
    static let approximate = "Map line is approximate"
}

/// Holds the result's shape while the plan loads.
struct PlanSkeleton: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(text).font(.headline)
            PhaseAnimator(reduceMotion ? [0.6] : [0.35, 0.9]) { opacity in
                VStack(alignment: .leading, spacing: 14) {
                    HStack { bar(110, 40); Spacer(); bar(80, 40) }
                    bar(nil, 14)
                }.opacity(opacity)
            } animation: { _ in .easeInOut(duration: 0.8) }.accessibilityHidden(true)
        }
    }
    private func bar(_ width: CGFloat?, _ height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.surface).frame(width: width, height: height).frame(maxWidth: width == nil ? .infinity : nil)
    }
}

/// Views left to right, each row centered vertically, starting a new row when the next view doesn't fit.
struct WrappingRow: Layout {
    var spacing: CGFloat

    /// Half a point of slack: the row is laid out in the exact width it asked for, and adding the same numbers in
    /// another order can come out a hair wider, which used to drop the last word onto a line nobody left room for.
    static func rows(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [[Int]] {
        var rows: [[Int]] = [[]], used: CGFloat = 0
        for (index, size) in sizes.enumerated() {
            if !rows[rows.count - 1].isEmpty, used + spacing + size.width > width + 0.5 {
                rows.append([])
                used = 0
            }
            used += (rows[rows.count - 1].isEmpty ? 0 : spacing) + size.width
            rows[rows.count - 1].append(index)
        }
        return rows
    }

    /// An item wider than the row gets the row's width, so it wraps its own text instead of widening the card.
    private func measure(_ subviews: Subviews, width: CGFloat?) -> (sizes: [CGSize], rows: [[Int]]) {
        let sizes = subviews.map { item in
            let ideal = item.sizeThatFits(.unspecified)
            guard let width, ideal.width > width else { return ideal }
            return item.sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
        return (sizes, Self.rows(sizes, width: width ?? .infinity, spacing: spacing))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (sizes, rows) = measure(subviews, width: proposal.width)
        let widths = rows.map { row in row.reduce(0) { $0 + sizes[$1].width } + spacing * CGFloat(max(0, row.count - 1)) }
        let heights = rows.map { row in row.map { sizes[$0].height }.max() ?? 0 }
        return CGSize(width: widths.max() ?? 0, height: heights.reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (sizes, rows) = measure(subviews, width: bounds.width)
        var y = bounds.minY
        for row in rows {
            let height = row.map { sizes[$0].height }.max() ?? 0
            var x = bounds.minX
            for index in row {
                subviews[index].place(at: CGPoint(x: x, y: y + height / 2), anchor: .leading, proposal: ProposedViewSize(sizes[index]))
                x += sizes[index].width + spacing
            }
            y += height + spacing
        }
    }
}
