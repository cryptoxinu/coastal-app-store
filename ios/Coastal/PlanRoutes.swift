import SwiftUI

/// The first ride's next runs, as a row in Plan's list shows them.
struct RouteTimes: Equatable {
    /// "11:43 AM from Bleecker St", or why there is no time.
    let first: String
    /// "Live", "Scheduled" or how old a live time is. Nil with no time to describe.
    let source: String?
    /// "then 11:49 AM, 11:55 AM". Nil when this is the last one known.
    let later: String?
    let live: Bool

    /// `now` is when the rider sets off, and `seen` the moment live times are read at (`TripWhen.seen`).
    init(_ option: TripOption, live times: LiveTransit, now: Date, seen: Date? = nil) {
        let seen = seen ?? now
        guard let plan = TripTiming.plan(option, live: times, now: now, seen: seen) else {
            (first, source, later, live) = ("No times known", nil, nil, false)
            return
        }
        let ride = plan.ride, runs = plan.board.departures
        guard option.running, let next = runs.first else {
            (first, source, later, live) = (option.running ? "No times known from \(ride.from.name)" : TripGuideView.notRunning, nil, nil, false)
            return
        }
        let age = TripTiming.age(next, now: seen), shown = TripTiming.shownSource(next, now: seen)
        /// The list says the zone once when the phone's differs, so each time here is bare.
        func clock(_ run: RideDeparture) -> String {
            let time = RegionClock.time(run.departs, in: ride.zone, now: now, phone: ride.zone)
            return (TripTiming.shownSource(run, now: seen)?.advisory).map { $0 + " " + time } ?? time
        }
        first = (age == nil ? "" : "About ") + clock(next) + " from \(ride.from.name)"
        source = age.map { "Last seen \($0) min ago" } ?? (shown == .scheduled ? "Scheduled" : shown?.advisory == nil ? "Live" : nil)
        let rest = runs.dropFirst().map(clock)
        later = rest.isEmpty ? nil : "then " + rest.joined(separator: ", ")
        live = source == "Live"
    }

    /// "Live · then 11:49 AM, 11:55 AM"
    var detail: String? {
        let parts = [source, later].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One way to get there, as a line in Plan's list: the way in icons, when it leaves, how long it takes and when it
/// arrives. Everything else waits until the rider chooses it.
struct RouteRow: View {
    enum Tag: String { case recommended = "Recommended", fastest = "Fastest" }
    let option: TripOption
    let live: LiveTransit
    let updated: Date
    let distance: (Double) -> String
    var tag: Tag?
    var skateName = "Skate"
    /// Why this is the way to take, on the recommended row only.
    var note: String?
    /// To be there by a time, when to set off is the answer.
    var showsStart = false
    var clock: @Sendable () -> Date = { .now }
    /// The moment live times are read at.
    var seen: @Sendable () -> Date = { .now }
    @Environment(\.dynamicTypeSize) private var typeSize

    private var stacked: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    if tag != nil || option.impact != nil { badges }
                    // Stacked, the minutes come before the wrapped times, where they are seen first.
                    if stacked { total }
                    RouteStrip(option: option, skateName: skateName)
                    if option.kind == .transit { times } else { street }
                }
                if !stacked {
                    Spacer(minLength: 0)
                    total
                }
            }
            // Under both columns, so a short reason stays on one line.
            if let note, !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The tag first, so VoiceOver reads it before the way. It stops growing at the first accessibility size, so
    /// "Recommended" never breaks mid-word on a phone.
    private var badges: some View {
        (stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(WrappingRow(spacing: 6))) {
            if let tag {
                Text(tag.rawValue).font(.caption.weight(.bold)).foregroundStyle(tag == .recommended ? Color.ember : Color.ink)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            if let impact = option.impact {
                Label(impact.label, systemImage: "exclamationmark.triangle.fill").font(.caption.weight(.bold)).foregroundStyle(Color.caution)
            }
        }
    }

    /// Checked against the clock, so a live time turns into its own timetable time or an estimate on screen.
    private var times: some View {
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            let times = RouteTimes(option, live: live, now: clock(), seen: seen())
            VStack(alignment: .leading, spacing: 2) {
                Text(times.first).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                if let detail = times.detail {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if times.live { LiveMark(label: "").accessibilityHidden(true) }
                        Text(detail)
                    }.font(.footnote).foregroundStyle(Color.quiet)
                }
                // Only when it matters: a short skate to the station rarely does.
                if let battery = option.battery, battery.oneWay.reach != .ok { arrival(battery) }
            }
            .monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
    }

