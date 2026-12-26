import SwiftUI

@main
struct CoastalApp: App {
    // Do not open the garage, start a Watch session or write caches before the first age check.
    // A confirmed rider still gets background Watch launches, which have no active scene.
    @State private var state: CoastalState? = initialState()
    @State private var resetSender: WatchSender?

    private static func initialState() -> CoastalState? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if !Set(args).isDisjoint(with: ["-first-run", "-skip-first-run", "-demo", "-demo-model", "-plan"]) {
            return CoastalState()
        }
        #endif
        if #available(iOS 26.2, *), !UserDefaults.standard.bool(forKey: RiderAccess.adultKey) { return nil }
        return CoastalState()
    }

    var body: some Scene {
        WindowGroup {
            if let current = state {
                CoastalRoot(state: current) {
                    state = Self.initialState()
                    if state == nil, current.access.erasing {
                        // Erasure may return to the age check. Queue the reset even if setup never resumes.
                        let sender = WatchSender()
                        resetSender = sender
                        sender.start()
                    }
                }.id(ObjectIdentifier(current)).solidTitle()
            } else if #available(iOS 26.2, *) {
                AgeCheckView {
                    resetSender = nil
                    let checked = CoastalState()
                    checked.access.ageChecked()
                    state = checked
                }
            }
        }
    }
}

/// Replace the whole graph after erasure so a cached screen or a pending trip cannot restore deleted data.
@MainActor
final class CoastalState {
    let session: BoardSession
    let watch: WatchSender
    let trips: TripSession
    let plan: PlanModel
    let promises: PromiseKeeper
    let access: RiderAccess
    let health: HealthChoice

    /// WatchConnectivity is activated at launch, before any scene, because a watch request can
    /// launch Coastal in the background. A request never writes a board setting.
    init() {
        let health = HealthChoice()
        self.health = health
        let access = RiderAccess()
        self.access = access
        let session = BoardSession(restoresRides: access.permits(.background))
        session.weather = StartWeather.Source()
        let watch = WatchSender()
        var autoStart = WatchAutoStart()
        /// Set below: it marks the trip's ride with the trip's workout choice.
        weak var guided: TripSession?
        session.onWatchPacket = { [weak session, weak watch] packet in
            guard let session, !session.demo, !access.erasing else { return }
            // The trip's workout choice for its ride rides along, to both gates.
            var packet = packet
            guard access.permits(.background, continuing: session.active != nil || guided?.guide != nil) else { return }
            if access.allowed { packet.setupRevision = SetupGate.revision }
            packet.healthAllowed = health.enabled && packet.dashboard.showsHeartRate
            guided?.stampRide(&packet)
            watch?.publish(packet)
            WidgetBridge.shared.update(session, packet)
            // Connecting can take longer than the watch's own request window.
            if session.rideRequest != nil { autoStart.watchRequestedStart(at: .now) }
            if packet.healthAllowed == true, autoStart.launches(for: packet, at: .now) { WatchWorkoutLauncher.launch() }
        }
        watch.onCommand = { [weak session] command in
            guard let session else { return .refused("Open Coastal on iPhone") }
            return access.handleWatch(command, recording: session.active != nil) {
                // Launched by the watch, Coastal has no scene to report that it's in the background.
                if UIApplication.shared.applicationState == .background { session.enteredBackground() }
                let reply = session.handleWatch(command)
                if command.kind == .startRide, reply.outcome == .starting { autoStart.watchRequestedStart(at: .now) }
                return reply
            }
        }
        watch.onHeartRate = { [weak session] payload in
            let start = payload.rideStart ?? payload.trace.start
            guard !access.erasing, health.accepts(start), WatchReset.accepts(start) else { return }
            session?.receiveHeartRate(payload)
        }
        health.onDisable = { [weak session] in session?.forgetHeartRate() ?? false }
        session.settleHeartRate(enabled: health.enabled, deletionDue: health.deletionDue)
        if !access.permits(.background) {
            watch.publish(WatchPacket(sentAt: .now, connected: false, recording: false, dashboard: WatchDashboard(),
                                      setup: "", readings: [:], noBoard: true))
            do { try WidgetBridge.shared.clearForDeletion() }
            catch { session.message = SessionAlert(title: "Couldn’t clear the old widget. Unlock your iPhone and reopen Coastal.") }
        }
        watch.start()
        let trips = Self.trips(watch: watch, session: session)
        trips.metric = { [weak session] in session?.prefs.metric ?? false }
        let plan = PlanModel(planner: .forLaunch)
        session.forgetsPlanLearning(in: plan)
        // Forget board also takes the trip out of the Watch's application context.
        let forgetPlan = session.onForget
        session.onForget = { [weak watch] board in
            forgetPlan?(board)
            watch?.forgetTrip()
        }
        trips.follow(plan)
        trips.workouts = WatchTripWorkout()
        // Before boarding, Apple Maps' transit time is checked again (S21); only a tap opens it.
        trips.apple = TripAppleCheck.forLaunch
        trips.tracksTrips = { [weak session] in
            guard health.enabled else { return nil }
            return session?.tripWorkoutChoice
        }
        // The Watch says whether the trip's workout runs or couldn't start.
        watch.onWorkoutAck = { [weak trips] ack in trips?.watchWorkout(ack) }
        guided = trips
        self.plan = plan
        promises = PromiseKeeper(plan: plan, trips: trips, session: session)
        self.session = session
        self.watch = watch
        self.trips = trips
    }

