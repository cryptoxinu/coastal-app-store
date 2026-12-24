import SwiftUI

/// The vertical pager. Readings sit on true black, which blends into the bezel and costs least on
/// OLED. During a ride the speed face is the page the wrist raise lands on.
struct Instruments: View {
    let packet: WatchPacket
    let bridge: WatchReceiver
    let ride: WatchRideController
    @State private var page: Page
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var phase

    /// A followed trip's navigation leads the pager while it lasts, with its map one turn of the crown below.
    enum Page: Hashable { case nav, map, board(WatchPage) }

    init(packet: WatchPacket, bridge: WatchReceiver, ride: WatchRideController) {
        self.packet = packet
        self.bridge = bridge
        self.ride = ride
        _page = State(initialValue: bridge.nav == nil ? .board(packet.dashboard.startPage) : Self.tripPage)
    }

    private var settings: WatchDashboard { packet.dashboard }
    private var accent: Color { settings.accent.color }
    private var workout: RideWorkout { ride.workout }
    /// Without a workout, watchOS suspends Coastal when the wrist drops; readings would be stale.
    private var resting: Bool { (dimmed || phase != .active) && !workout.running }
    /// Always On during a workout: a dimmed face that still updates about once a second.
    private var alwaysOn: Bool { dimmed && workout.running }
    /// Streets only: a train's map would be a line under the ground.
    private var showsMap: Bool { bridge.nav.map { !$0.ended && $0.leg != .transit } ?? false }

