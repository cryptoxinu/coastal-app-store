import SwiftUI

/// Everything the trip screen leaves out: every step, the turns still ahead, other ways, and where the times come from.
struct TripStepsView: View {
    let guide: TripGuide
    let trips: TripSession
    let session: BoardSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private var large: Bool { typeSize.isAccessibilitySize }
    private var metric: Bool { session.prefs.metric }
    private var zone: TimeZone { guide.legs.compactMap(\.ride).first?.zone ?? .current }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 15)) { _ in
                let now = guide.now
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(guide.legs.enumerated()), id: \.element.id) { index, leg in step(leg, index, now) }
                        }
                        if guide.canSwitch { otherWays(now) }
                        footer(now)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }
            }
            .background(Color.road.ignoresSafeArea())
            .navigationTitle("Steps").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(Color.ink) } }
        }
        .presentationDetents(large ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark).solidTitle()
    }

    // MARK: Steps

    @ViewBuilder private func step(_ leg: TripLeg, _ index: Int, _ now: Date) -> some View {
        let done = index < guide.index, current = index == guide.index
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                LegIcon(leg: leg, size: 32).frame(width: large ? nil : 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(leg.title).font(.headline)
                    if let detail = detail(leg, index, now) { Text(detail).font(.subheadline).foregroundStyle(Color.quiet) }
                    if let getOff = leg.getOff { Text(getOff).font(.subheadline.weight(.semibold)) }
                }
                .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if done { Image(systemName: "checkmark").font(.headline).foregroundStyle(Color.quiet) }
            }
            .padding(.vertical, 14)
            .opacity(done ? 0.55 : 1)
            .accessibilityElement(children: .combine)
            .accessibilityValue(done ? "Done" : current ? "Current step" : "")
            if current { turns }
            Divider()
        }
    }

    private func detail(_ leg: TripLeg, _ index: Int, _ now: Date) -> String? {
        guard let ride = leg.ride else { return [leg.exit, TripGuideView.length(leg, metric: metric)].compactMap { $0 }.joined(separator: " · ") }
        if index == guide.index { return guide.shownArrival(now: now).map { TripGuideView.rideTimes($0, now: now, in: ride.zone, phone: ride.zone).text } }
        guard index > guide.index, let board = guide.board(for: index, now: now) else { return nil }
        return TripGuideView.departures(board, ride: ride, now: now, phone: ride.zone) ?? "No times known"
    }

    /// Meters from each turn to the one after it, starting where the rider is.
    static func gaps(_ along: [Double], from start: Double) -> [Double] {
        zip(along, [start] + along).map { $0 - $1 }
    }

    /// The turns still ahead on this street, in Apple's words.
    @ViewBuilder private var turns: some View {
        if let follower = trips.follower {
            let ahead = follower.cues.filter { $0.along > follower.along }
            let gaps = Self.gaps(ahead.map(\.along), from: follower.along)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(zip(ahead, gaps)), id: \.0.ordinal) { cue, gap in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Image(systemName: cue.turn.symbol).font(.headline).frame(width: large ? nil : 44).accessibilityHidden(true)
                        Text(cue.text).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text(TurnWords.distance(gap, metric: metric)).foregroundStyle(Color.quiet).monospacedDigit()
                    }
                    .font(.subheadline).accessibilityElement(children: .combine)
                }
                ForEach(trips.followed?.notices ?? [], id: \.self) { Text($0).font(.footnote).foregroundStyle(Color.quiet) }
            }
            .padding(.bottom, 14)
        }
    }

    // MARK: Other ways

    private func otherWays(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Other ways").font(.title3.bold()).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            ForEach(guide.alternatives) { other in
                otherWay(other, TripTiming.plan(other, live: guide.live, now: now), now)
                Divider()
            }
        }
    }

    private func otherWay(_ other: TripOption, _ first: (ride: TransitRide, board: TripTiming.Board, leaveBy: Date?)?, _ now: Date) -> some View {
        Button {
            trips.choose(other, routes: other.followRoutes)
            dismiss()
        } label: {
            // At accessibility sizes the lines, the first time with its source and the minutes stack, so none is cut off.
            (large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))) {
                VStack(alignment: .leading, spacing: 6) {
                    WrappingRow(spacing: 8) {
                        // Two ways can share lines and differ only in skating or walking to them.
                        Image(systemName: other.skateMiles > 0 ? "skateboard.fill" : "figure.walk").font(.subheadline.weight(.bold))
                        ForEach(Array(other.rides.enumerated()), id: \.offset) { _, ride in LineBadge(ride: ride, size: 24) }
                    }
                    if let first, let times = TripGuideView.departures(first.board, ride: first.ride, now: now, phone: first.ride.zone) {
                        Text(times).font(.subheadline).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !large { Spacer(minLength: 8) }
                Text("\(Int(other.minutes.rounded())) min").font(.headline)
            }
            .monospacedDigit().foregroundStyle(Color.ink).multilineTextAlignment(.leading)
            .padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        // One element: the way, its lines, the first time with its source and the minutes.
        .accessibilityLabel(TripGuideView.otherWayLabel(other, first: first, now: now))
        .accessibilityHint("Switches the trip to this way")
        .accessibilityIdentifier("tripOtherWay")
    }

    // MARK: Small print

    @ViewBuilder private func footer(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if guide.recording, let arrival = trips.arrival(riding: session.active) { Text("Battery " + arrival.onArrival) }
            if let note = trips.watchNote { Text(note).accessibilityIdentifier("tripWatchNote") }
            if let zoned = guide.legs.contains(where: { $0.ride != nil }) ? RegionClock.zoneNote(at: now, in: zone) : nil { Text(zoned) }
            if let credit = TripGuideView.timesFooter(guide.legs.compactMap(\.ride), live: guide.hasCurrentPredictions(at: now)) { Text(credit) }
        }
        .font(.footnote).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
    }
}
