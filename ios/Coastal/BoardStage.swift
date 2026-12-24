import SwiftUI

/// The board in its own light. Onboarding, connecting and the first moment on Board all show it here, in one place.
struct BoardStage: View {
    enum Signal { case none, spreading, closed }

    var setup = Setup(model: .miniS)
    var look = BoardLook.stock
    var color = WheelColor.charcoal
    var underside = false
    /// 1 is full brightness. A board that isn't there yet is darker.
    var light: Double = 1
    var signal = Signal.none
    /// Off when the screen can't be seen, and with Reduce Motion. The rings then stand still.
    var moving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            EllipticalGradient(colors: [Color.ink.opacity(0.22), Color.ink.opacity(0.08), .clear]).opacity(light).scaleEffect(1.1)
            SpreadingRings(moving: moving).opacity(signal == .spreading ? 1 : 0).padding(-20)
            Ellipse().stroke(Color.ink.opacity(0.8), lineWidth: 2).padding(4)
                .scaleEffect(signal == .closed || reduceMotion ? 1 : 1.25)
                .opacity(signal == .closed ? 1 : 0)
            BoardArtwork(setup: setup, underside: underside, look: look, color: color)
                .scaleEffect(0.86)
                .saturation(light)
                // Darkened, not see-through: the rings stay behind the board.
                .colorMultiply(Color(white: 0.3 + 0.7 * light))
        }
        .animation(.easeInOut(duration: 0.35), value: signal)
        .animation(.easeInOut(duration: 0.35), value: light)
        .accessibilityHidden(true)
    }
}

/// Soft rings that leave the board and fade. Three are always on their way.
private struct SpreadingRings: View {
    let moving: Bool
    private static let seconds = 3.6

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { clock in
            let turn = moving ? clock.date.timeIntervalSinceReferenceDate / Self.seconds : 0.2
            Canvas { context, size in
                for ring in 0..<3 {
                    let way = (turn + Double(ring) / 3).truncatingRemainder(dividingBy: 1)
                    let scale = 0.5 + 0.5 * way
                    let width = size.width * scale, height = size.height * scale
                    let place = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
                    // It appears from behind the board and is gone before the edge.
                    let strength = min(way * 5, 1) * (1 - way)
                    context.stroke(Path(ellipseIn: place.insetBy(dx: 1, dy: 1)), with: .color(.ink.opacity(0.5 * strength)), lineWidth: 2)
                }
            }
        }
    }
}

// MARK: Connected

extension BoardSession {
    /// Only a link that has just opened gets the short welcome. Coming back to Board later doesn't.
    var justConnected: Bool {
        guard case .live(let since) = phase else { return false }
        return Date.now.timeIntervalSince(since) < 1.5
    }
}

/// The board comes to full brightness as its readings arrive. Everything on Board works from the first moment.
struct BoardArrival: ViewModifier {
    private let arriving: Bool
    @State private var lit: Bool
    @State private var landed = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(arriving: Bool) {
        self.arriving = arriving
        _lit = State(initialValue: !arriving)
    }

    func body(content: Content) -> some View {
        content
            .saturation(lit ? 1 : 0.5).colorMultiply(Color(white: lit ? 1 : 0.55))
            .background {
                Ellipse().stroke(Color.ink.opacity(0.8), lineWidth: 2)
                    .scaleEffect(lit && !reduceMotion ? 1.12 : 1).opacity(lit ? 0 : 1)
                    .accessibilityHidden(true)
            }
            .sensoryFeedback(.success, trigger: landed)
            .onAppear {
                guard !lit else { return }
                landed += 1
                withAnimation(.easeOut(duration: 0.8)) { lit = true }
            }
    }
}

/// The charge, counted up to the board's real reading once, right after it connects.
struct ChargeCount: View {
    let percent: Int?
    let arriving: Bool
    @State private var counted: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text((counted ?? percent).map { "\($0)%" } ?? "—")
            .task(id: percent == nil) { await count() }
    }

    private func count() async {
        guard arriving, !reduceMotion, let percent else { return }
        let steps = 24
        for step in 0..<steps {
            let left = 1 - Double(step) / Double(steps)
            counted = Int((Double(percent) * (1 - left * left)).rounded())
            guard (try? await Task.sleep(for: .milliseconds(33))) != nil else { break }
        }
        counted = nil
    }
}

/// The model a board reported on its first connection. A swapped controller can report another board's.
struct ReportedModel: View {
    let session: BoardSession
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        if session.firstConnection, session.discoveryComplete, !session.boardChanged, let model = session.prefs.shownModel {
            NavigationLink { WheelSettings(session: session) } label: {
                layout {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.name).font(.headline).foregroundStyle(Color.ink)
                        Text("Reported by the board").font(.subheadline).foregroundStyle(Color.quiet)
                    }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Text("Change").font(.headline).foregroundStyle(Color.ink)
                }.tapArea()
            }
            .buttonStyle(.plain)
            .accessibilityHint("Changes the model.")
            .accessibilityIdentifier("reportedModel")
        }
    }
}