    /// The page a trip opens on. Pictures can ask for another: `-watch-page map` or `board`. Simulator debug builds only.
    private static var tripPage: Page {
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-watch-page"), arguments.indices.contains(index + 1) {
            return WatchPage(rawValue: arguments[index + 1]).map(Page.board) ?? .map
        }
        #endif
        return .nav
    }

    var body: some View {
        // Keep the pager and its focus stable while readings change. The navigation stack gives
        // each page the top corners beside the clock for toolbar items, as watchOS 10 intends.
        NavigationStack {
            TabView(selection: $page) {
                if let nav = bridge.nav {
                    NavigationPage(nav: nav, accent: accent, dimmed: dimmed)
                        .tag(Page.nav)
                        .containerBackground(Color.black, for: .tabView)
                    if showsMap {
                        TripMapPage(nav: nav, accent: accent, dimmed: dimmed)
                            .tag(Page.map)
                            .containerBackground(Color.black, for: .tabView)
                    }
                }
                ForEach(settings.pages, id: \.self) { page in
                    content(page)
                        .tag(Page.board(page))
                        .containerBackground(Color.black, for: .tabView)
                }
            }
            .tabViewStyle(.verticalPage)
        }
        .tint(accent)
        .onChange(of: settings.openingPage) { _, _ in if case .board = page { page = .board(settings.startPage) } }
        .onChange(of: settings.pages) { _, pages in
            if case .board(let shown) = page, !pages.contains(shown) { page = .board(settings.startPage) }
        }
        // A trip starting on the phone brings its navigation forward; its end goes back to the readings.
        .onChange(of: bridge.nav?.trip) { _, trip in
            guard trip != nil else {
                if page == .nav || page == .map { page = .board(settings.startPage) }
                return
            }
            // The pager can ignore a page added in the same update, so select it once it is there.
            Task {
                try? await Task.sleep(for: .milliseconds(100))
                if bridge.nav?.trip == trip { page = Self.tripPage }
            }
        }
        // The train, or the end, has no map to stay on.
        .onChange(of: showsMap) { _, shows in if !shows, page == .map { page = .nav } }
        // A tap on the wrist is a reason to look, so what it is about is already there. The map shows its turn itself.
        .onChange(of: bridge.navTaps) { _, _ in if bridge.nav != nil, page != .map { page = Self.tripPage } }
        // Like the Workout app, move to the readings once a ride starts, unless a trip is being followed.
        .onChange(of: workout.running) { _, running in
            guard running, page == .board(.ride), let face = settings.pages.first(where: { $0 == .board || $0 == .gps })
            else { return }
            page = .board(face)
        }
    }

    @ViewBuilder
    private func content(_ page: WatchPage) -> some View {
        switch page {
        case .board, .gps:
            timed(also: bridge.nav.map { [$0.validUntil] } ?? []) { time in
                SpeedFace(model: face(page, at: time), turn: resting ? nil : bridge.nav?.nextTurn(at: time), alwaysOn: alwaysOn)
            }
        case .dashboard:
            timed { time in dashboard(at: time) }
        case .ride:
            // iPhone can be quiet for minutes, so the page also changes when its ride or the status line runs out.
            timed(also: [packet.rideStandsUntil, bridge.status.expires]) { time in
                RidePage(packet: packet, bridge: bridge, ride: ride, accent: accent, alwaysOn: alwaysOn, time: time)
            }
        }
    }

    private func timed<Content: View>(also dates: [Date?] = [],
                                      @ViewBuilder content: @escaping (Date) -> Content) -> some View {
        let now = Date.now
        let ticks = resting ? [] : (packet.expirations + dates.compactMap { $0 }).filter { $0 > now }.sorted()
        return TimelineView(.explicit([now] + ticks)) { tick in
            content(max(tick.date, Date.now))
        }
    }

    /// Nil while live. Otherwise one short reason.
    private func issue(at time: Date) -> String? {
        if resting { return "Paused" }
        if packet.sentAt == .distantPast { return "Open Coastal on iPhone" }
        // Outside a ride the phone lets the board link go; that is normal, not a fault.
        if !packet.connected { return bridge.readings == nil ? "Connect board on iPhone" : "Disconnected" }
        if !packet.isFresh(at: time) { return bridge.reachable ? "Waiting for iPhone" : "iPhone not reachable" }
        return nil
    }

    private func shown(_ metric: WatchMetric, at time: Date, problem: String?) -> WatchShown {
        guard !resting else { return .missing }
        if problem == nil {
            let sample = packet.reading(metric, at: time)
            if sample != .missing { return WatchShown(value: sample.value, unit: sample.unit) }
        }
        guard let last = bridge.readings?.lastKnown(metric) else { return .missing }
        return WatchShown(value: last.value, unit: last.unit, stale: true)
    }

    // MARK: Speed

    private func face(_ source: WatchPage, at time: Date) -> SpeedFace.Model {
        let gps = source == .gps
        let problem = issue(at: time)
        let reading = problem != nil ? WatchReading.missing :
            (gps ? packet.liveGPS(at: time) : packet.reading(.speed, at: time))
        let status: String?
        if !resting, let charging = packet.chargingStatus(at: time, last: bridge.readings) { status = charging }
        else if let problem { status = problem }
        else if reading == .missing { status = gps ? (packet.gpsHint ?? "Check GPS on iPhone") : "Waiting for board" }
        else { status = nil }
        let unit = packet.readings[.speed]?.unit ?? packet.gpsSpeed?.unit ?? bridge.readings?.readings[.speed]?.unit ?? "mph"
        let battery = shown(.battery, at: time, problem: problem)
        let trailing: SpeedFace.Detail?
        if workout.running, settings.showsHeartRate, let rate = workout.heartRate {
            trailing = SpeedFace.Detail(value: "\(Int(rate.rounded()))", unit: "", icon: "heart.fill", tint: .red,
                                        stale: false, label: "Heart rate")
        } else if gps, reading != .missing, let accuracy = packet.gpsAccuracy {
            trailing = SpeedFace.Detail(value: accuracy, unit: "", icon: "scope", tint: .secondary, stale: false,
                                        label: "GPS accuracy")
        } else {
            let range = shown(.range, at: time, problem: problem)
            trailing = range == .missing ? nil :
                SpeedFace.Detail(value: "≈" + range.value, unit: range.unit, icon: "location.north.fill", tint: accent,
                                 stale: range.stale, label: "Estimated range")
        }
        return SpeedFace.Model(
            title: gps ? "GPS" : "Board",
            label: gps ? "iPhone GPS speed" : "Board speed",
            value: reading == .missing ? nil : reading.value,
            unit: reading == .missing ? unit : reading.unit,
            scale: unit == "km/h" ? 40 : 25,
            tint: gps ? .mint : accent,
            status: status,
            since: problem != nil && bridge.readings != nil && problem != "Paused" ? bridge.readings?.sentAt : nil,
            battery: Int(battery.value).map {
                SpeedFace.Battery(percent: $0, stale: battery.stale,
                                  low: $0 <= packet.reserve ?? bridge.readings?.reserve ?? WatchPacket.defaultReserve)
            },
            detail: trailing,
            rideStart: workout.running ? workout.startDate : nil,
            recording: workout.running || (packet.recording && problem == nil)
        )
    }

    // MARK: Dashboard

    private func dashboard(at time: Date) -> some View {
        let problem = issue(at: time)
        let values = [settings.main, settings.left, settings.right].map { shown($0, at: time, problem: problem) }
        let stale = values.contains(where: \.stale)
        return Group {
            if let problem, values.allSatisfy({ $0 == .missing }) {
                // Nothing to read: say what to do once, not "Not available" three times.
                Text(resting ? "Raise your wrist for readings" : problem).font(.headline)
                    .multilineTextAlignment(.center).padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // The fullest layout that fits without scrolling; scrolling only at large text sizes.
                ViewThatFits(in: .vertical) {
                    dashboardReadout(at: time, problem: problem, stale: stale, density: .regular)
                    dashboardReadout(at: time, problem: problem, stale: stale, density: .compact)
                    dashboardReadout(at: time, problem: problem, stale: stale, density: .tight)
                    ScrollView { dashboardReadout(at: time, problem: problem, stale: stale, density: .compact) }
                }
            }
        }
        .toolbar {
            // A one-word state beside the clock, so a snapshot never reads as live. A longer
            // item would push the clock off a small watch, so reasons go in the content.
            ToolbarItem(placement: .topBarLeading) {
                dashboardStatus(problem: problem, stale: stale)
            }
            // In the bottom corner, which the readings can't use anyway.
            if problem != nil && !resting {
                ToolbarItemGroup(placement: .bottomBar) {
                    Spacer()
                    Button { bridge.requestUpdate() } label: {
                        Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                            // The bar fills the button with the accent; the glyph needs its own color.
                            .foregroundStyle(.black)
                    }
                    .accessibilityHint("Requests the latest readings from your iPhone.")
                }
            }
        }
    }

    private func dashboardReadout(at time: Date, problem: String?, stale: Bool,
                                  density: WatchReadout.Density) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // A stale snapshot already says "as of" beside the clock.
            if !resting, let charging = packet.chargingStatus(at: time, last: bridge.readings) {
                Label(charging, systemImage: "bolt.fill").font(.footnote.weight(.medium))
            } else if let problem, !stale {
                Text(problem).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            WatchReadout(dashboard: settings, setup: packet.setup, density: density) { metric in
                shown(metric, at: time, problem: problem)
            }
            // Said again, because the pager doesn't always pass it on to its pages.
            .environment(\.isLuminanceReduced, dimmed)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    private func dashboardStatus(problem: String?, stale: Bool) -> some View {
        Group {
            if stale, let since = bridge.readings?.sentAt {
                AgeText(date: since, style: .narrow)
                    .accessibilityLabel("Last known readings")
            } else if problem != nil {
                Text(resting ? "Paused" : "No data")
            } else {
                // Live readings need no word. A ride being recorded does.
                if packet.recording {
                    HStack(spacing: 4) {
                        Circle().fill(alwaysOn ? Color.secondary : Color.red).frame(width: 6, height: 6).accessibilityHidden(true)
                        Text("Riding")
                    }
                }
            }
        }
        .font(.footnote.weight(.medium))
        // Explicit, so the toolbar doesn't tint it with the accent color.
        .foregroundStyle(Color(white: 0.7))
        .lineLimit(1)
    }
}

