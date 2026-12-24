import SwiftUI

struct Dashboard: View {
    @Bindable var session: BoardSession
    let plan: PlanModel
    @Binding var layoutData: Data
    private var layout: DashboardLayout { .read(layoutData) }
    @Environment(RiderAccess.self) private var access
    /// A widget link waiting to be opened. Used once, so a later link can't reopen it.
    @Binding var link: CoastalRoute?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var sheet: DashboardSheet?
    @State private var review = false
    @State private var lightChange: LightChange?
    @State private var unlock: UUID?
    /// "Rain likely within the hour." after Start ride. Never blocks the ride.
    @State private var weatherNote: RideWeatherNote?
    /// The ride Board's own Start ride began, whose weather note Board shows once.
    @State private var noteRide: UUID?
    /// The day the schedule warning was last tapped away. It comes back the next day.
    @AppStorage("scheduleWarningHidden") private var scheduleWarningHidden = ""
    private static var today: String { Date.now.localDay() }
    @State private var weatherGate = StartWeatherGate()
    /// Counts touch-and-holds on the Beams tile, for its haptic.
    @State private var beamsHolds = 0
    /// The room between the clock and the bottom bar, which a ride fills.
    @State private var visible: CGFloat = 0

    private var p: Preferences { session.prefs }
    private var board: Snapshot { session.board }
    /// Unlocking and service refreshes replace the link in place, so the dashboard stays put.
    private var parked: Bool { session.connected || session.unlocking || session.refreshingServices }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    header
                    if session.active == nil, let finished = session.finished,
                       let ride = p.rides.first(where: { $0.id == finished.id }) {
                        FinishedRideCard(session: session, finished: finished, ride: ride)
                    }
                    if let ride = session.active {
                        RecordingPanel(session: session, ride: ride) { sheet = .speed }
                    } else if parked {
                        // A fire risk comes before the charge.
                        if board.needsRecallCheck, !p.profile.recallChecked(board) {
                            BatteryRecall { session.prefs.profile.checkRecall(board) }.panel()
                        }
                        parkedPanel
                        // What the board reported, once. After that it stays in Your board.
                        if session.firstConnection, session.discoveryComplete, !session.boardChanged {
                            NavigationLink { BoardDetails(session: session) } label: { QuietLink { Text("Board details") } }
                                .accessibilityIdentifier("boardDetails")
                        }
                    } else {
                        ConnectPanel(session: session, showSetup: layout.shows(.setup), perform: perform, showGuide: { sheet = .guide })
                    }
                }
                .frame(minHeight: session.active == nil ? nil : max(0, visible - 32), alignment: .top)
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visible = $0 }
            .coversStatusBar()
            VStack(spacing: 0) {
                #if DEBUG && COASTAL_BOARD_TEST
                Text("Test build").font(.headline).foregroundStyle(Color.caution)
                #endif
                // Above Start ride, so it is never scrolled out of sight. Sheets show their own.
                if let notice = session.notice, !sheetShowsNotice {
                    Text(notice).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                        .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity)
                        .background(.ultraThinMaterial)
                        .accessibilityIdentifier("notice")
                }
                if let warning = ScheduleStatus.shared.warning, scheduleWarningHidden != Self.today {
                    Button { scheduleWarningHidden = Self.today } label: {
                        Label(warning.text, systemImage: "tram.fill").font(.footnote.weight(.medium))
                            .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 44)
                            .background(.ultraThinMaterial)
                    }
                    .accessibilityHint("Hides this until tomorrow.")
                    .accessibilityIdentifier("scheduleWarning")
                }
                if let weatherNote {
                    Label(weatherNote.text, systemImage: weatherNote.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Color.onEmber)
                        .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity)
                        .background(Color.caution)
                        .accessibilityIdentifier("weatherNote")
                }
                if session.active == nil, session.state == .live, !session.boardChanged {
                    TimelineView(.periodic(from: .now, by: 1)) { clock in
                        if p.profile.showFullBatteryWarning(board, at: max(clock.date, Date.now)) {
                            FullBatteryNotice { session.prefs.profile.fullChargeDismissed = true }
                                .id(session.linkID)
                        }
                    }
                }
                rideButton.tint(session.active == nil ? layout.accent.color : Color.ember)
            }
        }
        .background(Color.road.ignoresSafeArea())
        .buttonStyle(.plain)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $review) { BoardReview(session: session) }
        .sheet(item: $sheet) { content(of: $0).sessionAlerts(session) }
        .confirmsLights($lightChange, session: session)
        .confirmsUnlock($unlock, session: session)
        .sensoryFeedback(.success, trigger: session.confirmations)
        .onChange(of: link, initial: true) { _, route in
            guard let route else { return }
            link = nil
            review = false
            sheet = route == .beams && session.connected ? .beams : nil
        }
        .onChange(of: session.spokenStatus) { _, status in
            // The notice after a first connection already starts with it, and a second announcement would cut that off.
            guard let status, session.notice?.hasPrefix(status) != true else { return }
            AccessibilityNotification.Announcement(status).post()
        }
        .onChange(of: session.active?.id) { before, after in
            if let change = FinishedRide.announcement(from: before, to: after, started: session.active?.start) {
                AccessibilityNotification.Announcement(FinishedRide.queued(change)).post()
            }
            if session.active != nil, sheet == .edit { sheet = nil }
            startLanded()
        }
        .onChange(of: session.awaitingMileage) { startLanded() }
        .onChange(of: session.startNote) { showStartNote() }
        .task(id: weatherNote) {
            guard weatherNote != nil else { return }
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            weatherNote = nil
        }
        // A sheet that shows the notice keeps it until the sheet closes.
        .task(id: NoticeTimer(notice: session.notice, held: sheetShowsNotice)) {
            guard session.notice != nil, !sheetShowsNotice else { return }
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            session.notice = nil
        }
    }

    @ViewBuilder private func content(of sheet: DashboardSheet) -> some View {
        switch sheet {
        case .edit: DashboardEditor(session: session, data: $layoutData)
        case .speed: LiveSpeed(session: session)
        case .guide: PairingGuide(guide: session.pairingSteps) {
            self.sheet = nil
            session.scan()
        }
        case .beams: ControlSheet { BeamsView(session: session) }
        case .modes: ControlSheet { RideModes(session: session) }
        }
    }

    private var sheetShowsNotice: Bool { sheet == .beams || sheet == .modes }

    /// Remembers the ride Board's Start ride began. The session looks up every ride's weather itself.
    private func startLanded() {
        if let ride = weatherGate.update(ride: session.active?.id, awaiting: session.awaitingMileage) {
            noteRide = ride
            showStartNote()
        }
    }

    /// The session's note for the ride Board started, once, while that ride is still the one recording.
    private func showStartNote() {
        guard let start = session.startNote, start.ride == noteRide, session.active?.id == start.ride else { return }
        noteRide = nil
        weatherNote = start.note
        Task {
            // After the ride's own announcement, so VoiceOver doesn't cut one off.
            try? await Task.sleep(for: .seconds(1.5))
            guard session.active?.id == start.ride, weatherNote == start.note else { return }
            AccessibilityNotification.Announcement(start.note.text).post()
        }
    }

    private func perform(_ action: BoardStatus.Action) {
        switch action {
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .findBoard: session.scan()
        case .cancel: session.cancelConnection()
        case .connect: session.connect()
        case .pairAgain: sheet = .guide
        case .review: review = true
        case .refresh: session.refreshReadings()
        }
    }

    private var header: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            NavigationLink { WheelSettings(session: session) } label: {
                boardTitle.multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }.accessibilityIdentifier("boardTitle")
            if session.active == nil {
                Button { sheet = .edit } label: { Text("Edit").tapArea() }
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.quiet).accessibilityIdentifier("editBoard")
            }
            if session.connected && session.active == nil {
                Menu {
                    Button(session.demo ? "Leave demo" : "Disconnect") { session.disconnect() }
                } label: {
                    HStack(spacing: 7) {
                        Circle().fill(session.demo || session.limited ? Color.caution : Color.charge).frame(width: 7, height: 7)
                        Text(session.demo ? "Demo" : (session.limited ? "No battery reading" : "Connected")).font(.caption.bold())
                        Image(systemName: "chevron.down").font(.caption2.bold())
                    }
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .background(Color.raised, in: Capsule())
                }
            }
        }
    }

    /// On one line when a slightly smaller size allows it. A long name still wraps.
    @ViewBuilder private var boardTitle: some View {
        let name = Text(session.boardName)
        if typeSize.isAccessibilitySize {
            name.font(.system(.title, design: .rounded, weight: .bold))
        } else {
            ViewThatFits(in: .horizontal) {
                name.font(.system(.title, design: .rounded, weight: .bold)).lineLimit(1)
                name.font(.system(.title2, design: .rounded, weight: .bold)).lineLimit(1)
                name.font(.system(.title2, design: .rounded, weight: .bold))
            }
        }
    }

    @ViewBuilder private var rideButton: some View {
        if session.active != nil || parked {
            let recording = session.active != nil
            let permitted = recording || session.demo || access.permits(.recording)
            let charging = permitted && !recording && session.chargingNow
            let unavailable = !recording && (!session.connected || session.limited || charging)
            let title = recording ? "Finish ride" : (charging ? "Unplug to start a ride" : "Start ride")
            Button {
                guard permitted else { access.reviewing = true; return }
                session.requestBoundary(recording ? .finish : .start)
                if !recording { weatherGate.requested(); startLanded() }
            } label: {
                Label(session.awaitingMileage ? (recording ? "Finishing…" : "Starting…") : title,
                      systemImage: recording ? "stop.fill" : "play.fill").primaryAction()
            }
            .disabled(session.awaitingMileage || unavailable)
            .opacity(unavailable ? 0.55 : 1)
            .padding(.horizontal, 20).padding(.vertical, 10).background(.ultraThinMaterial)
            .buttonStyle(.plain)
            .sensoryFeedback(.start, trigger: recording) { old, new in !old && new }
            .sensoryFeedback(.stop, trigger: recording) { old, new in old && !new }
        }
    }

    // MARK: Parked

    @ViewBuilder private var parkedPanel: some View {
        if session.status.action != nil, session.connected {
            StatusCard(status: session.status, perform: perform)
        }
        let rows = layout.rows(beams: !session.connected || session.discovered.contains(.lights))
        let setupUnderBoard = rows.first == [.setup]
        BoardHero(showSetup: setupUnderBoard, session: session)
        NavigationLink { BatteryView(session: session) } label: {
            ChargePanel(session: session)
        }
        .accessibilityIdentifier("openRange")
        ForEach(Array(rows.dropFirst(setupUnderBoard ? 1 : 0)), id: \.self) { row in
            if row.contains(.mode) || row.contains(.lights) {
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    let tiles = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                    tiles {
                        ForEach(row, id: \.self) { card in
                            if card == .mode { modeTile() }
                            else { lightsTile(at: max(clock.date, Date.now)) }
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }
            } else if row.contains(.trip) || row.contains(.odometer) {
                DashboardMileage(session: session, cards: row)
            } else if let card = row.first {
                DashboardDetail(session: session, model: plan, card: card)
            }
        }
    }

    private func modeTile() -> some View {
        let name = board.modeName ?? "—"
        let place = board.selection.flatMap { board.modeValues.firstIndex(of: $0) }.map { "\($0 + 1) of \(board.modeValues.count)" }
        return Button { sheet = .modes } label: {
            tile("Ride mode", value: name, busy: session.pending == .mode || session.unlocking)
                .frame(maxHeight: .infinity, alignment: .top).panel()
        }
        .accessibilityLabel("Ride mode, " + [name.spokenFigure, place].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("rideMode")
    }

    private func lightsTile(at now: Date) -> some View {
        let lock = session.controlLock(for: .lights, at: now)
        let busy = session.pending?.beams == true
        let on = board.byte(.lights) == 1
        let value = board.values[.lights] == nil ? "—" : board.display(.lights)
        let ready = session.pending == nil && !session.unlocking
        return HStack(alignment: .top, spacing: 0) {
            tile("Beams", value: value, note: busy || session.unlocking ? nil : lock.flatMap(tileNote), busy: busy || session.unlocking)
                .contentShape(Rectangle())
            // Tap turns Beams on or off. Touch and hold opens every setting, like the settings button beside it.
            .onTapGesture { if ready { tapLights(lock) } }
            .onLongPressGesture(minimumDuration: 0.5) { openBeamsSettings() }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(lock == .untested(.lights) ? .isButton : [.isButton, .isToggle])
            .accessibilityLabel("Beams")
            .accessibilityValue(busy ? "Updating" : value.spokenFigure)
            .accessibilityHint(lock.flatMap(tileNote) ?? "")
            .accessibilityAction { if ready { tapLights(lock) } }
            .accessibilityActions {
                if lock == nil && ready {
                    Button(on ? "Turn Beams off" : "Turn Beams on") { tapLights(lock) }
                }
            }
            .accessibilityAction(named: "Beams settings") { sheet = .beams }
            .accessibilityIdentifier("beamsToggle")
            Button { sheet = .beams } label: {
                Image(systemName: "sun.max").frame(width: 44, height: 44).background(Color.raised, in: Circle())
            }
            .accessibilityLabel("Beams settings")
            .accessibilityIdentifier("beamsSettings")
        }
        .frame(maxHeight: .infinity, alignment: .top).panel()
        .sensoryFeedback(.impact(weight: .medium), trigger: beamsHolds)
    }

    private func openBeamsSettings() {
        beamsHolds += 1
        sheet = .beams
    }

    /// Short checks between readings aren't worth a label that flickers.
    private func tileNote(_ lock: ControlLock) -> String? { lock == .checking || lock == .offline ? nil : lock.text }

    private func tapLights(_ lock: ControlLock?) {
        switch lock {
        case nil: lightChange = session.lightTap(.lights, to: board.byte(.lights) == 1 ? 0 : 1)
        case .unlock: unlock = session.linkID
        case .untested: sheet = .beams
        case .checking: session.notice = "Checking the board. Try again in a moment."
        case .some(let lock): session.notice = lock.text
        }
    }

    /// A control's name and what it is set to. The note appears only when the rider can't use it yet.
    private func tile(_ title: String, value: String, note: String? = nil, busy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(Color.quiet)
            HStack(spacing: 8) {
                Text(value).font(.system(.title3, design: .rounded, weight: .semibold))
                if busy { ProgressView().controlSize(.small) }
            }
            if let note {
                Text(note).font(.footnote).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct NoticeTimer: Equatable {
    let notice: String?
    let held: Bool
}

enum DashboardSheet: String, Identifiable {
    case speed, guide, beams, modes, edit
    var id: String { rawValue }
}

private struct ControlSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            content.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationBackground(Color.road)
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}

private struct BoardHero: View {
    let showSetup: Bool
    let session: BoardSession
    @Environment(\.dynamicTypeSize) private var typeSize
    private var p: Preferences { session.prefs }

    var body: some View {
        NavigationLink { WheelSettings(session: session) } label: {
            VStack(spacing: 0) {
                BoardArtwork(setup: p.setup, underside: p.profile.underneath,
                             look: p.profile.look, color: p.activeSetup?.color ?? .charcoal)
                    .frame(height: typeSize.isAccessibilitySize ? 144 : 200)
                    .background(Ellipse().fill(Color.ink.opacity(0.09)).blur(radius: 36))
                if showSetup {
                    HStack(spacing: 8) {
                        Text(p.setupTitle).font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.foregroundStyle(Color.quiet).frame(minHeight: 44)
                }
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .accessibilityLabel(showSetup ? p.setupTitle : session.boardName)
        .accessibilityValue(p.profile.underneath ? "Underside" : "Top")
        .accessibilityHint("Opens your board and wheel settings.")
        .accessibilityIdentifier("boardArtwork")
    }
}

struct ChargePanel: View {
    let session: BoardSession
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 62
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func spoken(percent: Int?, charging: Bool, full: String?) -> String {
        [percent.map { "\($0) percent" } ?? "Unavailable", charging ? ["charging", full.map { "full in \($0)" }].compactMap { $0 }.joined(separator: ", ") : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        let p = session.prefs
        let percent = session.board.byte(.battery)
        let charging = session.board.isCharging == true
        let miles = session.rangeEstimate?.miles
        let estimate = miles.map { "≈\(p.number($0)) \(p.unit) left" } ?? "Range unavailable"
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        // The bar already marks the reserve, so words say it only once the charge is in it.
        let inReserve = percent.map { p.reserve > 0 && $0 <= p.reserve } ?? false
        VStack(alignment: .leading, spacing: 8) {
            layout {
                if let percent {
                    Text("\(percent)%")
                        .font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                } else {
                    Text("No reading").font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(Color.quiet)
                }
                Spacer(minLength: 0)
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                    HStack(spacing: 8) {
                        if percent != nil {
                            Text(estimate).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                        }
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.quiet)
                    }
                    if charging {
                        Text(session.fullIn.map { "Full in \($0)" } ?? "Charging").foregroundStyle(Color.charge)
                    } else if inReserve {
                        Text("In your \(p.reserve)% reserve").foregroundStyle(Color.caution)
                    }
                }.font(.subheadline.weight(.medium))
            }
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.raised)
                    Capsule().fill((percent ?? 100) <= p.reserve ? Color.caution : Color.charge)
                        .frame(width: space.size.width * CGFloat(percent ?? 0) / 100)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: percent)
                    Capsule().fill(Color.ink).frame(width: 3, height: 16)
                        .overlay(Capsule().stroke(Color.road, lineWidth: 1))
                        .offset(x: (space.size.width - 3) * CGFloat(p.reserve) / 100)
                }.frame(height: 8)
            }.frame(height: 8)
            if charging { Text("Charge the remote too.").font(.subheadline).foregroundStyle(Color.quiet) }
        }
        .padding(.bottom, 12).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery and Range")
        .accessibilityValue(Self.spoken(percent: percent, charging: charging, full: session.fullIn)
            + ", " + estimate.spokenFigure + ", \(p.reserve) percent reserve" + (charging ? ". Charge the remote too." : ""))
    }
}

struct LiveMode: View {
    let name: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(name ?? "Mode unavailable")
            .font(.headline)
            .id(name)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: name)
            .accessibilityIdentifier("liveMode")
            .onChange(of: name) { before, after in
                if let message = Self.announcement(from: before, to: after) {
                    AccessibilityNotification.Announcement(message).post()
                }
            }
    }

    static func announcement(from before: String?, to after: String?) -> String? {
        guard let before, let after, before != after else { return nil }
        return "Ride mode, " + after
    }
}

