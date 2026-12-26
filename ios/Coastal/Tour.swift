import SwiftUI

/// What Coastal can do, one screen each. Shown once to a new rider, and again from Garage whenever they like.
enum TourStep: Int, CaseIterable, Identifiable {
    case board, plan, rides, wheels, pair

    static let seenKey = "tourSeen"
    static let pairing = ["Turn on the board.", "Press its power button 5 times.", "Tap Connect, then Pair."]
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .board: "Your board at a glance"
        case .plan: "See if you’ll make it"
        case .rides: "Look back on every ride"
        case .wheels: "Set your wheels"
        case .pair: "Pair in three steps"
        }
    }
    var text: String {
        switch self {
        case .board: "Charge, miles left and ride mode, on your iPhone and Apple Watch."
        case .plan: "Skate, train or bus, with the battery you’ll arrive with. Save Home and Work for one-tap trips."
        case .rides: "Tap Start ride. Turn on GPS speed to add the map."
        case .wheels: "Add your wheel and pulley sizes, so speed and distance are right."
        case .pair: Self.pairing.joined(separator: " ")
        }
    }
}

struct TourView: View {
    /// The last button, named after what happens next.
    let done: String
    let finish: () -> Void
    @State private var step = TourStep.board
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip", action: finish).foregroundStyle(Color.quiet).frame(minWidth: 44, minHeight: 44)
                    .opacity(step == .pair ? 0 : 1).disabled(step == .pair).accessibilityHidden(step == .pair)
            }.padding(.horizontal, 20)
            TabView(selection: $step) {
                ForEach(TourStep.allCases) { step in page(step).tag(step) }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            HStack(spacing: 8) {
                ForEach(TourStep.allCases) { item in
                    Capsule().fill(item == step ? Color.ink : Color.ink.opacity(0.25)).frame(width: item == step ? 20 : 8, height: 8)
                }
            }
            .padding(.vertical, 12).accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(step.rawValue + 1) of \(TourStep.allCases.count)")
            Button(action: next) { Text(step == .pair ? done : "Next").primaryAction() }
                .buttonStyle(.plain).padding(.horizontal, 20).padding(.bottom, 12).accessibilityIdentifier("tourNext")
        }
        .background(Color.road.ignoresSafeArea()).preferredColorScheme(.dark)
        .sensoryFeedback(.selection, trigger: step)
    }

    private func next() {
        guard let following = TourStep(rawValue: step.rawValue + 1) else { return finish() }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { step = following }
        AccessibilityNotification.ScreenChanged().post()
    }

    private func page(_ item: TourStep) -> some View {
        ScrollView {
            VStack(spacing: 24) {
                art(item, moving: item == step && scene == .active && !reduceMotion)
                    .containerRelativeFrame(.vertical) { height, _ in min(320, max(150, height * 0.55)) }
                    .frame(maxWidth: .infinity).accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text(item.title).font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
                    if item == .pair { pairing } else { Text(item.text).font(.title3).foregroundStyle(Color.quiet) }
                }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 24).padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var pairing: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(TourStep.pairing.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)").fontWeight(.bold).foregroundStyle(Color.ember).monospacedDigit()
                    Text(TourStep.pairing[index]).foregroundStyle(Color.quiet).multilineTextAlignment(.leading)
                }.accessibilityElement(children: .combine)
            }
        }.font(.title3)
    }

    @ViewBuilder private func art(_ item: TourStep, moving: Bool) -> some View {
        switch item {
        case .board:
            VStack(spacing: 16) {
                BoardStage()
                BatteryTrail(charge: 82, arrival: nil, reserve: 15).frame(maxWidth: 240)
            }
        case .plan: TourRoute(places: true)
        case .rides: TourRoute(places: false)
        case .wheels: HubDetail(setup: Setup(model: .miniS), color: .orange).padding(24)
        case .pair: PowerPress(moving: moving, size: 110)
        }
    }
}

/// A route on plain streets. Drawn, so it shows no real place.
private struct TourRoute: View {
    /// A trip from home to work, or a finished ride with its numbers.
    let places: Bool