    @MainActor private static func trips(watch: WatchSender, session: BoardSession) -> TripSession {
        #if DEBUG
        if let sample = TripSample.session(ProcessInfo.processInfo.arguments, watch: watch) { return sample }
        #endif
        let location = TripLocation()
        location.lend(to: session.gps)
        location.onRunning = { [weak session] in session?.tripLocation(running: $0) }
        return TripSession(location: location, voice: TurnVoice(output: SystemSpeech()), activity: TripActivity(),
                           watch: watch, store: .shared)
    }

}

private struct CoastalRoot: View {
    let state: CoastalState
    let reset: () -> Void
    @State private var tab = 0
    @AppStorage(DashboardLayout.key) private var dashboardData = Data()
    @State private var link: CoastalRoute?
    @State private var trial: BoardSession?
    /// Set while a demo shows, the trial's or one started from Board.
    @State private var demo: DemoSpace?
    private var session: BoardSession { state.session }
    private var plan: PlanModel { demo?.plan ?? state.plan }
    private var layoutData: Binding<Data> {
        guard let demo else { return $dashboardData }
        return Binding(get: { demo.dashboard }, set: { demo.dashboard = $0 })
    }
    private var watch: WatchSender { state.watch }
    private var trips: TripSession { state.trips }
    private var access: RiderAccess { state.access }

    /// A trial has no saved peripheral to reconnect to when leaving the demo.
    private func tryDemo() {
        guard let defaults = DemoSpace.storage() else { return }
        let session = BoardSession(defaults: defaults)
        session.preview()
        trial = session
        tab = 0
    }

    /// Either demo gets its own places, layout and trips, and the rider's come back when it ends.
    private func demoChanged(_ on: Bool) {
        // At launch too, for a demo that ended with Coastal closed.
        if !on { BoardPhoto.removeTemporary() }
        let storage = on ? DemoSpace.storage() : nil
        let space = storage.map {
            DemoSpace(session: trial ?? session, trips: trips, dashboard: dashboardData, defaults: $0)
        }
        demo = space
        trips.follow(space?.plan ?? state.plan, demo: storage)
    }

    /// The trip shows over every tab, so the Live Activity and a resumed trip open it wherever Coastal was.
    private var tripCover: Binding<Bool> {
        Binding(get: { trips.guide != nil }, set: { if !$0 { trips.close() } })
    }

    private func publishWatch(_ packet: WatchPacket? = nil) {
        guard !session.demo, access.allowed || session.active != nil else { return }
        session.onWatchPacket?(packet ?? session.watchPacket(at: .now))
    }
    @Environment(\.scenePhase) private var scene
    @State private var termsClosed = 0