/// Speed is the hero. Everything that can't be used while riding is gone.
private struct RecordingPanel: View {
    let session: BoardSession
    let ride: Ride
    let openSpeed: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 132

    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        let p = session.prefs
        VStack(spacing: 24) {
            // At accessibility sizes the speed comes first, or the smallest phone hides it under Finish ride.
            if !large { state }
            if session.rideGap != nil {
                Label(BoardSession.gapNotice, systemImage: "antenna.radiowaves.left.and.right")
                    .font(.subheadline).foregroundStyle(Color.caution).accessibilityIdentifier("rideGap")
            }
            if let reserve = session.reserveWarning {
                Label("Battery at \(reserve)%.", systemImage: "battery.25percent")
                    .font(.headline).foregroundStyle(Color.onEmber)
                    .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.caution, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityIdentifier("reserveBanner")
            }
            if !large { Spacer(minLength: 0) }
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                let speed = session.correctedSpeed(at: max(clock.date, Date.now))
                Button(action: openSpeed) {
                    VStack(spacing: 0) {
                        Text(p.number(speed)).font(.system(size: min(size, 160), weight: .heavy, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                        Text(p.speedUnit).font(.title2.weight(.medium)).foregroundStyle(Color.quiet)
                    }.frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .accessibilityIdentifier("liveSpeed")
                .accessibilityLabel("Speed")
                .accessibilityValue(speed == nil ? "Unavailable" : p.number(speed) + " " + p.speedUnit)
                .accessibilityAddTraits(.updatesFrequently)
            }
            if !large { Spacer(minLength: 0) }
            figures
            if large { state }
        }
        .padding(.top, 8)
        .sensoryFeedback(.warning, trigger: session.reserveWarning) { _, new in new != nil }
        .onChange(of: session.reserveWarning) { _, reserve in
            if let reserve { AccessibilityNotification.Announcement("Battery at \(reserve) percent").post() }
        }
    }

    /// Distance, charge and GPS speed, large enough to read at arm's length.
    private var figures: some View {
        let p = session.prefs
        let charge = session.board.byte(.battery)
        let layout = large ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return layout {
            RideFigure(title: "Distance", amount: p.number(ride.miles, digits: 2), unit: p.unit)
            RideFigure(title: charge == nil ? "Last battery" : "Battery", amount: String(charge ?? ride.remaining), unit: "%")
            if session.gps.tracking {
                TimelineView(.periodic(from: .now, by: 1)) { clock in
                    RideFigure(title: "GPS", amount: p.number(session.gps.liveSpeed(at: max(clock.date, Date.now))?.mph), unit: p.speedUnit)
                }
            }
        }
    }

    /// Ride time and mode.
    private var state: some View {
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())
        return layout {
            Label { Text(ride.start, style: .timer).monospacedDigit() } icon: { Image(systemName: "record.circle").foregroundStyle(Color.ember) }
                .accessibilityElement(children: .combine).accessibilityLabel("Ride time")
                .accessibilityValue(Text(ride.start, style: .timer)).accessibilityAddTraits(.updatesFrequently)
                .frame(maxWidth: .infinity, alignment: .leading)
            LiveMode(name: session.rideGap == nil ? session.board.modeName : nil)
        }.font(.headline)
    }
}