    var body: some View {
        ZStack {
            Canvas { context, size in
                var streets = Path()
                for part in 1..<6 {
                    let across = size.width * Double(part) / 6, down = size.height * Double(part) / 6
                    streets.move(to: CGPoint(x: across, y: 0)); streets.addLine(to: CGPoint(x: across - size.width * 0.08, y: size.height))
                    streets.move(to: CGPoint(x: 0, y: down)); streets.addLine(to: CGPoint(x: size.width, y: down + size.height * 0.05))
                }
                context.stroke(streets, with: .color(.line), lineWidth: 3)
                let points = line.map { at($0, size) }
                var route = Path()
                route.addLines(points)
                context.stroke(route, with: .color(.ember), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            }
            GeometryReader { space in
                mark(places ? "house.fill" : "circle.fill").position(at(line[0], space.size))
                mark(places ? "briefcase.fill" : "flag.fill").position(at(line[line.count - 1], space.size))
            }
        }
        .background(Color.surface).clipShape(RoundedRectangle(cornerRadius: 22)).overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.line))
        .overlay(alignment: .bottomLeading) {
            Label(places ? "68% on arrival" : "4.2 mi · 21 min", systemImage: places ? "battery.75percent" : "checkmark.circle.fill")
                .font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit().dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal, 12).padding(.vertical, 8).background(Color.raised, in: Capsule()).padding(12)
        }
    }

    /// The corners it turns at, as street numbers from the left and from the top.
    private var line: [CGPoint] {
        let turns: [(across: Double, down: Double)] = places
            ? [(1, 1), (2, 1), (2, 3), (4, 3), (4, 4), (5, 4)] : [(1, 3), (1, 1), (3, 1), (3, 2), (5, 2), (5, 4)]
        return turns.map { Self.corner(across: $0.across, down: $0.down) }
    }

    /// Where two of the slanted streets drawn above cross.
    private static func corner(across: Double, down: Double) -> CGPoint {
        let x = (across - 0.08 * down) / 6 / 1.004
        return CGPoint(x: x, y: down / 6 + 0.05 * x)
    }

    private func at(_ point: CGPoint, _ size: CGSize) -> CGPoint { CGPoint(x: size.width * point.x, y: size.height * point.y) }

    private func mark(_ icon: String) -> some View {
        Image(systemName: icon).font(.system(size: 15, weight: .bold)).foregroundStyle(Color.road)
            .frame(width: 34, height: 34).background(Color.ink, in: Circle())
    }
}

/// Opens the tour once for a rider who has agreed and has no board or rides yet.
struct FirstTour: ViewModifier {
    let session: BoardSession
    /// The rider has agreed, and nothing else covers the tabs.
    let ready: Bool
    /// Goes up when the terms close, for a rider who agreed there instead of on the first screen.
    let termsClosed: Int
    /// Leaves the rider on Board, where Connect is.
    let finished: () -> Void
    @AppStorage(TourStep.seenKey) private var seen = false
    @State private var showing = false
    @State private var shown = false

    static func isNew(_ prefs: Preferences, savedBoard: UUID?) -> Bool {
        savedBoard == nil && prefs.rides.isEmpty && prefs.profiles.allSatisfy(\.isDraft)
    }

    private func offer() {
        guard ready, !shown else { return }
        showing = Self.forced || (!seen && !Self.skipped && Self.isNew(session.prefs, savedBoard: session.savedID))
        shown = showing
    }

    func body(content: Content) -> some View {
        content
            .onAppear(perform: offer)
            .onChange(of: termsClosed) { offer() }
            .sheet(isPresented: $showing, onDismiss: { seen = true }) {
                TourView(done: "Go to Board") {
                    showing = false
                    finished()
                }.sessionAlerts(session)
            }
    }

    #if DEBUG
    private static let arguments = Set(ProcessInfo.processInfo.arguments)
    /// A test of the first run is a new rider, whatever an earlier test left behind.
    private static let forced = !arguments.isDisjoint(with: ["-tour", "-first-run"])
    /// Tests of other screens start past the first run.
    private static let skipped = !arguments.isDisjoint(with: ["-skip-first-run", "-plan", "-demo", "-demo-model"])
    #else
    private static let forced = false, skipped = false
    #endif
}
