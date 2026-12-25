import SwiftUI

extension WatchAccent {
    var color: Color {
        switch self {
        case .orange: Color(red: 1, green: 0.404, blue: 0.114)
        case .mint: .mint
        case .blue: Color(red: 0.35, green: 0.73, blue: 1)
        case .white: .white
        }
    }
}

/// One dashboard value. Stale values are last known readings shown with their age.
struct WatchShown: Equatable {
    let value: String
    let unit: String
    var stale = false

    static let missing = WatchShown(value: "—", unit: "")
}

/// One reading on the dashboard, with the rider's own symbol for its place.
struct WatchRow: Equatable {
    let metric: WatchMetric
    var icon: String?
}

extension WatchDashboard {
    /// The readings in order, the lead first. On a charger the charge leads: a parked board's speed says nothing, so
    /// range takes its place. The rider's stored choices don't change.
    func rows(charging: Bool) -> [WatchRow] {
        let chosen = [WatchRow(metric: main, icon: mainIcon), WatchRow(metric: left, icon: leftIcon), WatchRow(metric: right, icon: rightIcon)]
        guard charging else { return chosen }
        var others = chosen.filter { $0.metric != .battery }
        if let speed = others.firstIndex(where: { $0.metric == .speed }) {
            if others.contains(where: { $0.metric == .range }) { others.remove(at: speed) } else { others[speed] = WatchRow(metric: .range) }
        }
        let charge = chosen.first { $0.metric == .battery } ?? WatchRow(metric: .battery)
        return [charge] + others.prefix(2)
    }
}

/// The dashboard, the same on the Watch and in the phone's preview: one large number, then a line for each other
/// reading, with every number lined up on the right.
struct WatchReadout: View {
    let rows: [WatchRow]
    let showIcons: Bool
    /// The lead's unit, the only color here. Nil when something else on the page already has it.
    let accent: Color?
    /// A charge at or below this is low.
    let reserve: Int
    /// The display's width against the smallest Watch's.
    let scale: CGFloat
    /// A last line, such as the wheel setup.
    var caption: String?
    let reading: (WatchMetric) -> WatchShown
    @Environment(\.isLuminanceReduced) private var dimmed
    @ScaledMetric(relativeTo: .footnote) private var labelSize: CGFloat = 13
    @ScaledMetric(relativeTo: .title3) private var valueSize: CGFloat = 19

    private static let quiet = Color(white: 0.7)

    /// How much gives way so that every name stays beside its number, on one line. The whole page changes together.
    private struct Fit {
        var icons = true
        var label: CGFloat = 1
        var value: CGFloat = 1
    }