/// A number under the speed.
private struct RideFigure: View {
    let title: String
    let amount: String
    let unit: String

    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(Color.quiet)
            HStack(alignment: .firstTextBaseline, spacing: unit == "%" ? 1 : 4) {
                Text(amount).font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                Text(unit).font(.headline).foregroundStyle(Color.quiet)
            }.lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(amount == "—" ? "Unavailable" : amount + (unit == "%" ? " percent" : " " + unit))
    }
}

/// Status, one line and one action. Used wherever the board needs the rider.
struct StatusCard: View {
    let status: BoardStatus
    let perform: (BoardStatus.Action) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.caution).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if let title = status.title { Text(title).font(.headline) }
                if let line = status.line { Text(line).font(.subheadline).foregroundStyle(Color.quiet) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let action = status.action {
                Button { perform(action) } label: { Text(status.actionTitle ?? action.title).tapArea() }
                    .font(.headline).foregroundStyle(.tint)
            }
        }.panel()
    }
}

private struct ConnectPanel: View {
    let session: BoardSession
    let showSetup: Bool
    let perform: (BoardStatus.Action) -> Void
    let showGuide: () -> Void
    private var status: BoardStatus { session.status }

    private var working: Bool {
        switch status {
        case .searching, .pairingPrompt, .connecting, .looking: true
        default: false
        }
    }