/// "As of 12 min ago" for a snapshot. Redrawn once a minute only while it is on screen.
struct AgeText: View {
    var prefix = ""
    let date: Date
    /// `.narrow` reads "12m ago", short enough to sit beside the clock.
    var style = Date.RelativeFormatStyle.UnitsStyle.abbreviated

    var body: some View {
        TimelineView(.everyMinute) { _ in
            Text(prefix + date.formatted(.relative(presentation: .numeric, unitsStyle: style)))
        }
    }
}

// MARK: - Speed face

/// One speed, read at a glance: a 270° speedometer arc, a large number, and battery plus one
/// detail in the arc's open bottom.
struct SpeedFace: View {
    struct Battery: Equatable {
        let percent: Int
        let stale: Bool
        /// At or below the rider's low-battery level from iPhone.
        let low: Bool
    }

    struct Detail: Equatable {
        let value: String
        let unit: String
        let icon: String
        let tint: Color
        let stale: Bool
        let label: String
    }

    struct Model: Equatable {
        let title: String
        let label: String
        /// Nil when there is no current speed. Never an old number.
        let value: String?
        let unit: String
        let scale: Double
        let tint: Color
        let status: String?
        let since: Date?
        let battery: Battery?
        let detail: Detail?
        let rideStart: Date?
        let recording: Bool

