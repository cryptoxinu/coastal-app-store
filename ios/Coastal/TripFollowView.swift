import SwiftUI

/// The next turn, read at arm's length: the arrow, how far, and the street. It is solid, so no street shows through.
/// Off route it says the way back, with nothing to choose while skating (S22).
struct TurnBanner: View {
    let trips: TripSession
    let metric: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var number: CGFloat = 48
    @ScaledMetric(relativeTo: .largeTitle) private var arrow: CGFloat = 54
    @Environment(\.dynamicTypeSize) private var typeSize

    private var state: TripAttributes.ContentState { trips.state }
    private var turning: Bool { state.phase == .turn }
    private var warns: Bool { state.phase == .offRoute || state.phase == .paused }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))) {
                Image(systemName: state.symbol).font(.system(size: min(turning ? arrow : arrow * 0.6, 72), weight: .bold))
                    .foregroundStyle(warns ? Color.caution : Color.ink).frame(minWidth: 60)
                VStack(alignment: .leading, spacing: 0) {
                    if let distance = state.distance {
                        Text(distance).font(.system(size: min(number, 72), weight: .bold, design: .rounded)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Text(Self.street(state.text, turning: turning)).font(.title2.weight(.semibold))
                    if state.phase == .offRoute { wayBack }
                    if let status = trips.status {
                        Text(status).font(.headline).foregroundStyle(trips.problem == nil ? Color.quiet : Color.caution).padding(.top, 2)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            if turning, let follower = trips.follower, let then = Self.then(follower) {
                Divider().overlay(Color.line)
                HStack(spacing: 10) {
                    Text("Then")
                    Image(systemName: then.turn.symbol)
                }
                .font(.title3.weight(.bold)).padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.ink)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        // The street alone is shown. VoiceOver reads the whole instruction.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("turnBanner")
    }

    /// Coastal finds a new route on its own. Until it has one, or when it may not ask yet, this points back to the route.
    @ViewBuilder private var wayBack: some View {
        if let back = Self.back(trips, metric: metric) { Text(back).font(.headline).padding(.top, 2) }
        if case .failed(let text) = trips.recovery.state { Text(text).font(.subheadline).foregroundStyle(Color.quiet) }
    }

    private var spoken: String {
        var parts = [state.distance, state.text].compactMap { $0 }
        if state.phase == .offRoute {
            parts += [Self.back(trips, metric: metric)].compactMap { $0 }
            if case .failed(let text) = trips.recovery.state { parts.append(text) }
        }
        if turning, let follower = trips.follower, let then = Self.then(follower) { parts.append("Then \(then.turn.name.lowercased())") }
        return (parts + [trips.status].compactMap { $0 }).joined(separator: ". ")
    }

    static func back(_ trips: TripSession, metric: Bool) -> String? {
        if trips.recovery.state == .loading { return "Rerouting…" }
        return trips.rejoin.map { "Route is \(TurnWords.distance($0.meters, metric: metric)) \($0.heading)" }
    }

    /// "Kent Ave" from "Turn left onto Kent Ave": the arrow already says which way. Any other instruction stays whole.
    nonisolated static func street(_ text: String, turning: Bool) -> String {
        guard turning, text.hasPrefix("Turn "), let onto = text.range(of: " onto ") else { return text }
        let name = text[onto.upperBound...]
        return name.isEmpty ? text : String(name)
    }

    /// Two turns this close are one move for a rider, so the second is shown with the first.
    nonisolated static let thenMeters = 90.0

    /// The turn right after the next one. Nil when there is room to see it coming.
    nonisolated static func then(_ follower: RouteFollower) -> RouteCue? {
        guard let next = follower.next, next.turn != .arrive,
              let after = follower.cues.first(where: { $0.along > next.along && $0.turn != .straight }),
              after.turn != .arrive, after.along - next.along <= thenMeters else { return nil }
        return after
    }
}

/// How to navigate, when a trip starts. The last pick has the check mark, and every choice is one tap.
struct NavigatorChooser: View {
    let preferred: Navigator
    let coast: String
    let maps: DirectionsHandoff?
    let google: DirectionsHandoff?
    let pick: (Navigator) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Scrolls when larger text makes the rows taller than the sheet.
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Navigate with").font(.title2.bold()).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
                row(.coast, "Coastal", coast).accessibilityIdentifier("followInCoastal")
                if maps != nil {
                    Divider()
                    row(.apple, "Apple Maps", "May pick other streets").accessibilityIdentifier("openInMaps")
                }
                if google != nil {
                    Divider()
                    row(.google, "Google Maps", "May pick other streets").accessibilityIdentifier("openInGoogle")
                }
            }
            .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(google == nil ? 250 : 325), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.surface)
        .preferredColorScheme(.dark)
    }

    private func row(_ navigator: Navigator, _ title: String, _ detail: String) -> some View {
        let chosen = navigator == preferred
        return Button {
            dismiss()
            pick(navigator)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if chosen { Image(systemName: "checkmark").font(.headline).foregroundStyle(Color.ember).accessibilityHidden(true) }
            }
            .foregroundStyle(Color.ink)
            .padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A planned trip waiting for the rider to pick who navigates.
struct TripStart: Identifiable {
    let guide: TripGuide
    let routes: [Int: FrozenRoute]
    /// Runs just before the trip starts: the plan's promise must exist before the guide claims a ride already
    /// recording, or that ride's leg binding is lost (Release20-Plan M1).
    var onStart: (() -> Void)?
    var id: UUID { guide.id }

    /// Start: the promise, then the trip in Coastal. The app picked for other trips' Maps button stays as it was.
    @MainActor func begin(in trips: TripSession) {
        onStart?()
        trips.start(guide, routes: routes, navigator: .coast, remembers: false)
    }

    /// After the pick: the promise, then the trip, which may claim or start the first skate leg's ride.
    @MainActor func begin(in trips: TripSession, choosing navigator: Navigator, opener: any MapsOpening) async {
        onStart?()
        await trips.start(guide, routes: routes, choosing: navigator, opener: opener)
    }
}

extension View {
    /// Shows who can navigate. The trip opens once the sheet has gone, so its full-screen cover can show.
    func tripChooser(_ start: Binding<TripStart?>, session: BoardSession) -> some View {
        modifier(TripChooser(start: start, session: session))
    }
}

private struct TripChooser: ViewModifier {
    @Binding var start: TripStart?
    let session: BoardSession
    @Environment(TripSession.self) private var trips
    @State private var picked: Navigator?
    @State private var chosen: TripStart?

    func body(content: Content) -> some View {
        content.sheet(item: $start, onDismiss: begin) { start in
            let choices = trips.choices(start.guide, routes: start.routes, opener: SystemMapsOpener())
            NavigatorChooser(preferred: choices.preferred, coast: choices.coast, maps: choices.maps, google: choices.google) { navigator in
                chosen = start
                picked = navigator
            }
            .sessionAlerts(session)
        }
    }

    private func begin() {
        guard let chosen, let picked else { return }
        self.chosen = nil
        self.picked = nil
        Task { await chosen.begin(in: trips, choosing: picked, opener: SystemMapsOpener()) }
    }
}