    var body: some View {
        @Bindable var access = access
        updatingWatch(reviewSize)
            .environment(access)
            .environment(state.health)
            .disabled(access.erasing)
            .preferredColorScheme(.dark).tint(DashboardLayout.read(layoutData.wrappedValue).accent.color)
            .background(Color.road.ignoresSafeArea())
            .sheet(isPresented: $access.reviewing, onDismiss: { termsClosed += 1 }) {
                NavigationStack { TermsView() }.environment(access).sessionAlerts(session)
            }
            .task { launched() }
            .onChange(of: access.allowed) { _, enabled in
                if enabled {
                    trial = nil
                    tab = 0
                    publishWatch()
                    sceneChanged(scene)
                }
            }
            .onChange(of: access.decision?.date) {
                if !access.allowed { trial = nil; tab = 0 }
            }
            .onChange(of: trial?.demo) { _, active in if active == false { trial = nil } }
            .onChange(of: (trial ?? session).demo, initial: true) { _, on in demoChanged(on) }
            .onChange(of: scene, initial: true) { _, phase in sceneChanged(phase) }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                session.retryRideStorage()
            }
            .onOpenURL(perform: open)
            .sessionAlerts(session)
            // Notices appear inline, so VoiceOver hears them through an announcement.
            .onChange(of: session.notice) { _, notice in
                if let notice { AccessibilityNotification.Announcement(notice).post() }
            }
            .modifier(BoardMatchPrompt(session: session))
    }

    @ViewBuilder private var content: some View {
        if access.firstRun && trial == nil && session.active == nil && trips.guide == nil {
            if access.decision != nil || access.switchingRider { NavigationStack { TermsView() } }
            else { Introduction(demo: tryDemo) }
        } else if !access.firstRun && !access.updates.isEmpty && session.active == nil && trips.guide == nil {
            PolicyNotice()
        } else if access.permits(.pairing) && session.needsBoardCheck && trial == nil && trips.guide == nil {
            BoardCheck(session: session) { tab = 0 }
        } else { tabs }
    }

    // Exercise the smallest supported screen size on the shared CI simulator.
    @ViewBuilder private var reviewSize: some View {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-compact-board") {
            content.frame(width: 375, height: 667).clipped()
        } else { content }
        #else
        content
        #endif
    }

    // The screen is built in pieces because older Xcode versions give up on one long chain.
    private var tabs: some View {
        let shown = trial ?? session
        return TabView(selection: $tab) {
            NavigationStack {
                if access.permits(.pairing) || shown.demo || shown.active != nil {
                    Dashboard(session: shown, plan: plan, layoutData: layoutData, link: $link)
                } else { LimitedBoard(hasRides: !shown.prefs.rides.isEmpty) }
            }
                .tabItem { Label("Board", systemImage: "gauge.with.dots.needle.50percent") }.tag(0)
            if access.allowed || shown.demo || shown.active != nil || trips.guide != nil {
                NavigationStack { RideList(session: shown) }
                    .tabItem { Label("Rides", systemImage: "point.bottomleft.forward.to.point.topright.scurvepath") }.tag(1)
                NavigationStack { PlanView(session: shown, model: plan).id(ObjectIdentifier(plan)) }
                    .tabItem { Label("Plan", systemImage: "map") }.tag(3)
            }
            NavigationStack { Garage(session: shown, state: state, reset: reset) { tab = 0 } }
                .tabItem { Label("Garage", systemImage: "slider.horizontal.3") }.tag(2)
        }
        .preferredColorScheme(.dark)
        .tint(DashboardLayout.read(layoutData.wrappedValue).accent.color)
        .environment(trips)
        .modifier(FirstTour(session: session, ready: access.allowed && trial == nil && trips.guide == nil, termsClosed: termsClosed) { tab = 0 })
        .fullScreenCover(isPresented: tripCover) {
            if let guide = trips.guide {
                TripGuideView(guide: guide, session: session) { trips.close() }.environment(trips)
                    .sessionAlerts(session)
            }
        }
        .alert(trips.resumable.map { "Resume your trip to \($0.destination)?" } ?? "",
               isPresented: Binding(get: { access.permits(.guidance) && trips.resumable != nil && trips.guide == nil }, set: { _ in })) {
            Button("Resume") { trips.resume(control: session, source: TripPlanner.forLaunch.live) }
            Button("End trip", role: .destructive) { trips.dropResumable() }
        }
    }

    /// Sends the Watch and widgets a new packet whenever something they show changes.
    private func updatingWatch(_ content: some View) -> some View {
        content
            .onChange(of: session.prefs.useGPS) { publishWatch() }
            .onChange(of: session.state) { publishWatch() }
            .onChange(of: session.needsClock) { publishWatch() }
            .onChange(of: session.prefs.watchLayout) { publishWatch() }
            .onChange(of: session.prefs.setup) { publishWatch() }
            .onChange(of: session.prefs.activeSetup) { publishWatch() }
            .onChange(of: session.prefs.profile.look) { publishWatch() }
            .onChange(of: session.prefs.profile.underneath) { publishWatch() }
            .onChange(of: session.prefs.metric) { publishWatch() }
            // Offline edits reach the widget too: a deleted ride, the reserve or the board's title.
            .onChange(of: session.prefs.rides.map(\.id)) {
                publishWatch()
                // Heart rate that arrived before its ride was saved.
                if state.health.enabled { session.receiveHeartRate(nil) }
            }
            .onChange(of: session.prefs.reserve) { publishWatch() }
            .onChange(of: state.health.choice) { _, choice in
                if choice == true {
                    session.migrateHeartRate()
                    session.receiveHeartRate(nil)
                }
                publishWatch()
            }
            .onChange(of: session.prefs.boardName) { publishWatch() }
    }

    private func launched() {
        RiderArchive.cleanUp()
        // On a first install the phone's storage isn't readable yet when the app's state is made.
        session.retryRideStorage()
        trips.loadResumable()
        state.promises.start()
        publishWatch()
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        #if targetEnvironment(simulator)
        if args.contains("-board-findings"), session.state == .offline {
            var board = Snapshot.demo
            board.ingest(.model, [2])
            board.ingest(.battery, [98])
            for field in [Field.packModel, .packFirmware, .lights, .firmware] { board.ingest(field, []) }
            session.simulateConnection(board: board, id: UUID())
        }
        if args.contains("-listed-fixture"), args.contains("-read-only-board") || args.contains("-changed-board") {
            session.simulatedControlTests = Field.settable.map {
                BoardControlTest(model: .miniX, firmware: "2.7.2", field: $0, evidence: "UI fixture")
            }
        }
        if args.contains("-read-only-board"), session.state == .offline {
            var board = Snapshot.demo
            board.ingest(.modeCount, [5])
            session.simulateConnection(board: board, id: UUID())
        }
        if args.contains("-changed-board"), session.state == .offline {
            let id = UUID()
            session.prefs.controllerRecords[id.uuidString] = ControllerRecord(.demo)
            var board = Snapshot.demo
            board.ingest(.modeCount, [5])
            session.simulateConnection(board: board, id: id)
        }
        if args.contains("-charging-board"), session.state == .offline {
            let id = UUID()
            session.prefs.controllerRecords[id.uuidString] = ControllerRecord(.demo)
            var board = Snapshot.demo
            board.ingest(.charging, [1])
            session.simulateConnection(board: board, id: id)
        }
        if args.contains("-lost-pairing") { session.simulateSavedBoard(UUID(), lostPairing: true) }
        if args.contains("-remembered-board") { session.simulateLooking() }
        if args.contains("-check-board") {
            session.simulateSavedBoard(UUID())
            session.prefs.setModel(.stealth, reported: true)
            session.prefs.profile.checked = nil
        }
        if args.contains("-expired-board") { session.simulateFoundBoard() }
        #endif
        // `-demo-model 5` previews a Mini S, and so on for each model code.
        if let flag = args.firstIndex(of: "-demo-model"), args.indices.contains(flag + 1),
           let model = Int(args[flag + 1]).flatMap(BoardModel.init(rawValue:)) {
            session.preview(model: model)
        } else if args.contains("-demo") { session.preview() }
        if session.demo, args.contains("-support-card") {
            UserDefaults.standard.removeObject(forKey: SupportLinks.askedKey)
            session.finished = session.prefs.rides.first.map { FinishedRide(id: $0.id) }
        }
        if session.demo, args.contains("-fresh-demo") { session.prefs.rides = [] }
        if session.demo, let sample = HealthSample.rides(board: session.board, source: session.source, setup: session.prefs.setup) {
            session.prefs.rides = sample
        }
        if session.demo, let weight = HealthSample.weight() { session.prefs.riderKilograms = weight }
        if session.demo, args.contains("-calibrated") { session.prefs.setup.calibration = 1.05 }
        if args.contains("-save-alert") {
            // A full phone, after whatever covers Board has opened.
            Task {
                do { try await Task.sleep(for: .seconds(6)) } catch { return }
                session.message = SessionAlert(title: "Ride not saved", text: "Reopen Coastal to retry before starting another ride.")
            }
        }
        if session.demo, args.contains("-long-board-name") {
            session.prefs.profile.name = "The early morning waterfront run"
        }
        if args.contains("-garage") { tab = 2 }
        if args.contains("-rides") { tab = 1 }
        if args.contains("-plan") { tab = 3 }
        if args.contains("-trip-sample") { TripSample.start(trips, control: session) }
        #endif
    }

    private func sceneChanged(_ phase: ScenePhase) {
        // Saved data opens even for a rider who hasn't agreed, so they can export or delete it.
        if phase == .active, !access.erasing { session.retryRideStorage() }
        let entry: SetupGate.Entry = phase == .active ? .reconnect : .background
        guard access.permits(entry, continuing: session.active != nil || trips.guide != nil) else { return }
        switch phase {
        case .active:
            session.becameActive()
            trips.becameActive()
            Task {
                #if DEBUG
                // Shows the warning without waiting for a schedule to get old.
                if ProcessInfo.processInfo.arguments.contains("-schedule-late") {
                    await ScheduleStatus.shared.check(now: ScheduleWarning.day("20261230")!)
                    return
                }
                #endif
                await ScheduleStatus.shared.check()
            }
            watch.start()
            if state.health.enabled { session.receiveHeartRate(nil) }
        case .background:
            session.enteredBackground()
            trips.resignedActive()
        default:
            session.resignedActive()
            trips.resignedActive()
        }
    }

    private func open(_ url: URL) {
        guard let route = CoastalRoute(url) else { return }
        guard access.permits(.link, continuing: session.active != nil || trips.guide != nil) else {
            tab = 0
            if !access.firstRun { access.reviewing = true }
            return
        }
        if route == .beams && !access.permits(.controls) { return }
        // The trip activity opens the trip, which shows over any tab.
        guard route != .trip else { return }
        link = route
        tab = route == .rides ? 1 : 0
    }
}