        var fraction: Double {
            guard let value, let speed = Double(value.replacingOccurrences(of: ",", with: ".")) else { return 0 }
            return min(1, max(0, speed / scale))
        }
    }

    let model: Model
    /// The followed trip's next turn, in the corner opposite the clock.
    let turn: WatchNav.Turn?
    let alwaysOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The words grow with the Watch's text size as far as the dial has room.
    @ScaledMetric(relativeTo: .footnote) private var textScale: CGFloat = 1
    private var words: CGFloat { min(1.1, max(1, textScale)) }

    var body: some View {
        // Laid out on the whole display. The paged view's safe area keeps a wide band at the top
        // and bottom on every size (56 pt and 40 pt on a 49 mm Ultra); centring the gauge in it
        // left the face sitting low. The layout keeps clear of the clock instead.
        GeometryReader { geometry in
            let layout = WatchFaceLayout(display: geometry.size)
            let size = layout.diameter
            ZStack {
                gauge(size)
                center(size)
                    .offset(y: -size * 0.02)
                // Inset from the display's rounded corners.
                footer(size)
                    .frame(width: layout.footerWidth)
                    .offset(y: layout.footerY - layout.center.y)
            }
            .frame(width: size, height: size)
            .position(layout.center)
            if let turn {
                TurnCorner(turn: turn, scale: size / 158, color: alwaysOn ? Color(white: 0.75) : turn.near ? model.tint : .white)
                    .padding(.leading, 12).frame(width: geometry.size.width * (1 - WatchFaceLayout.clockShare), alignment: .leading)
                    // The clock's own height.
                    .position(x: geometry.size.width * (1 - WatchFaceLayout.clockShare) / 2, y: geometry.size.height * 0.082)
            }
        }
        .ignoresSafeArea()
        // Speed isn't private. A privacy-sensitive face would be redacted in Always On mid-ride.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.label)
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func gauge(_ size: CGFloat) -> some View {
        let line = max(6, size * 0.055)
        let style = StrokeStyle(lineWidth: line, lineCap: .round)
        return ZStack {
            Circle().trim(from: 0, to: 0.75)
                .stroke(Color.white.opacity(alwaysOn ? 0.08 : 0.14), style: style)
            Circle().trim(from: 0, to: 0.75 * model.fraction)
                .stroke(alwaysOn ? AnyShapeStyle(Color.white.opacity(0.55)) :
                            AnyShapeStyle(model.tint),
                        style: style)
                .animation(reduceMotion || alwaysOn ? nil : .easeOut(duration: 0.35), value: model.fraction)
        }
        .rotationEffect(.degrees(135))
        .padding(line / 2)
    }

    private func center(_ size: CGFloat) -> some View {
        VStack(spacing: size * 0.005) {
            HStack(spacing: 4) {
                if model.recording {
                    Circle().fill(alwaysOn ? Color.secondary : Color.red).frame(width: 6, height: 6)
                }
                Text(model.title)
                    .font(.system(size: size * 0.08 * words, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            if let value = model.value {
                Text(value)
                    .font(.system(size: size * 0.37, weight: alwaysOn ? .medium : .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(alwaysOn ? Color.white.opacity(0.75) : .white)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    // The font's own line is taller than its digits.
                    .frame(height: size * 0.36)
                Text(model.unit)
                    .font(.system(size: size * 0.09 * words, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            } else {
                // No number at all when speed isn't current: just say why.
                Text(model.status ?? "No speed")
                    .font(.system(size: size * 0.1, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(alwaysOn ? 0.5 : 0.7))
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.7)
                    .frame(maxWidth: size * 0.66)
                    .padding(.vertical, size * 0.03)
                if let since = model.since {
                    AgeText(prefix: "As of ", date: since)
                        .font(.system(size: size * 0.08 * words, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            if let start = model.rideStart, model.value != nil {
                Text(timerInterval: start...Date.distantFuture, countsDown: false)
                    .font(.system(size: size * 0.09 * words, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(alwaysOn ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            } else if model.value != nil, let status = model.status {
                // A parked board on its charger still reports a speed.
                Text(status)
                    .font(.system(size: size * 0.09 * words, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(alwaysOn ? 0.5 : 0.8))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: size * 0.66)
            }
        }
    }

    private func footer(_ size: CGFloat) -> some View {
        let font = Font.system(size: size * 0.085 * words, weight: .semibold, design: .rounded)
        return HStack(alignment: .center) {
            if let battery = model.battery {
                HStack(spacing: 4) {
                    BatteryBar(percent: battery.percent,
                               tint: battery.stale || alwaysOn ? .gray : (battery.low ? .red : .green))
                        .frame(width: size * 0.13, height: size * 0.06)
                    Text("\(battery.percent)%")
                        .foregroundStyle(battery.stale || alwaysOn ? AnyShapeStyle(.secondary) :
                            battery.low ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                }
            }
            Spacer(minLength: 4)
            if let detail = model.detail {
                HStack(spacing: 3) {
                    Image(systemName: detail.icon)
                        .font(.system(size: size * 0.06))
                        .foregroundStyle(detail.stale || alwaysOn ? AnyShapeStyle(.secondary) : AnyShapeStyle(detail.tint))
                    Text(detail.unit.isEmpty ? detail.value : "\(detail.value) \(detail.unit)")
                        .foregroundStyle(detail.stale || alwaysOn ? .secondary : .primary)
                }
            }
        }
        .font(font)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.55)
    }

    private var accessibilityValue: String {
        var parts = [model.value.map { "\($0) \(model.unit)" } ?? "Unavailable"]
        if let status = model.status { parts.append(status) }
        if let battery = model.battery {
            parts.append("Battery \(battery.percent) percent" + (battery.stale ? ", last known" : ""))
        }
        if let detail = model.detail {
            // The label already says that the range is an estimate.
            let value = detail.value.replacingOccurrences(of: "≈", with: "")
            parts.append("\(detail.label) \(value) \(detail.unit)" + (detail.stale ? ", last known" : ""))
        }
        if let turn { parts.append("Next turn: \(turn.spoken)") }
        return parts.joined(separator: ". ")
    }
}

/// A small battery glyph whose fill tracks the charge.
struct BatteryBar: View {
    /// Gap between the outline and the fill.
    private static let inset: CGFloat = 2
    let percent: Int
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            let cap = geometry.size.width * 0.08
            let inside = geometry.size.width - cap - 1 - 2 * Self.inset
            HStack(spacing: 1) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: geometry.size.height * 0.28, style: .continuous)
                        .stroke(Color.white.opacity(0.45), lineWidth: 1)
                    RoundedRectangle(cornerRadius: geometry.size.height * 0.18, style: .continuous)
                        .fill(tint)
                        .frame(width: WatchFaceLayout.batteryFill(percent: percent, width: inside))
                        .padding(Self.inset)
                }
                RoundedRectangle(cornerRadius: 1).fill(Color.white.opacity(0.45))
                    .frame(width: cap, height: geometry.size.height * 0.4)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Ride page

/// Session controls lead the pager, as in the Workout app: one large Start, or End with the
/// ride's time and heart rate, and a summary afterwards.
struct RidePage: View {
    let packet: WatchPacket
    let bridge: WatchReceiver
    let ride: WatchRideController
    let accent: Color
    let alwaysOn: Bool
    let time: Date

    @ScaledMetric(relativeTo: .title) private var scaledTimer: CGFloat = 42
    private var timerSize: CGFloat { min(scaledTimer, 50) }
    private var workout: RideWorkout { ride.workout }
    private var settings: WatchDashboard { packet.dashboard }

    var body: some View {
        // Everything on one screen where it fits, as on a 49 mm Ultra; a tighter version on
        // small watches; scrolling only at large text sizes.
        ViewThatFits(in: .vertical) {
            page(compact: false)
            page(compact: true)
            ScrollView { page(compact: true) }
        }
    }

    private func page(compact: Bool) -> some View {
        VStack(spacing: compact ? 4 : 8) {
            if workout.running, let start = workout.startDate { running(start, compact: compact) } else { idle(compact: compact) }
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }

    private func running(_ start: Date, compact: Bool) -> some View {
        VStack(spacing: compact ? 4 : 8) {
            Text(timerInterval: start...Date.distantFuture, countsDown: false)
                .font(.system(size: compact ? timerSize * 0.85 : timerSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(alwaysOn ? Color(white: 0.85) : .white)
                .accessibilityLabel("Ride time")
            // Units go before the numbers do on a narrow watch; the icons still say which is which.
            ViewThatFits(in: .horizontal) {
                stats(units: true, spacing: compact ? 10 : 18)
                stats(units: false, spacing: 10)
            }
            // Clear of the display's edge and of the page dots.
            .padding(.horizontal, 8)
            if !alwaysOn {
                RoundAction(title: "End", icon: "xmark", tint: .red, disabled: workout.phase == .ending, compact: true,
                            inline: compact, scale: 0.8) {
                    ride.endRide()
                }
                if let phoneLine { status(phoneLine) }
            }
        }
    }

    private func stats(units: Bool, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            if settings.showsHeartRate {
                Stat(value: workout.heartRate.map { "\(Int($0.rounded()))" }, unit: "bpm", icon: "heart.fill",
                     tint: .red, label: "Heart rate", dimmed: alwaysOn, showsUnit: units)
            }
            Stat(value: workout.energy.map { "\(Int($0.rounded()))" }, unit: "cal", icon: "flame.fill",
                 tint: .orange, label: "Active energy", dimmed: alwaysOn, showsUnit: units)
        }
    }

    @ViewBuilder
    private func idle(compact: Bool) -> some View {
        let summary = workout.phase == .idle ? workout.summary : nil
        if let summary { RideSummary(summary: summary) }
        let actions = WatchRideAction.offered(phoneRecording: ride.phoneRideWaiting(at: time), healthAllowed: bridge.healthAllowed)
        if actions == [.end] {
            endButton("End Ride", scale: compact ? 0.8 : 1)
            // A quiet iPhone may also be out of reach, and End must say so.
            status(bridge.status.shown(at: time)?.message ?? "Riding on iPhone")
        } else {
            startButton(compact: compact, inline: compact && summary != nil, at: time, ends: actions.contains(.end))
        }
    }

    private func endButton(_ title: String, scale: CGFloat) -> some View {
        RoundAction(title: title, icon: "xmark", tint: .red, disabled: workout.phase == .starting, prominent: true,
                    scale: scale) { ride.endRide() }
            .accessibilityHint("Ends the ride on iPhone.")
    }

    /// `ends`: End sits beside Join, so a ride is never stuck when the workout can't start.
    /// `inline`: a small display shows the last ride above, so Start becomes a capsule that fits below it.
    @ViewBuilder private func startButton(compact: Bool, inline: Bool, at time: Date, ends: Bool) -> some View {
        let charging = bridge.setupComplete && !ride.phoneRideWaiting(at: time) && packet.isCharging(at: time)
        let disabled = !bridge.setupComplete || charging || workout.phase == .starting
        if ends {
            // Clear of the page dots; smaller, then one above the other, at large text sizes.
            ViewThatFits(in: .horizontal) {
                if !compact { HStack(spacing: 14) { join(0.8, disabled: disabled); endButton("End", scale: 0.8) }.padding(.horizontal, 8) }
                HStack(spacing: 14) { join(0.65, disabled: disabled); endButton("End", scale: 0.65) }.padding(.horizontal, 8)
                VStack(spacing: 8) { join(0.65, disabled: disabled); endButton("End", scale: 0.65) }
            }
        } else {
            RoundAction(title: "Start Ride", icon: "figure.skateboarding", tint: accent, disabled: disabled,
                        prominent: true, inline: inline, scale: compact ? 0.8 : 1) { ride.startRide() }
                .accessibilityHint(bridge.healthAllowed ? "Starts a workout on your watch and records the ride on iPhone." : "Records the ride on iPhone.")
        }
        if workout.phase == .starting { ProgressView().frame(height: 20) }
        if let problem = workout.problem { status(problem) }
        if !bridge.setupComplete { status(SetupGate.watchInstruction(bridge.packet)) }
        else if charging { status("Unplug to start a ride") }
        else if let reply = bridge.status.shown(at: time) { status(reply.message) }
        else if ride.phoneRideWaiting(at: time) { status("Riding on iPhone") }
        else if let line = packet.chargingStatus(at: time, last: bridge.readings) { status(line) }
    }

    private func join(_ scale: CGFloat, disabled: Bool) -> some View {
        RoundAction(title: "Join", icon: "figure.skateboarding", tint: accent, disabled: disabled,
                    prominent: true, scale: scale) { ride.startRide() }
            .accessibilityHint("Starts a workout on your watch for the ride on iPhone.")
    }

    /// Nil while iPhone records too, as it should. Only the exception needs words.
    private var phoneLine: String? {
        if bridge.standingRide(at: time) != nil { return nil }
        // "Starting" means the phone accepted the request; if no ride follows, say so.
        return (bridge.status.shown(at: time) ?? .idle).message
    }

    private func status(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A circular control with its title beneath, as in the Workout app's controls page.
private struct RoundAction: View {
    let title: String
    let icon: String
    let tint: Color
    var disabled = false
    var prominent = false
    var compact = false
    /// A capsule with the title beside the icon, for a small display.
    var inline = false
    /// Share of the full-size control's diameter.
    var scale: CGFloat = 1
    let action: () -> Void
    @ScaledMetric(relativeTo: .title) private var base: CGFloat = 64
    /// Capped, so the title below stays on a small watch at large text sizes.
    private var diameter: CGFloat { min(base, 72) * scale }

    var body: some View {
        Button(action: action) {
            if inline {
                Label(title, systemImage: icon)
                    .font(.headline)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(tint)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 40)
                    .background(Capsule().fill(tint.opacity(0.22)))
            } else {
                stacked
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
    }

    private var stacked: some View {
        VStack(spacing: compact ? 3 : 6) {
                Image(systemName: icon)
                    .font(.system(size: diameter * 0.42, weight: .semibold))
                    .foregroundStyle(prominent ? Color.black : tint)
                    .frame(width: prominent ? diameter * 1.25 : diameter, height: prominent ? diameter * 1.25 : diameter)
                    .background(Circle().fill(prominent ? tint : tint.opacity(0.22)))
                Text(title).font(.headline)
        }
    }
}

/// The end-of-ride summary Apple's workout guidance calls for.
private struct RideSummary: View {
    let summary: RideWorkout.Summary

    var body: some View {
        VStack(spacing: 2) {
            Text("Last ride").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            Text(Duration.seconds(summary.duration)
                .formatted(.time(pattern: summary.duration >= 3600 ? .hourMinuteSecond : .minuteSecond)))
                .font(.system(.title, design: .rounded).weight(.semibold)).monospacedDigit()
            Text([summary.energy.map { "\(Int($0.rounded())) cal" },
                  summary.savedToHealth ? "Saved to Health" : nil].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.bottom, 4).padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
    }
}

private struct Stat: View {
    let value: String?
    let unit: String
    let icon: String
    let tint: Color
    let label: String
    let dimmed: Bool
    var showsUnit = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Image(systemName: icon).font(.footnote).foregroundStyle(dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint))
            Text(value ?? "--").font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
            // The unit never wraps onto a second line ("BP M" on a 40 mm watch).
            if showsUnit { Text(unit).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).fixedSize() }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value.map { "\($0) \(unit)" } ?? "Unavailable")
    }
}
