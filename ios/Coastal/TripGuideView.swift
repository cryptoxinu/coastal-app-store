import SwiftUI

/// The trip after Start, read in one glance: what to do now, very large, the map while there are streets to follow,
/// one line for what comes after with the arrival, and the one button for this step. Everything else is behind All steps.
struct TripGuideView: View {
    let guide: TripGuide
    let session: BoardSession
    let close: () -> Void
    @State private var confirmEnd = false
    @State private var showsSteps = false
    /// The ride leg the rider said they boarded, before its train or bus was due to leave.
    @State private var boardedLeg: Int?
    @ScaledMetric(relativeTo: .largeTitle) private var scaledNumber: CGFloat = 62
    @ScaledMetric(relativeTo: .largeTitle) private var scaledStop: CGFloat = 44
    @Environment(TripSession.self) private var trips
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize

    private var prefs: Preferences { session.prefs }
    private var large: Bool { typeSize.isAccessibilitySize }
    /// The map and turn banner, while a street leg has its accepted route.
    private var follows: Bool { guide.state == .active && guide.leg.kind != .ride && trips.followed != nil }

    var body: some View {
        NavigationStack {
            Group {
                if follows {
                    following
                } else {
                    TimelineView(.periodic(from: .now, by: 10)) { _ in
                        switch guide.state {
                        case .active: step(guide.now)
                        case .arrived: arrived(guide.now)
                        case .ended: ended
                        }
                    }
                }
            }
            .background(Color.road.ignoresSafeArea())
            .navigationTitle(guide.state == .active ? "To \(guide.destination)" : "").navigationBarTitleDisplayMode(.inline)
            // The map fills the screen. Its own bar has End.
            .toolbar(follows ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if guide.state == .active {
                    ToolbarItem(placement: .cancellationAction) {
                        // Wait for a ride start in flight, so it can't record after the trip view is gone.
                        Button("End") { confirmEnd = true }.tint(Color.ink).disabled(guide.starting).accessibilityIdentifier("endTrip")
                    }
                    ToolbarItem(placement: .principal) { heading }
                    ToolbarItem(placement: .primaryAction) {
                        if trips.external {
                            Button("Use Coastal") { trips.followInCoastal() }.tint(Color.ink).accessibilityIdentifier("followInCoastal")
                        } else {
                            Button(action: openMaps) { Image(systemName: Self.mapsIcon) }
                                .tint(Color.ink).accessibilityLabel(mapsLabel).accessibilityIdentifier("openInMaps")
                        }
                    }
                }
            }
        }
        .preferredColorScheme(.dark).solidTitle()
        .sheet(isPresented: $showsSteps) { TripStepsView(guide: guide, trips: trips, session: session).sessionAlerts(session) }
        // Live times refresh in the trip session, on screen or not, until the rider gets off (S23).
        // Not while Maps has the rest of the trip: its way may not be Coastal's legs.
        .sensoryFeedback(.selection, trigger: guide.index) { _, _ in !trips.restInMaps }
        // Steps that move on by location, with the phone in a pocket, are spoken too.
        .onChange(of: guide.index) {
            if guide.state == .active, !trips.restInMaps { AccessibilityNotification.Announcement(Self.stepAnnouncement(guide)).post() }
        }
        // A failed handoff to Maps is heard wherever it shows: banner, step or missed connection.
        .onChange(of: trips.problem) { _, problem in if let problem { AccessibilityNotification.Announcement(problem).post() } }
        // The trip session gives the arrival and Trip ended haptics, on screen or not (S22).
        // The Watch couldn't start its workout after Start: said once. It stays under All steps.
        .onChange(of: trips.watchNote) { _, note in if let note { AccessibilityNotification.Announcement(note).post() } }
        .onChange(of: guide.state) { _, state in
            showsSteps = false
            // Coastal's turn voice says it itself, unless it's muted or Maps has the trip.
            if state == .arrived, !trips.voice.on || trips.external { AccessibilityNotification.Announcement("You’ve arrived.").post() }
        }
        .onChange(of: trips.ending) { _, ending in
            if let ending { AccessibilityNotification.Announcement("Trip ended. \(ending.reason.text).").post() }
        }
        .confirmationDialog("End this trip?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End trip", role: .destructive) { trips.close(); close() }
        } message: {
            if guide.recording { Text("Your ride keeps recording. Stop it on the Board tab.") }
        }
    }

    // MARK: Top bar

    /// Where the trip goes, and whether this skate is being recorded.
    private var heading: some View {
        VStack(spacing: 1) {
            Text("To \(guide.destination)").font(.headline).lineLimit(1)
            recordingLine
        }
    }

    @ViewBuilder private var recordingLine: some View {
        Group {
            if guide.recording {
                HStack(spacing: 5) {
                    Circle().fill(Color.stop).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text("Recording").foregroundStyle(Color.quiet)
                }.accessibilityElement(children: .combine)
            } else if session.awaitingMileage {
                Text("Starting ride…").foregroundStyle(Color.quiet)
            } else if notRecording {
                Text(TripGuide.notConnected).foregroundStyle(Color.caution).accessibilityIdentifier("tripNotice")
            }
        }
        .font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
    }

    private var notRecording: Bool { guide.notice == TripGuide.notConnected && guide.leg.skates }

    private static let mapsIcon = "arrow.triangle.turn.up.right.diamond.fill"
    private var mapsLabel: String { trips.preferred == .google ? "Open in Google Maps" : "Open in Maps" }

    /// One tap either way, mid-leg. Neither touches the recording or the accepted route.
    private func openMaps() {
        let opener = SystemMapsOpener()
        let app: Navigator = trips.preferred == .google && opener.hasGoogle ? .google : .apple
        Task { await trips.handOff(to: app, opener: opener) }
    }

    // MARK: On the street

    /// A street leg with its route: the map fills the screen, the turn above it, one slim bar under it.
    private var following: some View {
        FollowPanel(trips: trips, metric: prefs.metric) {
            TimelineView(.periodic(from: .now, by: 10)) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    notes(guide.now)
                    if large { VStack(alignment: .leading, spacing: 12) { coming(guide.now, waiting: false) }.modifier(TripCard()) }
                }
            }
        } tools: {
            if trips.external {
                Button { trips.followInCoastal() } label: {
                    Text("Use Coastal").font(.headline).foregroundStyle(Color.ink)
                        .padding(.horizontal, 16).frame(minHeight: 48).background(Color.surface, in: Capsule())
                }
                .buttonStyle(PressStyle()).accessibilityIdentifier("followInCoastal")
            } else {
                Button(action: openMaps) { MapButtonLabel(icon: Self.mapsIcon) }
                    .buttonStyle(PressStyle()).accessibilityLabel(mapsLabel).accessibilityIdentifier("openInMaps")
            }
        } bar: {
            TimelineView(.periodic(from: .now, by: 10)) { _ in bar(guide.now) }
        }
    }

    /// The arrival, minutes and distance left. It pulls up, or opens with a tap, to every step.
    private func bar(_ now: Date) -> some View {
        VStack(spacing: 10) {
            Button { showsSteps = true } label: {
                VStack(spacing: 8) {
                    Capsule().fill(Color.quiet.opacity(0.6)).frame(width: 36, height: 5)
                    // The bar's own line doesn't grow far. At those sizes the warning is a card under the turn.
                    if !large || guide.recording { recordingLine.dynamicTypeSize(...DynamicTypeSize.accessibility2) }
                    if !large { coming(now, waiting: false) } else { Text("All steps").font(.headline) }
                }
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("All steps").accessibilityValue(barValue(now)).accessibilityIdentifier("tripSteps")
            buttons(waiting: false)
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 8)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous).fill(Color.road)
                .ignoresSafeArea(edges: .bottom)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 16).onEnded { if $0.translation.height < -24 { showsSteps = true } })
    }

    /// Everything the bar shows, which VoiceOver reads as the button's value.
    private func barValue(_ now: Date) -> String {
        let left = remaining(now)
        var parts = ["Step \(guide.index + 1) of \(guide.legs.count)", "\(left.minutes) minutes, \(left.distance) to \(guide.leg.endName)"]
        if guide.recording { parts.append("Recording") } else if notRecording { parts.append(TripGuide.notConnected) }
        if !trips.restInMaps {
            if let next = guide.nextRide, let ride = guide.legs[next].ride, let board = guide.board(for: next, now: now) {
                parts.append(Self.spokenDepartures(board, ride: ride, now: now))
            }
            if let door = Self.door(guide, now: now) { parts.append("\(Self.doorTitle(guide)) \(RegionClock.time(door, in: zone, now: now))") }
        }
        return parts.joined(separator: ". ")
    }

    // MARK: Current step

    /// Without a street to follow, what to do now fills the screen. The button stays pinned under it. At accessibility
    /// sizes only the button is pinned and the rest scrolls.
    private func step(_ now: Date) -> some View {
        let waiting = boardedLeg != guide.index && Self.waiting(guide, passed: trips.stopsPassed, now: now)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    lead(now, waiting: waiting).padding(.top, 20)
                    if large { coming(now, waiting: waiting).padding(.top, 20) }
                    notes(now)
                    if large { stepsButton.padding(.top, 12) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 12) {
                if !large { coming(now, waiting: waiting) }
                buttons(waiting: waiting)
                if !large { stepsButton }
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, large ? 12 : 0)
        }
    }

    /// Before the run leaves, the ride leg is about boarding. After it, or once a stop has passed, about getting off.
    static func waiting(_ guide: TripGuide, passed: Int, now: Date) -> Bool {
        guard guide.leg.kind == .ride, passed == 0 else { return false }
        return guide.shownArrival(now: now).map { now < $0.departs } ?? true
    }

    @ViewBuilder private func lead(_ now: Date, waiting: Bool) -> some View {
        if trips.restInMaps {
            // Coastal's own train times stopped with the handoff: none shown as if current.
            Text(trips.state.text).font(.system(.largeTitle, design: .rounded).bold())
        } else if let ride = guide.leg.ride {
            if waiting { boarding(ride, now) } else { onBoard(ride, now) }
            let stops = stopRows(ride, now, waiting: waiting)
            if !stops.isEmpty { StopLine(rows: stops, waiting: waiting).padding(.top, 28) }
        } else {
            street(now)
        }
    }

    private func number(_ text: String) -> some View {
        Text(text).font(.system(size: min(scaledNumber, 92), weight: .bold, design: .rounded)).monospacedDigit()
            .lineLimit(large ? nil : 1).minimumScaleFactor(0.5)
    }

    /// A street leg with no route to draw: how far, and where to.
    private func street(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            number(remaining(now).distance)
            Text(guide.leg.title).font(.title2.bold())
            if let exit = guide.leg.exit { Text(exit).font(.headline).foregroundStyle(Color.quiet).padding(.top, 4) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func line(_ ride: TransitRide) -> some View {
        (large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))) {
            LineBadge(ride: ride, size: 30)
            Text(ride.way.capitalizedFirst).font(.headline)
        }
    }

    /// At the stop: where to board, which line, when it leaves with the source of that time in words, and the runs after it.
    private func boarding(_ ride: TransitRide, _ now: Date) -> some View {
        let run = guide.shownArrival(now: now)
        let shown = run.map { Self.split(TripTiming.line($0, now: now, in: ride.zone, phone: ride.zone)) }
        let stopped = guide.stopped(now: now)?.leg == guide.index
        let later = run.map { run in
            TripTiming.board(for: ride, live: guide.live, reaching: now, now: now).departures.filter { $0.departs > run.departs + 30 }.prefix(2)
        }.map(Array.init) ?? []
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                // Nothing to board: only where the rider is.
                Text((ride.unserved ? "At " : "Board at ") + ride.from.name).font(.title2.bold())
                line(ride)
            }
            VStack(alignment: .leading, spacing: 2) {
                number(shown?.time ?? (stopped ? Self.notRunning : "No times known"))
                if let source = shown?.source { Text(source).font(.title3.weight(.semibold)) }
                if !later.isEmpty {
                    Text("Then " + later.map { TripTiming.laterTime($0, now: now, in: ride.zone, phone: ride.zone) }.formatted(.list(type: .and)))
                        .font(.headline).monospacedDigit().foregroundStyle(Color.quiet).padding(.top, 6)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        // One element for VoiceOver, so the identifier sits on it: a child's is not exposed.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenBoarding(guide.leg, run: run, later: later, stopped: stopped, now: now))
        .accessibilityIdentifier("tripBoarding")
    }

    /// Aboard: the stop to get off at, then the stops or minutes left, then the arrival with its source in words.
    private func onBoard(_ ride: TransitRide, _ now: Date) -> some View {
        let run = guide.shownArrival(now: now)
        let left = Self.left(ride, passed: trips.stopsPassed, run: run, now: now)
        let times = run.map { Self.rideTimes($0, now: now, in: ride.zone, aboard: true, phone: ride.zone) }
        return VStack(alignment: .leading, spacing: 16) {
            line(ride).foregroundStyle(Color.quiet)
            VStack(alignment: .leading, spacing: 2) {
                Text("Get off at").font(.title3.weight(.semibold)).foregroundStyle(Color.quiet)
                Text(ride.to.name).font(.system(size: min(scaledStop, 72), weight: .bold, design: .rounded)).minimumScaleFactor(0.7)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let left { Text(left).font(.title2.bold()).monospacedDigit() }
                Text(times?.text ?? "No times known").font(.headline).monospacedDigit().foregroundStyle(Color.quiet)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["\(ride.line) \(ride.way)", "Get off at \(ride.to.name)", left, times?.spoken ?? "No times known"]
            .compactMap { $0 }.joined(separator: ". "))
        .accessibilityIdentifier("tripOnBoard")
    }

    /// The stops for the line under the times. None at the largest text sizes, where the words already fill the screen, and
    /// none for a line the live feed swapped in: the timetable's stops belong to the old one.
    private func stopRows(_ ride: TransitRide, _ now: Date, waiting: Bool) -> [StopLine.Row] {
        guard !large, !ride.swapped, !ride.unserved else { return [] }
        let placed = waiting ? nil : trips.stopsPassed > 0 ? trips.stopsPassed + 1
            : guide.liveNextStop(now: now).flatMap { next in ride.calls.firstIndex { $0.stop == next.stop } }
        return StopLine.rows(ride.calls, next: placed)
    }

    /// "3 stops left" from the timetable's stop count and stops actually passed, never a guess. Without them, the
    /// minutes to the arrival, "About" unless it's live. Nil once that time has passed: the train may just be late.
    static func left(_ ride: TransitRide, passed: Int, run: RideDeparture?, now: Date) -> String? {
        if let stops = ride.stops, passed > 0 {
            let left = max(0, stops - passed)
            return "\(left) stop\(left == 1 ? "" : "s") left"
        }
        guard let run, case let minutes = Int((run.arrives.timeIntervalSince(now) / 60).rounded(.up)), minutes > 0 else { return nil }
        return (TripTiming.shownSource(run, now: now) == .live ? "" : "About ") + "\(minutes) min left"
    }

    // MARK: What comes after

    /// One row: the next thing on the left, the arrival at the door on the right. Over the map the left is this street's
    /// minutes and distance, and the train or bus after it has its own row.
    @ViewBuilder private func coming(_ now: Date, waiting: Bool) -> some View {
        if !trips.restInMaps {
            (large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))) {
                after(now, waiting: waiting)
                if !large { Spacer(minLength: 0) }
                if let door = Self.door(guide, now: now) {
                    pair(RegionClock.time(door, in: zone, now: now, phone: zone), Self.doorTitle(guide), trailing: !large)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(Self.doorTitle(guide)) \(RegionClock.time(door, in: zone, now: now))")
                        .fixedSize(horizontal: !large, vertical: true)
                }
            }
            if follows, let next = guide.nextRide { departure(next, now).frame(maxWidth: .infinity, alignment: .leading) }
            // Said once, and only when the phone's clock reads differently. Every time above is bare.
            if let zoned = guide.legs.contains(where: { $0.ride != nil }) ? RegionClock.zoneNote(at: now, in: zone) : nil {
                Text(zoned).font(.footnote).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func after(_ now: Date, waiting: Bool) -> some View {
        if let ride = guide.leg.ride {
            // The line of stops above already ends at the one to get off at.
            if waiting, stopRows(ride, now, waiting: true).isEmpty {
                pair("Get off at \(ride.to.name)", ride.stopCount).accessibilityElement(children: .combine)
            } else if guide.legs.indices.contains(guide.index + 1) {
                let next = guide.legs[guide.index + 1]
                if next.ride != nil {
                    departure(guide.index + 1, now, title: "Change at \(next.change ?? ride.to.name)")
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        LegIcon(leg: next, size: 30).accessibilityHidden(true)
                        pair(next.title, next.exit ?? Self.length(next, metric: prefs.metric))
                    }.accessibilityElement(children: .combine)
                }
            }
        } else if follows {
            let left = remaining(now)
            pair("\(left.minutes) min · \(left.distance)", guide.isLast ? "left" : "to \(guide.leg.endName)").accessibilityElement(children: .combine)
        } else if let next = guide.nextRide {
            departure(next, now)
        } else {
            pair("\(remaining(now).minutes) min", "left").accessibilityElement(children: .combine)
        }
    }

    /// The next train or bus and when it leaves, with the source of that time in words.
    @ViewBuilder private func departure(_ index: Int, _ now: Date, title: String? = nil) -> some View {
        if let ride = guide.legs[index].ride, let board = guide.board(for: index, now: now) {
            let stopped = guide.stopped(now: now)?.leg == index
            let shown = Self.departures(board, ride: ride, now: now, phone: ride.zone).map(Self.split)
            let time = shown?.time ?? (stopped ? Self.notRunning : "No times known")
            HStack(alignment: .top, spacing: 10) {
                LineBadge(ride: ride, size: 30)
                if let title { pair(title, [time, shown?.source].compactMap { $0 }.joined(separator: " · ")) } else { pair(time, shown?.source) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([title, stopped ? "\(ride.line), \(Self.notRunning.lowercased())" : Self.spokenDepartures(board, ride: ride, now: now)]
                .compactMap { $0 }.joined(separator: ". "))
            .accessibilityIdentifier("tripCountdown")
        }
    }

    private func pair(_ title: String, _ detail: String?, trailing: Bool = false) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 1) {
            Text(title).font(.headline)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(Color.quiet) }
        }
        .monospacedDigit().fixedSize(horizontal: false, vertical: true)
    }

    /// The clocks at the end of the trip.
    private var zone: TimeZone { guide.legs.compactMap(\.ride).last?.zone ?? .current }

    /// Before the last leg the row also names the next station, so the time says it's for the whole trip.
    static func doorTitle(_ guide: TripGuide) -> String { guide.isLast ? "Arrive about" : "Trip ends about" }

    /// When the rider should be at the door. Nil when the next train or bus has no time to count from: no arrival is made up.
    static func door(_ guide: TripGuide, now: Date) -> Date? {
        if guide.leg.kind == .ride, guide.shownArrival(now: now) == nil { return nil }
        if let next = guide.nextRide, guide.board(for: next, now: now)?.departures.isEmpty != false,
           guide.stopped(now: now)?.next == nil { return nil }
        return guide.doorArrival(now: now)
    }

    private func remaining(_ now: Date) -> (distance: String, minutes: Int) {
        let leg = guide.leg, minutes = guide.minutesLeft(at: now)
        // Stairs come last, so the street part is what's left before them.
        let miles = leg.minutes > 0 ? leg.miles * min(3, max(0, minutes - leg.stairs) / leg.minutes) : leg.miles
        let meters = guide.routedMeters(at: now) ?? miles * 1609.344
        return (TurnWords.distance(meters, metric: prefs.metric), max(1, Int(minutes.rounded())))
    }

    /// "550 ft, 3 min", for a street leg.
    static func length(_ leg: TripLeg, metric: Bool) -> String {
        "\(TurnWords.distance(leg.miles * 1609.344, metric: metric)), \(max(1, Int((leg.minutes + leg.stairs).rounded()))) min"
    }

    /// "1:45 AM · live, in 6 min" as the time and its source: "1:45 AM", "Live, in 6 min".
    static func split(_ line: String) -> (time: String, source: String?) {
        let parts = line.components(separatedBy: " · ")
        let source = parts.dropFirst().joined(separator: " · ")
        return (parts[0].capitalizedFirst, source.isEmpty ? nil : source.capitalizedFirst)
    }

    /// "Leaves 1:45 AM · scheduled" before the doors close, then "Arrive 2:15 AM · live, 2 min ago", or "Arrive about
    /// 2:15 AM · last seen 6 min ago" once the live time is too old to call live. `aboard` before it leaves: the arrival.
    static func rideTimes(_ run: RideDeparture, now: Date, in zone: TimeZone, aboard: Bool = false,
                          phone: TimeZone = .current) -> (text: String, spoken: String) {
        if now < run.departs, !aboard {
            let prefix = run.source.advisory == nil ? "Leaves " : ""
            return (prefix + TripTiming.line(run, now: now, in: zone, phone: phone), TripTiming.spoken(run, now: now, in: zone))
        }
        let time = RegionClock.time(run.arrives, in: zone, now: now, phone: phone)
        if let age = TripTiming.age(run, now: now) {
            return ("Arrive about \(time) · last seen \(age) min ago", "Arrives about \(time), estimate last seen \(age) minutes ago")
        }
        switch TripTiming.shownSource(run, now: now) {
        case .live?:
            let age = run.fetched.map { now.timeIntervalSince($0) } ?? 0
            let aged = age >= TripTiming.showAgeAfter
            let words = aged ? "live · \(Int(age / 60)) min ago" : "live"
            return ("Arrive \(time) · \(words)", "Arrives \(time), live time" + (aged ? " from \(Int(age / 60)) minutes ago" : ""))
        case .expected?, .delayed?:
            let words = TripTiming.sourceWords(run, now: now)
            return ("Arrive about \(time) · \(words)", "Arrives about \(time), \(words)")
        case .liveBoarding?: return ("Arrive \(time) · arrival scheduled", "Arrives \(time), scheduled time")
        case .scheduled?, nil: return ("Arrive \(time) · scheduled", "Arrives \(time), scheduled time")
        }
    }

    // MARK: Notes

    /// Only what needs the rider now. Each line brings its own space, so with none there is none.
    @ViewBuilder private func notes(_ now: Date) -> some View {
        let stopped = trips.restInMaps ? nil : guide.stopped(now: now)
        let missed = guide.missedRun.flatMap { guide.legs[$0.leg].ride }
        let idle = stopped.flatMap { guide.legs[$0.leg].ride }
        Group {
            if let firstSkate = guide.legs.firstIndex(where: { $0.kind == .skate }), guide.index <= firstSkate,
               let notice = guide.option.fullBatteryNotice(at: guide.started) {
                TripBatteryNotice(title: notice)
            }
            if let ride = missed ?? idle {
                missedConnection(ride, connectionText(missed: missed, idle: idle, starts: stopped?.next, now: now))
            }
            if let problem = Self.stepProblem(trips, follows: follows, missed: missed != nil || idle != nil) {
                warning(problem).accessibilityIdentifier("tripProblem")
            }
            if let notice = guide.notice, notice != TripGuide.notConnected {
                warning(notice).accessibilityIdentifier("tripNotice")
            } else if large, notRecording {
                // The bar's own line doesn't grow with the text size. The short words leave the arrival below in view.
                warning("Not recording").accessibilityLabel(TripGuide.notConnected)
            }
            // Only when it matters: under All steps otherwise.
            if let arrival = trips.arrival(riding: session.active), guide.recording, arrival.reach != .ok {
                Text(arrival.onArrival).font(.headline).monospacedDigit().foregroundStyle(arrival.reach.color)
                    .accessibilityIdentifier("tripArrival")
            }
            if let saves = trips.appleFaster { appleFaster(saves) }
            // The turn banner says it while the map shows.
            if !follows, let status = trips.status, status != trips.problem {
                Text(status).font(.headline).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("followStatus")
            }
            if let fix = locationFix {
                Button(fix) { URL(string: UIApplication.openSettingsURLString).map { openURL($0) } }
                    .font(.headline).tint(Color.ink).frame(minHeight: 44).accessibilityIdentifier("tripLocation")
            }
        }
        .modifier(TripNote(card: follows))
    }

    private var locationFix: String? {
        switch trips.location.state {
        case .denied: "Turn on location"
        case .approximate: "Turn on Precise Location"
        case .off, .finding, .on: nil
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(Color.caution)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// What was missed, that the line has stopped, or both.
    private func connectionText(missed: TransitRide?, idle: TransitRide?, starts: RideDeparture?, now: Date) -> String {
        var parts: [String] = []
        if let missed { parts.append(Self.missedText(missed, aim: guide.missedRun, next: guide.nextRun, now: now, phone: missed.zone)) }
        if let idle { parts.append(Self.stoppedText(idle, next: starts, now: now, phone: idle.zone)) }
        return parts.joined(separator: " ")
    }

    /// One tap to Apple Maps for the rest of the trip, the same handoff as any leg's. Guidance stays here, "Use Coastal"
    /// brings the turns back, and a recording ride keeps going. `text` says what was missed, or that the line has stopped.
    private func missedConnection(_ ride: TransitRide, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            warning(text)
            Button {
                Task { await trips.recoverMissed(opener: SystemMapsOpener()) }
            } label: { TripButtonLabel(title: "Rest of trip in Apple Maps", kind: .plain) }
            .buttonStyle(PressStyle()).accessibilityIdentifier("tripRecover")
            .accessibilityHint("Shows routes from \(ride.from.name) to \(guide.destination) in Apple Maps")
            if let problem = trips.problem { Text(problem).font(.subheadline).foregroundStyle(Color.quiet) }
        }
        // It appears mid-trip, so VoiceOver hears it without having to find it.
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }

    /// "The 3:05 PM L has left. Next L 3:17 PM · scheduled."
    static func missedText(_ ride: TransitRide, aim: TripGuide.Aim?, next: RideDeparture? = nil, now: Date = .now,
                           phone: TimeZone = .current) -> String {
        let time = aim.map { " " + RegionClock.time($0.departs, in: ride.zone, phone: phone) } ?? ""
        let then = next.map { " Next \(ride.line) \(TripTiming.line($0, now: now, in: ride.zone, phone: phone))." } ?? ""
        return "The\(time) \(ride.line) has left." + then
    }

    /// As Plan's card says it.
    nonisolated static let notRunning = "Not running now"
    /// "The L isn’t running now. Next L Thu 5:12 AM · scheduled."
    static func stoppedText(_ ride: TransitRide, next: RideDeparture?, now: Date, phone: TimeZone = .current) -> String {
        "The \(ride.line) isn’t running now." + (next.map { " Next \(ride.line) \(TripTiming.line($0, now: now, in: ride.zone, phone: phone))." } ?? "")
    }

    /// Before boarding, Apple Maps' transit time from here beats Coastal's by 5 min or more: one tap, never automatic.
    private func appleFaster(_ minutes: Int) -> some View {
        Button {
            Task { await trips.openAppleTransit(opener: SystemMapsOpener()) }
        } label: {
            HStack {
                Text(Self.appleText(minutes)).font(.headline).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right").font(.headline).accessibilityHidden(true)
            }
            .foregroundStyle(Color.ink).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).accessibilityIdentifier("tripAppleFaster")
        .accessibilityHint("Opens Apple Maps with transit directions from here. Coastal keeps the trip.")
    }

    /// Another way as VoiceOver reads it, in one element: "Walk, L train. L. Leaves 1:45 AM, live time, in 12 minutes.
    /// 32 minutes".
    static func otherWayLabel(_ option: TripOption, first: (ride: TransitRide, board: TripTiming.Board, leaveBy: Date?)?, now: Date) -> String {
        let lines = option.rides.map { $0.bus ? "\($0.line) bus" : "\($0.line) train" }
        let way = ([option.skateMiles > 0 ? "Skate" : "Walk"] + (lines.isEmpty ? [] : [lines.formatted(.list(type: .and))])).joined(separator: ", ")
        let times = first.map { spokenDepartures($0.board, ride: $0.ride, now: now) }
        return [way, times, "\(Int(option.minutes.rounded())) minutes"].compactMap { $0 }.joined(separator: ". ")
    }

    static func appleText(_ minutes: Int) -> String { "Apple Maps is \(minutes) min faster" }

    /// A failed handoff to Maps, when neither the turn banner nor the missed connection says it.
    static func stepProblem(_ trips: TripSession, follows: Bool, missed: Bool) -> String? {
        follows || missed ? nil : trips.problem
    }

    /// On a ride, the stop to get off at is said too: with the phone in a pocket, the title alone leaves it out.
    static func stepAnnouncement(_ guide: TripGuide) -> String {
        let step = "Step \(guide.index + 1) of \(guide.legs.count). \(guide.leg.title)"
        guard let ride = guide.leg.ride else { return step }
        return step + ". Get off at \(ride.to.name)" + (ride.stopCount.map { ", \($0)" } ?? "") + "."
    }

    /// "1:45 AM · live, in 6 min", or "1:45 AM · scheduled" from the timetable. Nil with neither: no frequency is made
    /// up from one wait.
    static func departures(_ board: TripTiming.Board, ride: TransitRide, now: Date, phone: TimeZone = .current) -> String? {
        board.departures.first.map { TripTiming.line($0, now: now, in: ride.zone, phone: phone) }
    }

    static func spokenDepartures(_ board: TripTiming.Board, ride: TransitRide, now: Date) -> String {
        guard let first = board.departures.first else { return "\(ride.line), no times known" }
        return "\(ride.line). " + TripTiming.spoken(first, now: now, in: ride.zone)
    }

    /// The boarding step for VoiceOver: "Take the L toward 8 Av from Bedford Av. Leaves 1:45 AM, scheduled time. Then 1:52 AM."
    static func spokenBoarding(_ leg: TripLeg, run: RideDeparture?, later: [RideDeparture], stopped: Bool = false, now: Date) -> String {
        guard let ride = leg.ride else { return leg.title }
        let times = later.map { TripTiming.laterTime($0, now: now, in: ride.zone) }
        return [leg.title, run.map { TripTiming.spoken($0, now: now, in: ride.zone) } ?? (stopped ? notRunning : "No times known"),
                times.isEmpty ? nil : "Then " + times.formatted(.list(type: .and))]
            .compactMap { $0 }.joined(separator: ". ") + "."
    }

    // MARK: Buttons

    /// The one button for this step. Starting or ending the ride comes first when the board needs it, and the step's
    /// own button steps back. Over the map the route is the one orange thing, so no button is.
    private func buttons(waiting: Bool) -> some View {
        VStack(spacing: 10) {
            endRideButton
            if guide.offersSkate {
                Button { trips.startSkating() } label: { TripButtonLabel(title: guide.skateButton, kind: leadKind) }
                    .buttonStyle(PressStyle()).accessibilityHint("Starts recording a ride on the board")
            }
            HStack(spacing: 10) {
                if follows {
                    // Wait for a ride start in flight, so it can't record after the trip view is gone.
                    Button { confirmEnd = true } label: { TripButtonLabel(title: "End", kind: .plain) }
                        .buttonStyle(PressStyle()).disabled(guide.starting).accessibilityIdentifier("endTrip")
                        .frame(maxWidth: large ? 120 : 84)
                }
                nextButton(waiting: waiting)
            }
        }
    }

    /// The button that leads: ember on a plain screen, white over the map.
    private var leadKind: TripButtonLabel.Kind { follows ? .white : .main }

    private func nextButton(waiting: Bool) -> some View {
        Button {
            if waiting { boardedLeg = guide.index } else { trips.next() }
        } label: {
            TripButtonLabel(title: waiting ? Self.boardLabel(guide) : Self.nextLabel(guide),
                            kind: follows || guide.offersSkate || guide.offersFinish ? .plain : .main)
        }
        .buttonStyle(PressStyle()).accessibilityIdentifier("tripNext")
    }

    /// A station radius moved on with the phone locked and left the ride recording.
    @ViewBuilder private var endRideButton: some View {
        if guide.offersFinish {
            Button { trips.endRide() } label: { TripButtonLabel(title: "End ride", kind: leadKind) }
                .buttonStyle(PressStyle()).accessibilityIdentifier("tripEndRide").accessibilityHint("Finishes the ride on the board")
        }
    }

    private var stepsButton: some View {
        Button { showsSteps = true } label: {
            HStack(spacing: 8) {
                Text("All steps")
                Spacer(minLength: 8)
                if guide.legs.count > 1 { Text("\(guide.index + 1) of \(guide.legs.count)").monospacedDigit() }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.quiet)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("All steps").accessibilityValue("Step \(guide.index + 1) of \(guide.legs.count)")
        .accessibilityIdentifier("tripSteps")
    }

    /// Said before the train or bus is due to leave. It only turns the screen to the stop to get off at.
    static func boardLabel(_ guide: TripGuide) -> String { guide.leg.ride?.bus == true ? "I’m on the bus" : "I’m on the train" }

    static func nextLabel(_ guide: TripGuide) -> String {
        if guide.isLast { return "I’ve arrived" }
        switch guide.leg.kind {
        case .ride: return guide.leg.ride?.bus == true ? "I’m off the bus" : "I’m off the train"
        case .skate, .walk:
            guard let ride = guide.legs[guide.index + 1].ride else { return "Next step" }
            return ride.bus ? "I’m at the stop" : "I’m at the station"
        }
    }

    // MARK: The end

    /// "21 min · 2 rides"
    static func arrivedSummary(minutes: Int, rides: Int) -> String {
        let time = minutes < 1 ? "Under 1 min" : "\(minutes) min"
        return rides == 0 ? time : time + " · \(rides) ride\(rides == 1 ? "" : "s")"
    }

    private func arrived(_ now: Date) -> some View {
        let minutes = Int(((guide.finishedAt ?? now).timeIntervalSince(guide.started) / 60).rounded())
        return outcome("You’ve arrived", icon: "flag.fill", glyph: .road, disc: .ink) {
            Text(guide.destination).font(.title3.weight(.semibold))
            Text(Self.arrivedSummary(minutes: minutes, rides: guide.rides.count)).font(.title3).monospacedDigit().foregroundStyle(Color.quiet)
        } actions: {
            endRideButton
            doneButton(main: !guide.offersFinish)
        }
    }

    /// Ended on its own (S22): why, Resume for 10 min, and End ride if a ride still records.
    private var ended: some View {
        outcome("Trip ended", icon: "flag.slash.fill", glyph: .ink, disc: .raised) {
            if let ending = trips.ending {
                Text(Self.endReason(ending.reason)).font(.title3).foregroundStyle(Color.quiet).accessibilityIdentifier("tripEndReason")
            }
        } actions: {
            endRideButton
            if trips.canResume, let ending = trips.ending {
                Button { trips.resumeEnded() } label: { TripButtonLabel(title: "Resume", kind: guide.offersFinish ? .plain : .main) }
                    .buttonStyle(PressStyle()).accessibilityIdentifier("tripResume")
                    .accessibilityHint("Follows the trip again from here, until \(ending.until.formatted(date: .omitted, time: .shortened))")
            }
            doneButton(main: !guide.offersFinish && !trips.canResume)
        }
    }

    static func endReason(_ reason: TripMonitor.Reason) -> String {
        reason == .tooLong || reason == .overdue ? "It ran far past its planned time." : reason.text + "."
    }

    /// The map's own flag, large, over what happened. At accessibility sizes the words take its room.
    private func outcome(_ title: String, icon: String, glyph: Color, disc: Color, @ViewBuilder detail: () -> some View, @ViewBuilder actions: () -> some View) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 8) {
                    if !large {
                        Image(systemName: icon).font(.system(size: 44, weight: .bold)).foregroundStyle(glyph)
                            .frame(width: 112, height: 112).background(disc, in: Circle())
                            .background(Circle().fill(disc.opacity(0.3)).blur(radius: 36))
                            .padding(.top, 72).padding(.bottom, 24).accessibilityHidden(true)
                    }
                    Text(title).font(.system(size: min(scaledStop, 72), weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
                    detail()
                }
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity).padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 10) { actions() }.padding(.horizontal, 20).padding(.vertical, 16)
        }
    }

    private func doneButton(main: Bool) -> some View {
        Button { trips.close(); close() } label: { TripButtonLabel(title: guide.starting ? "Starting ride…" : "Done", kind: main ? .main : .plain) }
            .buttonStyle(PressStyle()).disabled(guide.starting)
    }

    /// Credit the timetable's agency and flag the delay when times come through a server.
    nonisolated static func timesFooter(_ rides: [TransitRide], live: Bool) -> String? {
        guard let agency = RegionPack.transit(for: rides)?.agency else { return nil }
        let noun = rides.allSatisfy(\.bus) ? "Bus times" : rides.contains(where: \.bus) ? "Times" : "Train times"
        return live ? "\(noun) are \(agency) data passed on by Coastal’s server and can lag behind." : "Times are from the \(agency) timetable, not live."
    }
}

