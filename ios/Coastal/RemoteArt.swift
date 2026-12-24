import SwiftUI

/// The hand remote: thumb wheel at the side, its light, and the one button. The same shape as on Android.
struct RemoteDrawing: View {
    let height: CGFloat
    var light: Color?

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let line = Color.ink.opacity(0.3)
            let metal = Gradient(colors: [Color.steel, Color.raised])
            let wheel = CGRect(x: w * 0.72, y: h * 0.12, width: w * 0.28, height: h * 0.32)
            context.fill(Path(roundedRect: wheel, cornerRadius: w * 0.1), with: .color(.steel))
            for groove in 1...4 {
                let y = wheel.minY + wheel.height * CGFloat(groove) / 5
                context.fill(Path(CGRect(x: w * 0.86, y: y - 0.75, width: w * 0.14, height: 1.5)), with: .color(line))
            }
            let body = CGRect(x: 0, y: 0, width: w * 0.84, height: h)
            context.fill(Path(roundedRect: body, cornerRadius: w * 0.36),
                         with: .linearGradient(metal, startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            context.stroke(Path(roundedRect: body.insetBy(dx: 0.75, dy: 0.75), cornerRadius: w * 0.36), with: .color(line), lineWidth: 1.5)
            let lamp = CGPoint(x: body.midX, y: h * 0.2)
            if let light {
                context.fill(circle(lamp, w * 0.34),
                             with: .radialGradient(Gradient(colors: [light.opacity(0.6), light.opacity(0)]), center: lamp, startRadius: 0, endRadius: w * 0.34))
            }
            context.fill(circle(lamp, w * 0.07), with: .color(light ?? Color.ink.opacity(0.25)))
            let button = circle(CGPoint(x: body.midX, y: h * 0.5), w * 0.22)
            context.fill(button, with: .color(.road))
            context.stroke(button, with: .color(Color.ink.opacity(0.7)), lineWidth: 1.5)
        }.frame(width: height * 0.56, height: height)
    }

    private func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}

/// One thing to do with the remote, and the picture that shows it.
enum RemoteStep: CaseIterable {
    case bothOn, remotePresses, boardPresses, solidBlue, stop, taps

    static let pairing: [Self] = [.bothOn, .remotePresses, .boardPresses, .solidBlue]
    static let rideMode: [Self] = [.stop, .taps]

    var title: String {
        switch self {
        case .bothOn: "Park the board"
        case .remotePresses: "Press the remote’s button 5 times"
        case .boardPresses: "Press the board’s power button 5 times"
        case .solidBlue: "The remote turns solid blue"
        case .stop: "Stop completely"
        case .taps: "Tap the remote’s button 3 times"
        }
    }

    var hint: String? {
        switch self {
        case .bothOn: "Turn on the board and the remote."
        case .remotePresses, .boardPresses: "Quickly."
        case .solidBlue, .stop: nil
        case .taps: "The beeps count the mode."
        }
    }
}

struct RemoteStepRow: View {
    let step: RemoteStep
    let prefs: Preferences
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // The same measures as the pairing guide's steps.
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 16))
        layout {
            picture
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 22))
                .frame(width: large ? nil : 140, height: large ? 150 : 116)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title).font(.headline)
                if let hint = step.hint { Text(hint).font(.subheadline).foregroundStyle(Color.quiet) }
            }
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var picture: some View {
        switch step {
        case .bothOn:
            HStack(spacing: 8) {
                board.frame(width: 76, height: 56)
                RemoteDrawing(height: 58, light: .ink)
            }
        case .remotePresses: presses(5)
        case .boardPresses: PowerPress(moving: false, size: 58)
        case .solidBlue: RemoteDrawing(height: 84, light: .wheel(.blue))
        case .stop:
            VStack(spacing: 4) {
                board.frame(width: 92, height: 62)
                // Part of the drawing, so it doesn't grow with the rider's text.
                Text("0 " + prefs.speedUnit).font(.system(size: 17, weight: .bold, design: .rounded))
            }
        case .taps: presses(3)
        }
    }

    private func presses(_ count: Int) -> some View {
        VStack(spacing: 10) {
            RemoteDrawing(height: 70)
            HStack(spacing: 8) { ForEach(0..<count, id: \.self) { _ in Circle().fill(Color.ink).frame(width: 8, height: 8) } }
        }
    }

    /// The rider's own board, as they set it up.
    private var board: some View {
        BoardArtwork(setup: prefs.setup, underside: false, look: prefs.profile.look, color: prefs.activeSetup?.color ?? .charcoal)
    }
}

extension RemoteCheck.Light {
    /// What the light says about the charge, in two words. The page says once when to charge.
    var state: String {
        switch self {
        case .green: "Charged"
        case .amber: "Getting low"
        case .red: "Charge now"
        }
    }
}

/// The remote's own battery light. Its colors are the lamp's, not the app's, and each row also says the color in words.
struct BatteryLamp: View {
    let light: RemoteCheck.Light

    var body: some View {
        ZStack {
            switch light {
            case .green: lamp(.green)
            case .amber: HStack(spacing: 4) { lamp(.flare); lamp(.stop) }
            case .red:
                Image(systemName: "rays").font(.system(size: 26, weight: .semibold)).foregroundStyle(Color.stop)
                lamp(.stop)
            }
        }.frame(width: 32, height: 32).accessibilityHidden(true)
    }

    private func lamp(_ color: Color) -> some View { Circle().fill(color).frame(width: 13, height: 13) }
}
