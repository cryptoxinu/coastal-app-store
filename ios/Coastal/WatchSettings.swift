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

/// The phone preview and the watch use the same layout: left-aligned rows like the Workout app,
/// a small label above each value, the main reading largest.
struct WatchReadout: View {
    let dashboard: WatchDashboard
    let setup: String
    enum Density {
        /// A label above each value.
        case regular
        /// One line per secondary reading, label beside the value.
        case compact
        /// Compact, with a smaller main value and no setup line, for the smallest watches.
        case tight
    }

    var density = Density.regular
    private var compact: Bool { density != .regular }
    let reading: (WatchMetric) -> WatchShown
    @Environment(\.isLuminanceReduced) private var dimmed
    @ScaledMetric(relativeTo: .largeTitle) private var mainSize: CGFloat = 44
    @ScaledMetric(relativeTo: .title2) private var rowSize: CGFloat = 26

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 6) {
            row(dashboard.main, icon: dashboard.mainIcon, primary: true)
            if compact {
                line(dashboard.left, icon: dashboard.leftIcon)
                line(dashboard.right, icon: dashboard.rightIcon)
            } else {
                row(dashboard.left, icon: dashboard.leftIcon)
                row(dashboard.right, icon: dashboard.rightIcon)
            }
            // The smallest watches drop the setup line rather than scroll the readings.
            if dashboard.showSetup && !setup.isEmpty && density != .tight {
                Text(setup)
                    .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    .accessibilityLabel("Wheel setup, \(setup)")
            }
        }
        // Readings aren't private, so the Always On dashboard stays readable.
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The longest title that fits.
    private func name(_ metric: WatchMetric) -> some View {
        ViewThatFits(in: .horizontal) {
            ForEach(metric.titles, id: \.self) { Text($0.uppercased()) }
        }
        .tracking(0.6).foregroundStyle(.secondary)
    }

    /// Label leading, value trailing, on one line.
    private func line(_ metric: WatchMetric, icon: String?) -> some View {
        let sample = reading(metric)
        let unavailable = sample.value.isEmpty || sample.value == "—"
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            if dashboard.showIcons {
                Image(systemName: icon ?? metric.icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(dashboard.accent.color))
                    .accessibilityHidden(true)
            }
            name(metric).font(.caption2.weight(.semibold))
            Spacer(minLength: 4)
            // The value gets its width first; the label shrinks, then truncates.
            Text(unavailable ? "—" : sample.value)
                .font(.system(size: rowSize * (density == .tight ? 0.75 : 0.85), weight: .semibold, design: .rounded))
                .monospacedDigit()
                .layoutPriority(1)
                .foregroundStyle(sample.stale || dimmed || unavailable ? Color.white.opacity(0.6) : .white)
            if !unavailable && !sample.unit.isEmpty {
                Text(sample.unit.uppercased())
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.title)
        .accessibilityValue(unavailable ? "Unavailable" :
            "\(sample.value) \(sample.unit)" + (sample.stale ? ", last known" : ""))
    }

    private func row(_ metric: WatchMetric, icon: String?, primary: Bool = false) -> some View {
        let sample = reading(metric)
        let accent = dashboard.accent.color
        let unavailable = sample.value.isEmpty || sample.value == "—"
        let size = primary ? (density == .tight ? mainSize * 0.75 : mainSize) : rowSize
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if dashboard.showIcons {
                    Image(systemName: icon ?? metric.icon)
                        .foregroundStyle(dimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(accent))
                        .accessibilityHidden(true)
                }
                name(metric)
            }
            // Clear of the Watch's page dots.
            .padding(.trailing, primary ? 10 : 0)
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if unavailable {
                    Text("Not available")
                        .font(.system(.body, design: .rounded).weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(sample.value)
                        .font(.system(size: size, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(sample.stale || dimmed ? Color.white.opacity(0.6) :
                            (primary ? accent : .white))
                }
                if !unavailable && !sample.unit.isEmpty {
                    Text(sample.unit.uppercased())
                        .font(.system(size: primary ? 15 : 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.title)
        .accessibilityValue(unavailable ? "Unavailable" :
            "\(sample.value) \(sample.unit)" + (sample.stale ? ", last known" : ""))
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
                WatchReadout(dashboard: dashboard, setup: setup, reading: example)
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
