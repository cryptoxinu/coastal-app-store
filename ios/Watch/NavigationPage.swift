import SwiftUI

/// The followed trip on the wrist: the next turn, the train, or one honest line when there is neither.
/// Nothing is planned on the Watch. Everything comes from the phone.
struct NavigationPage: View {
    let nav: WatchNav
    let accent: Color
    let dimmed: Bool

    var body: some View {
        // Redrawn when the turn's distance ages, as a departure counts down and when the train's times expire.
        TimelineView(.explicit(nav.redraws(from: .now))) { context in
            NavigationFace(face: nav.face(at: context.date), accent: accent, dimmed: dimmed)
        }
    }
}

struct NavigationFace: View {
    let face: WatchNav.Face
    let accent: Color
    /// The display itself, not the workout: a dimmed screen never fills with color, with or without one.
    let dimmed: Bool

    /// The page fills with color for the two moments to act: the turn and the stop to get off at.
    private var acting: Bool {
        guard !dimmed else { return false }
        return switch face {
        case .turn(let turn): turn.near
        case .ride(let ride): ride.stage == .getOff
        case .notice: false
        }
    }

    var body: some View {
        // Laid out on the whole display, as the speed face is. The paged view's safe area wastes a third of a small one.
        GeometryReader { geometry in
            let layout = NavLayout(display: geometry.size)
            let colors = NavColors(accent: accent, acting: acting, dimmed: dimmed)
            ZStack {
                acting ? colors.accent : Color.black
                switch face {
                case .turn(let turn): TurnFace(turn: turn, layout: layout, colors: colors)
                case .ride(let ride): RideFace(ride: ride, layout: layout, colors: colors)
                case .notice(let notice): NoticeFace(notice: notice, layout: layout, colors: colors)
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// Sizes that follow the display: 162 points across on 40 mm, 205 and up on 49 mm.
struct NavLayout {
    let scale: CGFloat
    init(display: CGSize) { scale = display.width / 162 }

    /// The number each page leads with.
    var lead: CGFloat { 46 * scale }
    var unit: CGFloat { 22 * scale }
    /// Clear of the display's round corners, and of the page dots on the right.
    var edges: EdgeInsets { EdgeInsets(top: 10 * scale, leading: 10 * scale, bottom: 14 * scale, trailing: 12 * scale) }
    /// Below the clock.
    var belowClock: CGFloat { 30 * scale }
}

/// Black and white, with the rider's accent for what is happening now.
struct NavColors {
    let accent: Color
    let ink: Color
    let quiet: Color
    /// What fills as the turn comes closer.
    let bar: Color
    let track: Color
    let caution: Color
    let badgeText: Color

    init(accent: Color, acting: Bool, dimmed: Bool) {
        // White on white would hide the clock, so a white accent acts in orange.
        self.accent = acting && accent == .white ? WatchAccent.orange.color : accent
        ink = acting ? .black : dimmed ? Color(white: 0.85) : .white
        quiet = acting ? Color.black.opacity(0.75) : Color(white: dimmed ? 0.55 : 0.7)
        bar = acting ? .black : dimmed ? Color(white: 0.55) : accent
        track = acting ? Color.black.opacity(0.25) : Color.white.opacity(dimmed ? 0.12 : 0.2)
        badgeText = acting ? self.accent : .black
        caution = acting ? .black : dimmed ? Color(white: 0.7) : Color(red: 1, green: 0.839, blue: 0.039)
    }
}

/// A number and its unit, the page's lead.
struct LeadNumber: View {
    let amount: String
    let unit: String?
    let layout: NavLayout
    let color: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4 * layout.scale) {
            Text(amount).font(.system(size: layout.lead, weight: .bold, design: .rounded)).monospacedDigit()
            if let unit, !unit.isEmpty { Text(unit).font(.system(size: layout.unit, weight: .bold, design: .rounded)) }
        }
        .foregroundStyle(color)
        .lineLimit(1).minimumScaleFactor(0.5)
        // The font's own line is taller than its digits.
        .frame(height: layout.lead * 0.92)
    }
}

/// Which way, how far, which street. The arrow takes whatever height the words leave.
private struct TurnFace: View {
    let turn: WatchNav.Turn
    let layout: NavLayout
    let colors: NavColors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 0) {
                TurnArrow(maneuver: turn.maneuver).fill(colors.ink)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 96 * layout.scale, maxHeight: 96 * layout.scale, alignment: .topLeading)
                Spacer(minLength: 8 * layout.scale)
                if let then = turn.then {
                    VStack(spacing: 2 * layout.scale) {
                        Text("Then").font(.system(size: 13 * layout.scale, weight: .semibold))
                        TurnArrow(maneuver: then).fill(colors.quiet).frame(width: 30 * layout.scale, height: 30 * layout.scale)
                    }
                    .foregroundStyle(colors.quiet)
                }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
            LeadNumber(amount: turn.amount, unit: turn.unit, layout: layout, color: colors.ink)
                .padding(.top, 2 * layout.scale)
            ApproachBar(share: turn.approach, colors: colors).frame(height: 5 * layout.scale)
                .padding(.top, 2 * layout.scale).padding(.bottom, 5 * layout.scale)
            Text(turn.place).font(.title3.weight(.semibold)).foregroundStyle(colors.ink)
                .lineLimit(2).minimumScaleFactor(0.5).layoutPriority(1)
            if let note = turn.note { NavNote(text: note, colors: colors) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(layout.edges)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(turn.spoken)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("navTurn")
    }
}

/// Fills over the last stretch before the turn, and is empty while the turn is far.
private struct ApproachBar: View {
    let share: Double
    let colors: NavColors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(colors.track)
                if share > 0 {
                    Capsule().fill(colors.bar).frame(width: max(geometry.size.height, geometry.size.width * share))
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: share)
    }
}

/// The phone's one line about the trip, such as "Rerouting".
private struct NavNote: View {
    let text: String
    let colors: NavColors