    var body: some View {
        // Icons go before the words shrink much.
        ViewThatFits(in: .horizontal) {
            page(Fit())
            page(Fit(label: 0.85))
            page(Fit(icons: false))
            page(Fit(icons: false, label: 0.8))
            page(Fit(icons: false, label: 0.8, value: 0.85))
            page(Fit(icons: false, label: 0.7, value: 0.7))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func page(_ fit: Fit) -> some View {
        VStack(alignment: .leading, spacing: 4 * scale) {
            // These two shrink by themselves, so they have no say in which page fits.
            if let first = rows.first { lead(first, icons: fit.icons).frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity) }
            VStack(spacing: 2 * scale) {
                ForEach(Array(rows.dropFirst().enumerated()), id: \.offset) { _, row in line(row, fit) }
            }
            if let caption {
                Text(caption).font(.system(size: labelSize * 0.9, weight: .medium)).foregroundStyle(Self.quiet)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func lead(_ row: WatchRow, icons: Bool) -> some View {
        let shown = Shown(row, reading(row.metric), reserve: reserve)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if showIcons, icons { icon(shown) }
                Text(row.metric.shortTitle).font(.system(size: labelSize, weight: .medium)).foregroundStyle(Self.quiet)
                if showIcons, !icons, shown.percent != nil { icon(shown) }
            }
            .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: (shown.unit == "%" ? 1 : 4) * scale) {
                if shown.missing {
                    Text("No reading").font(.system(size: 22 * scale, weight: .semibold, design: .rounded)).foregroundStyle(ink(shown))
                } else {
                    Text(shown.value).font(.system(size: 46 * scale, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(ink(shown))
                }
                if !shown.unit.isEmpty {
                    Text(shown.unit).font(.system(size: 22 * scale, weight: .bold, design: .rounded))
                        .foregroundStyle(shown.low || shown.stale || dimmed ? ink(shown) : accent ?? Self.quiet)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.5)
            // The font's own line is taller than its digits.
            .frame(maxWidth: .infinity, minHeight: 42 * scale, maxHeight: 42 * scale, alignment: .trailing)
        }
        .modifier(Spoken(shown: shown))
    }

    private func line(_ row: WatchRow, _ fit: Fit) -> some View {
        let shown = Shown(row, reading(row.metric), reserve: reserve)
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            if showIcons, fit.icons { icon(shown) }
            Text(row.metric.shortTitle).font(.system(size: labelSize * fit.label, weight: .medium)).foregroundStyle(Self.quiet)
            Spacer(minLength: 0)
            // Without the icons the battery still shows how full it is, beside its number.
            if showIcons, !fit.icons, shown.percent != nil { icon(shown) }
            number(shown, scale: fit.value)
        }
        // Below the smallest fit, which no real reading reaches, shrink rather than cut.
        .lineLimit(1).minimumScaleFactor(0.6)
        .modifier(Spoken(shown: shown))
    }

    private func number(_ shown: Shown, scale: CGFloat) -> some View {
        // A percent sign belongs to its number. Any other unit steps back.
        let percent = shown.unit == "%"
        let value = Text(shown.value + (percent ? "%" : "")).font(.system(size: valueSize * scale, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(ink(shown))
        return (percent || shown.unit.isEmpty ? value :
            value + Text(" " + shown.unit).font(.system(size: labelSize * scale, weight: .semibold, design: .rounded)).foregroundStyle(Self.quiet))
    }

    private func ink(_ shown: Shown) -> Color {
        if shown.missing || shown.stale || dimmed { return Color(white: 0.65) }
        return shown.low ? .red : .white
    }

    @ViewBuilder private func icon(_ shown: Shown) -> some View {
        let size = labelSize
        if let percent = shown.percent, shown.icon == nil {
            BatteryGlyph(percent: percent, tint: shown.low && !shown.stale && !dimmed ? .red : Self.quiet)
                .frame(width: size * 1.4, height: size * 0.7)
        } else {
            Image(systemName: shown.icon ?? shown.metric.icon).font(.system(size: size * 0.9, weight: .semibold))
                .foregroundStyle(shown.low && !shown.stale && !dimmed ? .red : Self.quiet)
                // One width, so the names line up.
                .frame(width: size * 1.4)
                .accessibilityHidden(true)
        }
    }

    /// A reading as the page writes it.
    private struct Shown {
        let metric: WatchMetric
        let icon: String?
        let value: String
        let unit: String
        let stale: Bool
        let missing: Bool
        /// The charge, for the battery's own symbol.
        let percent: Int?
        let low: Bool

        init(_ row: WatchRow, _ sample: WatchShown, reserve: Int) {
            metric = row.metric
            icon = row.icon
            missing = sample.value.isEmpty || sample.value == "—"
            // An estimate looks like one.
            value = missing ? "—" : (row.metric == .range ? "≈" : "") + sample.value
            unit = missing ? "" : sample.unit
            stale = sample.stale
            percent = row.metric == .battery ? Int(sample.value) : nil
            low = percent.map { $0 <= reserve } ?? false
        }

        var spoken: String {
            guard !missing else { return "Unavailable" }
            // The name already says that a range is an estimate.
            return "\(value.replacingOccurrences(of: "≈", with: "")) \(unit)" + (low ? ", low" : "") + (stale ? ", last known" : "")
        }
    }

    private struct Spoken: ViewModifier {
        let shown: Shown
        func body(content: Content) -> some View {
            content.accessibilityElement(children: .ignore).accessibilityLabel(shown.metric.title).accessibilityValue(shown.spoken)
        }
    }
}

/// A small battery whose fill tracks the charge.
struct BatteryGlyph: View {
    /// Gap between the outline and the fill.
    private static let inset: CGFloat = 2
    let percent: Int
    let tint: Color

    /// How much of the inside, `width` points across, a charge fills. A sliver always shows until empty.
    nonisolated static func fill(percent: Int, width: CGFloat) -> CGFloat {
        guard percent > 0, width > 0 else { return 0 }
        return min(width, max(2, width * CGFloat(percent) / 100))
    }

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
                        .frame(width: Self.fill(percent: percent, width: inside))
                        .padding(Self.inset)
                }
                RoundedRectangle(cornerRadius: 1).fill(Color.white.opacity(0.45))
                    .frame(width: cap, height: geometry.size.height * 0.4)
            }
        }
        .accessibilityHidden(true)
    }
}

#if os(iOS)
struct WatchSettings: View {
    @Environment(HealthChoice.self) private var health
    @Binding var dashboard: WatchDashboard
    var setup: String
    let preferences: Preferences
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    /// What a trip's Watch workout can do on this iPhone, for the Trips footer. Read again on the setting, on coming
    /// back from Settings or the Watch app, and when the paired Watch or Coastal on it changes.
    @State private var tripWatch = TripWorkoutWatch.ready
    @State private var watchChanges = 0

