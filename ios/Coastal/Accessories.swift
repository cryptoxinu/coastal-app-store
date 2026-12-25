import Charts
import SwiftUI

extension View {
    func confirmsLights(_ change: Binding<LightChange?>, session: BoardSession) -> some View {
        alert(change.wrappedValue?.title ?? "", isPresented: Binding(
            get: { change.wrappedValue != nil }, set: { if !$0 { change.wrappedValue = nil } }
        ), presenting: change.wrappedValue) { item in
            Button(item.action) { session.change(item.field, to: item.value, on: item.link, confirmed: true) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.field == .lights ? "Confirm this switch once. Check your lights before riding." :
                    "Check your lights before riding.")
        }
        .clearsWithLink(change, session: session)
    }

    func confirmsUnlock(_ link: Binding<UUID?>, session: BoardSession) -> some View {
        alert("Unlock controls?", isPresented: Binding(
            get: { link.wrappedValue != nil }, set: { if !$0 { link.wrappedValue = nil } }
        ), presenting: link.wrappedValue) { id in
            Button("Unlock") { session.unlockControls(on: id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Coastal reconnects once to check your board.")
        }
        .clearsWithLink(link, session: session)
    }

    /// A choice made on one link, or before leaving the app, never carries over.
    func clearsWithLink<Value>(_ value: Binding<Value?>, session: BoardSession) -> some View {
        modifier(ClearsWithLink(value: value, session: session))
    }
}

private struct ClearsWithLink<Value>: ViewModifier {
    @Binding var value: Value?
    let session: BoardSession
    @Environment(\.scenePhase) private var scene

    func body(content: Content) -> some View {
        content.onChange(of: session.linkID) { value = nil }
            .onChange(of: scene) { _, phase in if phase != .active { value = nil } }
    }
}

struct BeamsView: View {
    let session: BoardSession
    @State private var level: Double?
    @ScaledMetric(relativeTo: .body) private var presetWidth: CGFloat = 60
    @State private var change: LightChange?
    @State private var unlock: UUID?
    private var board: Snapshot { session.board }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { clock in
            let lock = session.controlLock(for: .lights, at: max(clock.date, Date.now))
            Form {
                #if DEBUG && COASTAL_BOARD_TEST
                Text("Test build").foregroundStyle(Color.caution)
                #endif
                if !session.connected && !session.unlocking {
                    ContentUnavailableView("Beams unavailable", systemImage: "headlight.low.beam",
                                           description: Text("Connect your board to use Beams."))
                } else if session.connected && !session.discovered.contains(.lights) {
                    ContentUnavailableView("No Beams found", systemImage: "headlight.low.beam")
                } else {
                    if lock == .unlock || session.unlocking {
                        Button(session.unlocking ? "Connecting…" : "Unlock") { unlock = session.linkID }.disabled(session.unlocking)
                    }
                    controls(lock, at: max(clock.date, Date.now))
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.road)
        }
        .clearsWithLink($level, session: session)
        .confirmsLights($change, session: session)
        .confirmsUnlock($unlock, session: session)
        .onAppear { session.controlScreen = true; session.lightingScreen = true }
        .onDisappear { session.controlScreen = false; session.lightingScreen = false }
        .interactiveDismissDisabled(session.pending != nil)
        .navigationTitle("Beams").navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func controls(_ lock: ControlLock?, at now: Date) -> some View {
        Section {
            if lock == .untested(.lights) {
                LabeledContent("Beams", value: board.display(.lights))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Beams")
                    .accessibilityValue(board.display(.lights))
                    .accessibilityIdentifier("beamsReading")
            } else { toggle(.lights, at: now) }
            if session.discovered.contains(.brightness) {
                if lock == .untested(.lights) || session.controlLock(for: .brightness, at: now) == .untested(.brightness) {
                    LabeledContent("Brightness", value: board.display(.brightness))
                    if lock != .untested(.lights) { Text(ControlLock.untested(.brightness).text).font(.caption) }
                } else { brightness(at: now) }
            }
            toggle(.startup, at: now)
            toggle(.pattern, at: now)
        } footer: {
            if session.pending != nil { Text("Updating…") }
            else if lock == .untested(.lights) || lock == .charging { Text(lock?.text ?? "") }
            else if let notice = session.notice { Text(notice) }
            else if let lock, lock != .unlock { Text(lock.text) }
            else { Text("Check your lights before riding.") }
        }
        .listRowBackground(Color.surface)
        .disabled((lock != nil && lock != .untested(.lights)) || session.pending != nil)
    }

    private func send(_ field: Field, _ value: Int) { change = session.lightTap(field, to: value) }

    /// A setting this board offers but Coastal can't change, said on its own row.
    private func fixed(_ field: Field, at now: Date) -> Bool { session.controlLock(for: field, at: now) == .unavailable }

    @ViewBuilder private func brightness(at now: Date) -> some View {
        let reading = board.byte(.brightness)
        // Above 100 isn't a percentage. Show the raw value instead of pretending it's full brightness.
        let known = reading.map { $0 <= 100 } ?? false
        let shown = level.map { "\(Int($0))%" } ?? board.display(.brightness)
        let value = level ?? Double(min(100, max(10, reading ?? 10)))
        LabeledContent("Brightness", value: shown)
            .accessibilityValue(reading == nil ? "Unknown" : shown)
        if known {
            // The switch turns the lights off. The slider can't leave the headlight dark.
            Slider(value: Binding(get: { value }, set: { level = $0 }), in: 10...100, step: 5) { editing in
                if !editing, let level { send(.brightness, Int(level)); self.level = nil }
            }
            .accessibilityLabel("Brightness").accessibilityValue("\(Int(value))%")
            // VoiceOver's adjust gesture may never end an edit, so each swipe sends one step.
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 10 : (direction == .decrement ? -10 : 0)
                guard step != 0 else { return }
                level = nil
                send(.brightness, min(100, max(10, Int(value) + step)))
            }
            .disabled(fixed(.brightness, at: now))
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: presetWidth), spacing: 8)], spacing: 8) {
            ForEach([25, 50, 75, 100], id: \.self) { percent in
                Button {
                    level = nil
                    send(.brightness, percent)
                } label: {
                    Text("\(percent)%").font(.body.weight(.medium)).monospacedDigit()
                        // iOS draws this half-height sheet at 96%, so 46 is what leaves 44 on the screen.
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Set brightness to \(percent) percent")
            }
        }
        .disabled(reading == nil || fixed(.brightness, at: now))
        note(.brightness, at: now)
    }