    private var street: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(distance(option.kind == .walk ? option.walkMiles : option.skateMiles)).font(.subheadline.weight(.semibold))
            if let battery = option.battery { arrival(battery) }
            if let streets = option.roads?.brief, option.skateMiles > 0 { Text(streets).font(.footnote).foregroundStyle(Color.quiet) }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func arrival(_ battery: ModePlan) -> some View {
        Text(battery.arrivalLabel).font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(battery.oneWay.reach.color)
            .contentTransition(.numericText(value: Double(battery.oneWay.middle)))
            .accessibilityLabel("\(battery.oneWay.spoken), \(battery.name)")
    }

    private var total: some View {
        VStack(alignment: stacked ? .leading : .trailing, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(Int(option.minutes.rounded()))").font(.system(.title, design: .rounded).bold()).monospacedDigit()
                    .contentTransition(.numericText(value: option.minutes))
                Text("min").font(.footnote.weight(.semibold)).foregroundStyle(Color.quiet)
            }
            if showsStart {
                Text("Leave " + RegionClock.time(updated, in: option.zone, phone: option.zone)).font(.footnote.weight(.semibold)).monospacedDigit()
            }
            if let arrive = PlanView.arrival(option, at: updated, phone: option.zone) {
                Text(stacked || showsStart ? arrive : arrive.replacingOccurrences(of: "Arrive ", with: "")).font(.footnote).monospacedDigit()
                    .foregroundStyle(Color.quiet).accessibilityLabel(arrive)
            }
        }.fixedSize(horizontal: !stacked, vertical: true)
    }
}

/// The way in icons, in order: skate 8, the 6, skate 7. It wraps when a long trip doesn't fit.
struct RouteStrip: View {
    let option: TripOption
    var skateName = "Skate"

    private enum Piece { case move(TransitMove), ride(TransitRide) }
    private var pieces: [Piece] {
        option.itinerary.steps.compactMap { step in
            switch step {
            case .ride(let ride): .ride(ride)
            case .move(let move): !move.inStation && move.minutes >= 0.8 ? .move(move) : nil
            }
        }
    }