/// A trip button: ember for the one to press now, raised for the other. White leads over the map, where the route has
/// the ember.
struct TripButtonLabel: View {
    enum Kind { case main, white, plain }
    let title: String
    var kind = Kind.main

    var body: some View {
        Text(title).font(.headline).multilineTextAlignment(.center).foregroundStyle(kind == .plain ? Color.ink : Color.onEmber)
            .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 56)
            .background(kind == .main ? Color.ember : kind == .white ? Color.ink : Color.raised,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// A solid card for words over the map.
struct TripCard: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// One note: its own card over the map, plain text with space above it elsewhere.
private struct TripNote: ViewModifier {
    let card: Bool

    func body(content: Content) -> some View {
        if card { content.modifier(TripCard()) } else { content.padding(.top, 16) }
    }
}

struct LegIcon: View {
    let leg: TripLeg
    let size: CGFloat

    var body: some View {
        if let ride = leg.ride {
            LineBadge(ride: ride, size: size)
        } else {
            Image(systemName: leg.skates ? "skateboard.fill" : "figure.walk")
                .font(.system(size: size * 0.6, weight: .bold)).foregroundStyle(Color.ink)
                .frame(width: size, height: size)
                .accessibilityLabel(leg.skates ? "Skate" : "Walk")
        }
    }
}

extension Arrival {
    /// "46% on arrival, ±5"
    var onArrival: String { "\(middle)% on arrival, ±\(margin)" }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