    @ViewBuilder private func toggle(_ field: Field, at now: Date) -> some View {
        if session.discovered.contains(field) {
            if field != .lights, session.controlLock(for: .lights, at: now) == .untested(.lights) || session.controlLock(for: field, at: now) == .untested(field) {
                LabeledContent(field.label, value: board.display(field))
                if session.controlLock(for: .lights, at: now) != .untested(.lights) {
                    Text(ControlLock.untested(field).text).font(.caption)
                }
            } else if board.byte(field) == nil {
                // Unknown is not off. Coastal reads it when this sheet opens.
                LabeledContent(field.label, value: "—")
                    .accessibilityValue("Unknown")
            } else if let byte = board.byte(field), !field.toggleShows(byte) {
                // A value the toggle can't show, such as blink pattern 2, appears as the board reports it.
                LabeledContent(field.label, value: board.display(field))
                    .accessibilityValue(board.display(field))
            } else {
                let toggle = Toggle(isOn: Binding(get: { board.byte(field) == 1 }, set: { send(field, $0 ? 1 : 0) })) {
                    HStack {
                        Text(field.label)
                        if board.byte(field) == 2 { Text("Automatic").foregroundStyle(.secondary) }
                    }
                }
                .accessibilityLabel(field.label)
                .disabled(fixed(field, at: now))
                // A light set to automatic reads as off; say what it really is.
                if board.byte(field) == 2 { toggle.accessibilityValue("Automatic") } else { toggle }
            }
            note(field, at: now)
        }
    }