    var body: some View {
        WrappingRow(spacing: 5) {
            ForEach(Array(pieces.enumerated()), id: \.offset) { index, piece in
                // The chevron travels with the piece after it, so no row starts with one.
                HStack(spacing: 5) {
                    if index > 0 { Image(systemName: "chevron.compact.right").font(.caption).foregroundStyle(Color.quiet.opacity(0.6)).accessibilityHidden(true) }
                    switch piece {
                    case .ride(let ride):
                        HStack(spacing: 4) {
                            Image(systemName: ride.bus ? "bus.fill" : "tram.fill").font(.footnote).foregroundStyle(Color.quiet).accessibilityHidden(true)
                            LineBadge(ride: ride)
                        }
                    case .move(let move):
                        HStack(alignment: .lastTextBaseline, spacing: 1) {
                            Image(systemName: move.walking ? "figure.walk" : "skateboard.fill").font(.body.weight(.semibold))
                                .foregroundStyle(move.walking ? Color.ink : Color.ember)
                            if option.kind == .transit {
                                Text("\(move.shownMinutes)").font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(Color.quiet)
                            }
                        }.frame(minHeight: 26).accessibilityElement().accessibilityLabel("\(move.walking ? "Walk" : "Skate") \(move.shownMinutes) minute\(move.shownMinutes == 1 ? "" : "s")")
                    }
                }
            }
            if option.kind == .skate { Text(skateName).font(.headline) }
            if option.kind == .walk { Text("Walk").font(.headline) }
        }.dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// The chosen way, step by step: get to the station, which train to take and when, where to get off.
struct RouteSteps: View {
    let option: TripOption
    let live: LiveTransit
    let distance: (Double) -> String
    let destination: String
    var clock: @Sendable () -> Date = { .now }
    /// The moment live times are read at.
    var seen: @Sendable () -> Date = { .now }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(option.itinerary.steps.enumerated()), id: \.offset) { index, step in
                let isLast = index == option.itinerary.steps.count - 1
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 0) {
                        icon(step).dynamicTypeSize(...DynamicTypeSize.xxLarge).frame(width: 26, height: 26)
                        if !isLast { Capsule().fill(tint(step)).frame(width: 3).frame(minHeight: 14, maxHeight: .infinity).padding(.vertical, 3) }
                    }.accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        if case .ride(let ride) = step {
                            if option.itinerary.rides.first == ride {
                                // The row above already says when it leaves and from where.
                                Text("Take the \(ride.line) \(ride.way)").font(.subheadline.weight(.semibold))
                                Text(Self.ridden(ride)).font(.footnote).foregroundStyle(Color.quiet)
                            } else {
                                // The time and its source age together: an old live time turns into its timetable time or
                                // an estimate on screen, not only at the next plan.
                                TimelineView(.periodic(from: .now, by: 30)) { _ in
                                    let words = Self.change(ride, seen: seen())
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(words.title).font(.subheadline.weight(.semibold))
                                        Text(words.detail).font(.footnote).foregroundStyle(Color.quiet)
                                    }
                                }
                            }
                            Text(PlanStep.getOff(ride)).font(.subheadline.weight(.semibold))
                            if ride.approximatePath {
                                Label(PlanStep.approximate, systemImage: "scribble").font(.footnote).foregroundStyle(Color.quiet)
                            }
                        } else if case .move(let move) = step {
                            Text(title(move, isLast)).font(.subheadline.weight(.semibold))
                            if index > 0, case .ride(let ride) = option.itinerary.steps[index - 1],
                               let exit = TripLeg.exitWords(move.entrance, station: ride.to.spot) {
                                Text(exit).font(.footnote).foregroundStyle(Color.quiet)
                            }
                            if index == 0 {
                                TimelineView(.periodic(from: .now, by: 15)) { _ in
                                    Text([Self.leave(option, live: live, now: clock(), seen: seen()), detail(move)].compactMap { $0 }.joined(separator: " · "))
                                        .font(.footnote).foregroundStyle(Color.quiet)
                                }
                            } else {
                                Text(detail(move)).font(.footnote).foregroundStyle(Color.quiet)
                            }
                        }
                    }.padding(.top, 3).padding(.bottom, isLast ? 0 : 12).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            }
            if option.draft.extraFares > 0 {
                Text("Needs \(option.draft.extraFares + 1) fares.").font(.footnote).foregroundStyle(Color.quiet).padding(.top, 8)
            }
        }.multilineTextAlignment(.leading)
    }

    @ViewBuilder private func icon(_ step: TransitStep) -> some View {
        switch step {
        case .ride(let ride): Image(systemName: ride.bus ? "bus.fill" : "tram.fill").font(.footnote.weight(.bold)).foregroundStyle(Color.ink)
        case .move(let move):
            Image(systemName: move.inStation ? "arrow.triangle.swap" : move.walking ? "figure.walk" : "skateboard.fill")
                .font(.footnote.weight(.bold)).foregroundStyle(move.walking || move.inStation ? Color.ink : Color.ember)
        }
    }
    private func tint(_ step: TransitStep) -> Color {
        switch step {
        case .ride: Color.quiet
        case .move(let move): move.walking || move.inStation ? .white.opacity(0.2) : Color.ember.opacity(0.6)
        }
    }
    private func title(_ move: TransitMove, _ isLast: Bool) -> String {
        move.inStation ? "Change at \(move.toward)"
            : "\(move.walking ? "Walk" : "Skate") to \(isLast || move.toward.isEmpty ? destination : move.toward)"
    }
    /// "Leave now" or "Leave by 1:38 AM", for the first departure in the row above. Nil when no run is known.
    static func leave(_ option: TripOption, live: LiveTransit, now: Date, seen: Date? = nil) -> String? {
        guard let first = TripTiming.plan(option, live: live, now: now, seen: seen), let leave = first.leaveBy, let run = first.board.departures.first else { return nil }
        guard leave.timeIntervalSince(now) >= 60 else { return "Leave now" }
        let about = TripTiming.age(run, now: seen ?? now) == nil ? "" : "about "
        return "Leave by \(about)\(RegionClock.time(leave, in: first.ride.zone, now: now, phone: first.ride.zone))"
    }
    nonisolated private static func ridden(_ ride: TransitRide) -> String { "\(Int(ride.minutes.rounded())) min ride" }
    /// The train or bus to change to. Its time and where that comes from are read at one moment, `seen`: a trip that starts
    /// in a while is timed from the feeds as they are now.
    nonisolated static func change(_ ride: TransitRide, seen: Date) -> (title: String, detail: String) {
        (PlanStep.board(ride, now: seen), rideDetail(ride, now: seen))
    }
    /// "Scheduled · 12 min ride", "Live · 2 min ago · 12 min ride", or the usual gap when no run is known.
    nonisolated private static func rideDetail(_ ride: TransitRide, now: Date) -> String {
        let ridden = Self.ridden(ride)
        // No run to name: the time is an estimate, and no frequency is made up from one wait.
        guard let source = PlanStep.source(ride, now: now) else { return "Estimated · \(ridden)" }
        return "\(source) · \(ridden)"
    }
    private func detail(_ move: TransitMove) -> String {
        let total = move.shownMinutes
        if move.inStation { return "\(total) min" }
        // A straight-line guess says so: its time is an estimate and the trip has no turns for it (delta audit R1).
        return "\(distance(move.miles)), \(total) min" + (move.straightGuess ? ", estimated, no turns" : "")
    }
}