    var body: some View {
        Form {
            Section {
                WatchReadout(rows: dashboard.rows(charging: false), showIcons: dashboard.showIcons, accent: dashboard.accent.color,
                             reserve: preferences.reserve, scale: 1.27, caption: dashboard.showSetup && !setup.isEmpty ? setup : nil,
                             reading: example)
                    .padding(16)
                    .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : 236)
                    .background(.black, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 40, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 3))
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("watchPreview")
            }
            .listRowBackground(Color.clear)
            Section {
                NavigationLink {
                    WatchPagesEditor(dashboard: $dashboard)
                } label: {
                    LabeledContent("Pages", value: "\(dashboard.pages.count) of \(WatchPage.allCases.count)")
                }
                .accessibilityIdentifier("watchPages")
                accentPicker
                NavigationLink("Customize") { WatchCustomize(dashboard: $dashboard) }
                    .accessibilityIdentifier("watchCustomize")
            }
            HealthSettings(dashboard: $dashboard, hasSaved: preferences.rides.contains { $0.heartSummary != nil || $0.heartRate != nil })
            if health.enabled {
                Section("Rides") {
                    Toggle("Start with iPhone rides", isOn: $dashboard.startsWithPhoneRide)
                        .accessibilityIdentifier("watchAutoStart")
                    // Trips saved as workouts follow this too.
                    Toggle("Save to Apple Health", isOn: $dashboard.savesToHealth)
                        .accessibilityIdentifier("watchSavesToHealth")
                }
            }
            Section {
                if health.enabled {
                    Toggle("Track trips as Watch workouts", isOn: $dashboard.tracksTrips)
                        .accessibilityIdentifier("watchTripWorkouts")
                    if dashboard.tracksTrips, tripWatch == .denied {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }.accessibilityIdentifier("watchTripSettings")
                    }
                }
                NavigationLink("Trips on your Watch") {
                    FactsPage(title: "Trips on your Watch", facts: WatchDashboard.tripFacts(savesToHealth: dashboard.savesToHealth))
                }
                .accessibilityIdentifier("watchTripFacts")
            } header: {
                Text("Trips")
            } footer: {
                if health.enabled {
                    Text(WatchDashboard.tripWorkoutsFooter(tracks: dashboard.tracksTrips, watch: tripWatch))
                        .accessibilityIdentifier("watchTripWorkoutsFooter")
                }
            }
            Button("Reset watch settings") {
                dashboard = resetLayout
            }.tint(Color.ink).disabled(dashboard == resetLayout)
        }
        .scrollContentBackground(.hidden).background(Color.road)
        .task(id: TripWatchRead(tracks: health.enabled && dashboard.tracksTrips, active: scenePhase == .active, changes: watchChanges)) {
            tripWatch = WatchTripWorkout.status(tracks: health.enabled && dashboard.tracksTrips)
        }
        .onReceive(NotificationCenter.default.publisher(for: .coastWatchStateChanged)) { _ in watchChanges += 1 }
        .navigationTitle("Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var resetLayout: WatchDashboard {
        var layout = WatchDashboard()
        layout.showsHeartRate = health.enabled && dashboard.showsHeartRate
        return layout
    }

    private var accentPicker: some View {
        Picker("Accent", selection: $dashboard.accent) {
            ForEach(WatchAccent.allCases, id: \.self) { accent in
                Label {
                    Text(accent.rawValue.capitalized)
                } icon: {
                    Image(systemName: "circle.fill").foregroundStyle(accent.color)
                }.tag(accent)
            }
        }
    }

    private func example(_ metric: WatchMetric) -> WatchShown {
        switch metric {
        case .speed: WatchShown(value: preferences.number(12.4), unit: preferences.speedUnit)
        case .odometer: WatchShown(value: preferences.number(327), unit: preferences.unit)
        case .trip: WatchShown(value: preferences.number(18.6), unit: preferences.unit)
        case .ride: WatchShown(value: preferences.number(2.4), unit: preferences.unit)
        case .battery: WatchShown(value: "82", unit: "%")
        case .range: WatchShown(value: preferences.number(6.8), unit: preferences.unit)
        case .mode: WatchShown(value: "Expert", unit: "")
        }
    }
}

/// Styling the watch rarely needs. Every value is the same stored setting as in earlier versions.
struct WatchCustomize: View {
    @Binding var dashboard: WatchDashboard