extension View {
    /// For screens without a navigation bar: scrolled text stops below the clock instead of running through it.
    func coversStatusBar() -> some View {
        overlay(alignment: .top) { Color.road.ignoresSafeArea(edges: .top).frame(height: 0) }
    }

    func panel() -> some View {
        self.padding(16).background(Color.surface, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.line))
    }

    func primaryAction() -> some View {
        self.font(.headline).foregroundStyle(BoardAccent.foreground).frame(maxWidth: .infinity, minHeight: 56)
            .background(.tint, in: RoundedRectangle(cornerRadius: 18))
    }

    /// Room for a finger around a short label. It goes on the label, inside the button: a frame around the button
    /// takes up space but doesn't take taps.
    func tapArea() -> some View {
        frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }

    func eyebrow() -> some View {
        self.font(.caption2.bold()).tracking(1.7).textCase(.uppercase).foregroundStyle(Color.quiet)
    }
}

struct Deck: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let prefs: Preferences
    @State private var underside: Bool

    init(prefs: Preferences) {
        self.prefs = prefs
        let startUnderneath = prefs.profile.underneath
        #if DEBUG
        _underside = State(initialValue: startUnderneath || ProcessInfo.processInfo.arguments.contains("-underside"))
        #else
        _underside = State(initialValue: startUnderneath)
        #endif
    }

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.3)) { underside.toggle() }
        } label: {
            BoardArtwork(setup: prefs.setup, underside: underside, look: prefs.profile.look, color: prefs.activeSetup?.color ?? .charcoal)
                .rotation3DEffect(.degrees(underside && !reduceMotion ? 180 : 0), axis: (0, 1, 0))
                .id(underside).transition(.opacity)
                .rotation3DEffect(.degrees(underside && !reduceMotion ? 180 : 0), axis: (0, 1, 0))
                .shadow(color: Color.shadowInk.opacity(0.65), radius: 12, y: 13)
                .background(Ellipse().fill(Color.ember.opacity(0.18)).padding(20).blur(radius: 42))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.caption.bold()).frame(width: 44, height: 44)
                        .background(Color.raised, in: Capsule())
                }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue("\(underside ? "Underside" : "Top"), \(prefs.setupTitle)")
        .accessibilityLabel("Flip board")
    }
}

extension String {
    /// The same figure as VoiceOver should say it. It reads "≈" and "→" as symbols and skips a lone dash.
    var spokenFigure: String {
        self == "—" ? "Unavailable" : replacingOccurrences(of: "≈", with: "about ").replacingOccurrences(of: " → ", with: " to ")
    }
}

struct Metric: View {
    let title: String
    let amount: String
    let unit: String
    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(Color.quiet)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(amount).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
                Text(unit).font(.caption2.weight(.medium)).foregroundStyle(Color.quiet)
            }.lineLimit(1).minimumScaleFactor(0.55)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(amount == "—" || unit.isEmpty ? amount.spokenFigure : "\(amount) \(unit)")
    }
}