/// The skating's surface and street mix, for the chosen way.
struct RoadDetails: View {
    let road: RoadScore
    let quality: RouteQuality
    let distance: (Double) -> String
    var smoothest = false
    /// Another way there exists, so rough pavement can point to it.
    var transit = false
    /// What the traffic is like and how much of the route that covers.
    var traffic: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let advice = road.advice(transit: transit, distance: distance)
        let stacked = typeSize.isAccessibilitySize
        let badges = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(WrappingRow(spacing: 6))
        VStack(alignment: .leading, spacing: 8) {
            StreetMixBar(quality: quality, coverage: road.coverage)
            // Right under the bar, because the colors mean nothing without it.
            StreetMixLegend(quality: quality, coverage: road.coverage)
            badges {
                RoadBadge(road: road)
                if smoothest {
                    Text("Smoothest").font(.caption.weight(.semibold)).foregroundStyle(.mint)
                        .fixedSize(horizontal: !stacked, vertical: true)
                }
            }
            if let traffic { Text(traffic).font(.footnote).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true) }
            if let advice {
                Label(advice, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.semibold))
                    .foregroundStyle(road.grade == .rough ? Reach.short.color : Color.caution).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([road.spoken(quality), traffic, smoothest ? "Smoothest." : nil, advice].compactMap { $0 }.joined(separator: " "))
        .accessibilityIdentifier("roadQuality")
    }
}

/// The local rule and the riding risk, in one quiet line that is always on screen. A tap shows all of it.
struct RidingCaption: View {
    let short: String
    let full: String
    @State private var reading = false

    var body: some View {
        Button { reading = true } label: {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "info.circle").accessibilityHidden(true)
                Text(short).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption).foregroundStyle(Color.quiet)
            .frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle().inset(by: -6))
        }
        // It stays under Start at every size, so it can't grow until it covers the routes. A tap shows it all, full size.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .buttonStyle(.plain)
        .accessibilityHint("Shows the whole notice.")
        .accessibilityIdentifier("planRidingNotice")
        .alert("Before you ride", isPresented: $reading) {
            Button("Close", role: .cancel) {}
        } message: { Text(full) }
    }
}