    @ViewBuilder private func note(_ field: Field, at now: Date) -> some View {
        if fixed(field, at: now) {
            if board.byte(field) != nil, board.byte(.lights) != nil, !board.permits(field, [0]) {
                Text(BeamsBlocker.unknownValue(field).notice).font(.caption).foregroundStyle(.secondary)
            } else { Text("Can’t be changed on this board").font(.caption).foregroundStyle(.secondary) }
        } else if session.access[field]?.readable == false {
            Text("Can’t be read on this board").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// How far now, how far on a full charge, the reserve the rider keeps, and how sure Coastal is.
struct BatteryView: View {
    @Bindable var session: BoardSession
    private var p: Preferences { session.prefs }

    static let leftTitle = "Left now"
    static let fullTitle = "Full charge to empty"
    static let learnedTitle = "Learned from"
    /// The number at the top is miles to the reserve, not to empty.
    static let reserveNote = "Range left stops at your reserve."

    /// "Likely 3.6 to 5.1 mi", the range eight trips in ten should fall in. Nil once the reserve is reached.
    static func band(_ estimate: RangeEstimate, prefs: Preferences) -> String? {
        guard estimate.miles > 0 else { return nil }
        return "Likely \(prefs.number(estimate.low)) to \(prefs.number(estimate.high)) \(prefs.unit)"
    }

    /// "≈9.8 mi", or "Up to 14.0 mi" while the figure is still a new pack's.
    static func full(_ estimate: RangeEstimate, prefs: Preferences) -> String {
        (estimate.starting ? "Up to " : "≈") + "\(prefs.number(estimate.full)) \(prefs.unit)"
    }

    /// "4 rides, 11 trips · Precise", or "No rides yet" before any ride or trip counts.
    static func calibration(_ estimate: RangeEstimate) -> String {
        let counts = [(estimate.rides, "ride"), (estimate.trips, "trip")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
        return counts.isEmpty ? "No rides yet" : counts.joined(separator: ", ") + " · " + estimate.confidence.rawValue
    }

    /// The same word as "below reserve" on the Plan.
    static func reserveTitle(_ reserve: Int) -> String { "Reserve, \(reserve)%" }

    private var missing: String {
        if p.shownModel == nil { return "Connect or choose a model to see range." }
        return session.connected ? "Range unavailable" : "Connect your board to see range."
    }

    var body: some View {
        let shown = session.shownRange
        let charging = session.board.isCharging == true ? ", charging" : ""
        Form {
            if session.board.needsRecallCheck { Section { BatteryRecall() } }
            Section {
                if let shown {
                    LeadFigure(title: shown.live ? Self.leftTitle : "Left at last reading",
                               amount: "≈" + p.number(shown.estimate.shown), unit: p.unit, note: Self.band(shown.estimate, prefs: p))
                } else {
                    Text(missing).foregroundStyle(Color.quiet).listRowBackground(Color.clear)
                }
            }
            Section {
                LabeledContent("Battery", value: session.board.display(.battery) + charging)
                if let estimate = shown?.estimate {
                    let full = Self.full(estimate, prefs: p)
                    LabeledContent(Self.fullTitle) { Text(full).accessibilityLabel(full.spokenFigure) }
                }
                StepperRow(value: $session.prefs.reserve, bounds: 0...50, step: 5) {
                    LabeledContent("Reserve", value: "\(p.reserve)%")
                        .accessibilityElement(children: .ignore).accessibilityLabel(Self.reserveTitle(p.reserve))
                }
            } footer: { Text(Self.reserveNote) }
            if p.shownModel != nil {
                Section {
                    NavigationLink { RangeDetails(session: session) } label: {
                        LabeledContent(Self.learnedTitle, value: shown.map { Self.calibration($0.estimate) } ?? "")
                    }.accessibilityIdentifier("rangeDetails")
                    NavigationLink { BatteryHealthView(session: session) } label: {
                        LabeledContent(BatteryHealthView.title, value: BatteryHealthView.figure(session.rangeModel.wear?.health))
                    }.accessibilityIdentifier("batteryHealth")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.road)
        .navigationTitle("Battery & range").navigationBarTitleDisplayMode(.inline)
    }
}

/// Where the estimate comes from. One tap below Battery & range, for riders who want to check it.
struct RangeDetails: View {
    @Bindable var session: BoardSession
    private var p: Preferences { session.prefs }

    /// The board doesn't report range. This is the original Boosted app's formula, at this charge and reserve.
    static let ratedTitle = "Boosted’s figure for this charge"

    static func rated(_ miles: Double, prefs: Preferences) -> String { "\(ratedTitle) \(prefs.number(miles)) \(prefs.unit)" }

    /// The range Coastal's own fit has kept, not a pack health reading: Coastal can't read the cells.
    static let keptTitle = "Range kept"

    /// "97% of first month". Nil until the model has a month of history to compare with.
    static func health(_ model: RangeModel) -> String? {
        model.health.map { "\(Int(($0 * 100).rounded()))% of first month" }
    }

    /// The full-charge range Coastal starts from: "≈12.5 mi in Expert", or the rider's own "11 mi in Pro".
    static func startingRange(_ miles: String, unit: String, mode: String, automatic: Bool) -> String {
        (automatic ? "≈" : "") + "\(miles) \(unit) in \(mode)"
    }

    var body: some View {
        let estimate = session.shownRange?.estimate
        let health = Self.health(session.rangeModel)
        Form {
            if estimate?.ratedLeft != nil || estimate?.learned != nil || health != nil {
                Section {
                    if let rated = estimate?.ratedLeft {
                        LabeledContent(Self.ratedTitle, value: "\(p.number(rated)) \(p.unit)").accessibilityLabel(Self.rated(rated, prefs: p))
                    }
                    if let learned = estimate?.learned {
                        LabeledContent("Last learned", value: learned.formatted(.relative(presentation: .named)))
                    }
                    if let health { LabeledContent(Self.keptTitle, value: health) }
                }
            }
            if session.rangeModel.learned == nil {
                Section { startingRange } footer: { Text("Used until Coastal learns from your rides.") }
            }
            connection
            trend
        }
        .scrollContentBackground(.hidden)
        .background(Color.road)
        .navigationTitle("Range estimate").navigationBarTitleDisplayMode(.inline)
    }

    /// A full-charge range the owner sets by hand, kept with the mode it describes. Automatic shows what the model uses.
    @ViewBuilder private var startingRange: some View {
        if let chosen = p.chosenRange {
            StepperRow(value: Binding(get: { chosen.miles }, set: { session.prefs.choose(ChosenRange(miles: $0, mode: chosen.mode)) }),
                       bounds: Preferences.chosenMiles, step: 0.5) {
                startingLabel(Self.startingRange(p.number(chosen.miles), unit: p.unit, mode: Snapshot.modes[chosen.mode], automatic: false))
            }
            Button("Reset to automatic") { session.prefs.choose(nil) }
        } else {
            // Mild weather and inside the stepper's own range, so a first tap never bakes in the season or saves a
            // value the garage check rejects.
            let automatic = session.automaticRange
            StepperRow(value: Binding(get: { (automatic.miles * 2).rounded() / 2 },
                                      set: { session.prefs.choose(ChosenRange(miles: $0, mode: automatic.mode)) }),
                       bounds: Preferences.chosenMiles, step: 0.5) {
                startingLabel(Self.startingRange(p.number(automatic.miles), unit: p.unit, mode: Snapshot.modes[automatic.mode], automatic: true))
            }
        }
    }

    /// Stacked, so the value never wraps beside the stepper.
    private func startingLabel(_ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Starting range")
            Text(value).font(.subheadline).foregroundStyle(Color.quiet)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Starting range, " + value.spokenFigure)
    }

    @ViewBuilder private var connection: some View {
        if let first = session.chargeHistory.points.first, let last = session.chargeHistory.points.last {
            Section("This connection") {
                let change = "\(first.percent)% → \(last.percent)%"
                LabeledContent("Charge", value: change).accessibilityValue(change.spokenFigure)
                if first.date != last.date {
                    Chart(session.chargeHistory.points) { point in
                        LineMark(x: .value("Time", point.date), y: .value("Charge", point.percent))
                            .interpolationMethod(.stepEnd).foregroundStyle(Color.charge)
                    }.frame(height: 104).chartYScale(domain: 0...100)
                }
            }
        }
    }

    @ViewBuilder private var trend: some View {
        let trend = session.rangeTrend
        if let latest = trend.last {
            Section("\(p.metric ? "Kilometers" : "Miles") per 10%") {
                LabeledContent("Latest ride", value: "\(p.number(latest.milesPerTenPercent, digits: 2)) \(p.unit)")
                Chart(trend) { ride in
                    BarMark(x: .value("Ride", ride.id.uuidString), y: .value("Distance", ride.milesPerTenPercent * p.conversion),
                            width: .ratio(0.6))
                        .foregroundStyle(Color.charge)
                        .cornerRadius(4)
                        .accessibilityLabel(ride.start.formatted(date: .abbreviated, time: .shortened))
                        .accessibilityValue("\(p.number(ride.milesPerTenPercent, digits: 2)) \(p.unit) per 10 percent")
                }
                .chartXAxis(.hidden)
                .frame(height: 108)
                if let first = trend.first, trend.count > 1 {
                    HStack {
                        Text(first.start, format: .dateTime.month().day())
                        Spacer()
                        Text(latest.start, format: .dateTime.month().day())
                    }.font(.footnote).foregroundStyle(Color.quiet)
                }
            }
        }
    }
}

struct LowBatteryAlertToggle: View {
    @Bindable var session: BoardSession
    @State private var requesting = false
    @State private var denied = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Toggle("Low-battery alert", isOn: Binding(get: { session.prefs.reserveAlerts == true }, set: { enabled in
            denied = false
            if !enabled { session.prefs.reserveAlerts = false; return }
            requesting = true
            Task {
                defer { requesting = false }
                let granted = (try? await RideReserveAlert.allow()) ?? false
                guard !session.demo else { return }
                session.prefs.reserveAlerts = granted
                denied = !granted
            }
        })).disabled(session.demo || requesting || session.active != nil)
        if denied {
            Button("Notifications are off. Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }
    }
}

/// Advanced: what the pack reports, and readings the rider took elsewhere.
struct BatteryLog: View {
    static let footer = "Coastal can’t read cell voltages. Enter them from another tool."
    @Bindable var session: BoardSession
    @State private var balance = ""
    private var reading: Int? { Int(balance).flatMap { (0...5000).contains($0) ? $0 : nil } }

    var body: some View {
        Form {
            Section {
                if session.board.needsRecallCheck { BatteryRecall() }
                LabeledContent("Pack model", value: session.board.display(.packModel))
                if let serial = session.board.packSerial {
                    LabeledContent("Pack serial", value: String(format: "%08X", serial))
                }
                LabeledContent("Pack firmware", value: session.board.display(.packFirmware))
                if let count = session.board.capacityCount { LabeledContent("Capacity (raw)", value: String(count)) }
            }
            Section {
                HStack {
                    TextField("Cell spread (mV)", text: $balance).keyboardType(.numberPad)
                    Button("Log") {
                        guard let reading else { return }
                        session.prefs.balanceNotes.insert(BalanceNote(date: .now, millivolts: reading, source: session.source), at: 0)
                        balance = ""
                    }.disabled(reading == nil || !session.connected)
                }
                ForEach(session.prefs.balanceNotes.filter { $0.source == session.source }) { item in
                    LabeledContent(item.date.formatted(date: .abbreviated, time: .shortened), value: "\(item.millivolts) mV")
                        .swipeActions(allowsFullSwipe: false) { Button("Delete", role: .destructive) { session.prefs.balanceNotes.removeAll { $0.id == item.id } } }
                }
            } footer: { Text(Self.footer) }
        }
        .scrollContentBackground(.hidden)
        .background(Color.road)
        .navigationTitle("Battery log").navigationBarTitleDisplayMode(.inline)
    }
}

extension Field {
    /// The states a Beams toggle can show: off and on, plus automatic (2) for lights and startup.
    func toggleShows(_ byte: Int) -> Bool { (0...(self == .pattern ? 1 : 2)).contains(byte) }
}