    var body: some View {
        VStack(spacing: 22) {
            BoardHero(showSetup: showSetup, session: session)
            VStack(spacing: 8) {
                if let title = status.title {
                    // One long word shrinks at the largest text instead of splitting.
                    Text(title).font(.system(.title, design: .rounded, weight: .bold))
                        .lineLimit(title.contains(" ") ? nil : 1).minimumScaleFactor(0.6)
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("statusTitle")
                }
                if let line = status.line, session.unsupportedBoards.isEmpty || status != .notFound {
                    Text(line).font(.body).foregroundStyle(Color.quiet)
                }
                ForEach(session.unsupportedBoards, id: \.self) { message in
                    Text(message).foregroundStyle(Color.quiet)
                }
                if session.longWait {
                    Text("Close other board apps and disconnect the board from other phones.")
                        .font(.subheadline).foregroundStyle(Color.quiet)
                }
                if status == .newRider {
                    Text("Turn on your board and keep it close.").foregroundStyle(Color.quiet)
                }
                if working { ProgressView().tint(.ember).padding(.top, 6) }
            }.multilineTextAlignment(.center)
            if session.savedID != nil, session.nearby.isEmpty, let last = session.lastReading {
                VStack(spacing: 2) {
                    Text("\(last.battery)%").font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                    Text(last.date, format: .relative(presentation: .named)).font(.subheadline)
                }
                .foregroundStyle(Color.quiet)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Last battery reading")
                .accessibilityValue("\(last.battery) percent, " + last.date.formatted(.relative(presentation: .named)))
                .accessibilityIdentifier("lastReading")
                if let away = session.shownRange, !away.live {
                    let left = "≈\(session.prefs.number(away.estimate.miles)) \(session.prefs.unit) left at last reading"
                    Text(left).accessibilityLabel(left.spokenFigure)
                        .foregroundStyle(Color.quiet).accessibilityIdentifier("offlineRange")
                }
            }
            if !session.nearby.isEmpty { boards }
            actions
        }
    }