    var body: some View {
        Form {
            Section("Dashboard readings") {
                metricPicker("Main", selection: $dashboard.main)
                metricPicker("Lower left", selection: $dashboard.left)
                metricPicker("Lower right", selection: $dashboard.right)
            }
            Section {
                Picker("Open to", selection: Binding(get: { dashboard.startPage },
                                                     set: { dashboard.openingPage = $0 })) {
                    ForEach(dashboard.pages, id: \.self) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                Toggle("Show wheel setup", isOn: $dashboard.showSetup)
            }
            Section("Complications") {
                Picker("Round and corner", selection: $dashboard.complication) {
                    ForEach(WatchComplicationFocus.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Section("Icons") {
                Toggle("Show icons", isOn: $dashboard.showIcons)
                if dashboard.showIcons {
                    iconPicker("Main icon", metric: dashboard.main, selection: $dashboard.mainIcon)
                    iconPicker("Left icon", metric: dashboard.left, selection: $dashboard.leftIcon)
                    iconPicker("Right icon", metric: dashboard.right, selection: $dashboard.rightIcon)
                }
            }
        }
        .scrollContentBackground(.hidden).background(Color.road)
        .navigationTitle("Customize")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func metricPicker(_ title: String, selection: Binding<WatchMetric>) -> some View {
        Picker(title, selection: selection) {
            ForEach(WatchMetric.allCases, id: \.self) { metric in
                Label(metric.title, systemImage: metric.icon).tag(metric)
            }
        }
    }

    private func iconPicker(_ title: String, metric: WatchMetric, selection: Binding<String?>) -> some View {
        Picker(title, selection: selection) {
            Label("Automatic", systemImage: metric.icon).tag(nil as String?)
            Label("Bolt", systemImage: "bolt.fill").tag("bolt.fill" as String?)
            Label("Flag", systemImage: "flag.fill").tag("flag.fill" as String?)
            Label("Compass", systemImage: "location.north.fill").tag("location.north.fill" as String?)
            Label("Flame", systemImage: "flame.fill").tag("flame.fill" as String?)
            Label("Mountains", systemImage: "mountain.2.fill").tag("mountain.2.fill" as String?)
            Label("Star", systemImage: "star.fill").tag("star.fill" as String?)
        }
    }

}

/// Reorder and hide watch pages. The Ride page stays so rides can always be started and ended.
struct WatchPagesEditor: View {
    @Binding var dashboard: WatchDashboard

    private var hidden: [WatchPage] {
        WatchPage.allCases.filter { !dashboard.pages.contains($0) }
    }

    var body: some View {
        List {
            Section {
                ForEach(dashboard.pages, id: \.self) { page in
                    Label(page.title, systemImage: page.icon)
                        .deleteDisabled(page == .ride)
                }
                .onMove { dashboard.pages.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { dashboard.pages.remove(atOffsets: $0) }
            } header: {
                Text("Shown")
            }
            if !hidden.isEmpty {
                Section("Hidden") {
                    ForEach(hidden, id: \.self) { page in
                        Button {
                            dashboard.pages.append(page)
                        } label: {
                            Label(page.title, systemImage: "plus.circle.fill")
                        }
                        .accessibilityHint("Shows this page on your watch.")
                    }
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .scrollContentBackground(.hidden).background(Color.road)
        .navigationTitle("Watch pages")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// When the Trips footer reads what the Watch can do.
private struct TripWatchRead: Hashable {
    let tracks: Bool
    let active: Bool
    let changes: Int
}
#endif

/// What a trip's Watch workout can do on this iPhone.
enum TripWorkoutWatch: Equatable, Sendable {
    case ready
    /// No Apple Watch is paired.
    case none
    /// A Watch is paired without the Coastal Watch app.
    case notInstalled
    /// Apple Health doesn't let Coastal save workouts.
    case denied
}

extension WatchDashboard {
    /// One line, true to what happens now: when no Watch can run a workout, when Health blocks it, and that a tap at a turn
    /// can't be relied on. `tripFacts` has the rest.
    static func tripWorkoutsFooter(tracks: Bool, watch: TripWorkoutWatch) -> String {
        switch watch {
        case .none: "No Apple Watch is paired with this iPhone."
        case .notInstalled: "Install Coastal on your Apple Watch first."
        case .denied where tracks: "Apple Health isn’t letting Coastal save workouts."
        case .ready, .denied:
            tracks ? "Taps at turns can come late or not at all." : "When off, turns show only while Coastal is open on your Watch."
        }
    }

    #if os(iOS)
    /// Promises a Health workout only when one is saved.
    static func tripFacts(savesToHealth: Bool) -> [Fact] {
        [
            Fact(title: "Tracked as workouts", text: "Your Watch keeps directions on screen and taps you at turns, even with your wrist down."),
            Fact(title: "Not tracked", text: "No workout is saved, and turns arrive only while Coastal is open on your Watch."),
            Fact(title: "Taps", text: "One can come late or not at all."),
            Fact(title: "Apple Health", text: savesToHealth ? "Each tracked trip is saved as a workout." : "Trips aren’t saved, because “Save to Apple Health” is off."),
            // iOS has no link straight to this page, so the way there is written out.
            Fact(title: "If Health blocks workouts", text: "Allow Coastal in Settings › Privacy & Security › Health."),
            Fact(title: "Changes", text: "They apply from your next trip."),
        ]
    }
    #endif
}