    var body: some View {
        Text(text).font(.footnote.weight(.medium)).foregroundStyle(colors.caution)
            .lineLimit(2).minimumScaleFactor(0.8)
            .accessibilityIdentifier("navStatus")
    }
}

/// Waiting: the line, the minutes and where to board. Aboard: the stop to get off at.
private struct RideFace: View {
    let ride: WatchNav.Ride
    let layout: NavLayout
    let colors: NavColors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Beside the clock, so a long line name takes nothing from the words below it.
            badge.frame(maxWidth: 100 * layout.scale, alignment: .leading)
            if let beside = ride.beside {
                Text(beside).font(.headline).foregroundStyle(ride.stage == .aboard ? colors.ink : colors.quiet)
                    .lineLimit(2).minimumScaleFactor(0.6)
                    // Clear of the page dots.
                    .padding(.trailing, 6 * layout.scale).padding(.top, 5 * layout.scale)
            }
            Spacer(minLength: 2 * layout.scale)
            switch ride.stage {
            case .board: waiting
            case .aboard: aboard
            case .getOff: gettingOff
            }
            if let note = ride.note { NavNote(text: note, colors: colors) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(layout.edges)
        // The badge is centered on the clock.
        .padding(.top, -2 * layout.scale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([ride.spoken, ride.note].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("navTransit")
    }

    private var waiting: some View {
        VStack(alignment: .leading, spacing: 0) {
            LeadNumber(amount: ride.lead, unit: ride.unit, layout: layout, color: ride.old ? colors.quiet : colors.ink)
            time
            Text(ride.stop ?? "").font(.title3.weight(.semibold)).foregroundStyle(colors.ink)
                .lineLimit(2).minimumScaleFactor(0.6).layoutPriority(1).padding(.top, 5 * layout.scale)
        }
    }

    private var aboard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Get off at").font(.footnote.weight(.medium)).foregroundStyle(colors.quiet)
            Text(ride.lead).font(.system(size: 30 * layout.scale, weight: .bold, design: .rounded)).foregroundStyle(colors.ink)
                .lineLimit(3).minimumScaleFactor(0.55)
            time.padding(.top, 3 * layout.scale)
        }
    }

    private var gettingOff: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(ride.lead).font(.system(size: 36 * layout.scale, weight: .heavy, design: .rounded)).foregroundStyle(colors.ink)
                .lineLimit(2).minimumScaleFactor(0.6)
            Text(ride.stop ?? "").font(.title3.weight(.semibold)).foregroundStyle(colors.ink)
                .lineLimit(2).minimumScaleFactor(0.7).padding(.top, 4 * layout.scale)
        }
    }

    @ViewBuilder private var time: some View {
        if let time = ride.time {
            Text(time).font(.footnote.weight(.medium)).foregroundStyle(colors.quiet).lineLimit(1).minimumScaleFactor(0.6)
        }
    }

    /// The line's name as a sign shows it. The packet has no route color, so none is guessed.
    private var badge: some View {
        Text(ride.line).font(.system(size: 17 * layout.scale, weight: .bold))
            .foregroundStyle(colors.badgeText).lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 7 * layout.scale)
            .frame(minWidth: 26 * layout.scale, minHeight: 26 * layout.scale)
            .background(colors.ink, in: Capsule())
    }
}

/// One symbol and a few words: arrived, paused, off route, on the way to the start.
struct NoticeFace: View {
    let notice: WatchNav.Notice
    let layout: NavLayout
    let colors: NavColors

    private var tint: Color {
        switch notice.mood {
        case .plain: colors.ink
        case .caution: colors.caution
        case .arrived: colors.bar
        }
    }

    var body: some View {
        VStack(spacing: 4 * layout.scale) {
            Image(systemName: notice.symbol).font(.system(size: (notice.mood == .arrived ? 64 : 46) * layout.scale, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.bottom, 4 * layout.scale)
            // A sentence, such as how to finish setup, is smaller than a word or two.
            Text(notice.title).font(notice.title.count > 24 ? .headline : .title2.weight(.bold)).foregroundStyle(colors.ink)
                .lineLimit(5).minimumScaleFactor(0.6)
            if let detail = notice.detail {
                Text(detail).font(.body).foregroundStyle(colors.quiet).lineLimit(3).minimumScaleFactor(0.7)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(layout.edges)
        .padding(.top, layout.belowClock - layout.edges.top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(notice.spoken)
        .accessibilityIdentifier("navNotice")
    }
}

/// The next turn in the corner beside the clock, on pages that show something else.
struct TurnCorner: View {
    let turn: WatchNav.Turn
    let scale: CGFloat
    let color: Color

    var body: some View {
        HStack(spacing: 3 * scale) {
            TurnArrow(maneuver: turn.maneuver).fill(color).frame(width: 17 * scale, height: 17 * scale)
            Text("\(turn.amount) \(turn.unit)").font(.system(size: 14 * scale, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(color)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Next turn")
        .accessibilityValue(turn.spoken)
    }
}