    private var boards: some View {
        VStack(spacing: 12) {
            ForEach(session.nearby) { item in
                let twins = session.nearby.filter { $0.name == item.name }.count > 1
                let name = twins ? "\(item.name) · \(item.id.uuidString.suffix(4))" : item.name
                let hints = session.candidateHints(item).joined(separator: " · ")
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name).font(.headline).fixedSize(horizontal: false, vertical: true)
                        if !hints.isEmpty { Text(hints).font(.subheadline).foregroundStyle(Color.quiet) }
                    }
                    Spacer()
                    Button { session.pair(item.id) } label: {
                        Text("Connect").font(.headline).foregroundStyle(BoardAccent.foreground).padding(.horizontal, 18).frame(minHeight: 44)
                            .background(.tint, in: Capsule())
                    }
                    .accessibilityLabel("Connect to \(name)")
                    .accessibilityHint(hints)
                    .accessibilityIdentifier("connectBoard")
                }.panel()
            }
            Text("Not sure? Move away from other boards and scan again.")
                .font(.subheadline).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            if let action = status.action {
                if action == .cancel {
                    secondary("Cancel") { perform(.cancel) }
                } else {
                    Button { perform(action) } label: { Text(status.actionTitle ?? action.title).primaryAction() }
                }
            }
            if case .looking = status { secondary("Scan") { session.scan() } }
            if status == .searching || status == .choosing { secondary("Scan again") { session.scan() } }
            switch status {
            case .newRider, .searching, .looking, .notFound, .noReply, .unsupported: secondary("How to pair", color: .ember, showGuide)
            default: EmptyView()
            }
            if session.savedID == nil, !working { secondary("Try the demo") { session.preview() } }
        }
    }

    private func secondary(_ title: String, color: Color = .quiet, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).foregroundStyle(color).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
        }
    }
}
