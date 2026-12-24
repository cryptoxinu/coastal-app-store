import SwiftUI

/// A power button that shows five quick presses, then the blue light. Where the button sits differs by board, so it is
/// drawn on its own.
struct PowerPress: View {
    /// Off when the screen can't be seen, and with Reduce Motion. The drawing then shows the finished step.
    let moving: Bool
    var size: CGFloat = 76
    private nonisolated static let beat = 0.4
    /// Five presses, then five beats of the light.
    private nonisolated static let beats = 10

    struct Moment: Equatable {
        var presses = 5
        var down = false
        var blue = true

        static func at(_ time: TimeInterval) -> Self {
            let beats = time / PowerPress.beat
            let index = Int(beats.rounded(.down)) % PowerPress.beats
            let part = beats - beats.rounded(.down)
            guard index >= 5 else { return Self(presses: index + 1, down: part < 0.45, blue: false) }
            return Self(blue: index % 2 == 1)
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08, paused: !moving)) { clock in
            let now = moving ? Moment.at(clock.date.timeIntervalSinceReferenceDate) : Moment()
            VStack(spacing: size * 0.2) {
                PowerButton(size: size, glow: now.blue ? Color.wheel(.blue) : nil)
                    .scaleEffect(now.down ? 0.9 : 1)
                HStack(spacing: size * 0.12) {
                    ForEach(0..<5, id: \.self) { dot in
                        Circle().fill(dot < now.presses ? Color.ink : Color.ink.opacity(0.2))
                            .frame(width: size * 0.13, height: size * 0.13)
                    }
                }
            }.animation(moving ? .easeOut(duration: 0.12) : nil, value: now)
        }.accessibilityHidden(true)
    }
}

struct PowerButton: View {
    var size: CGFloat = 76
    var glow: Color?

    var body: some View {
        ZStack {
            Circle().fill(glow ?? .clear).blur(radius: size * 0.22).opacity(0.75)
            Circle().fill(LinearGradient(colors: [Color.steel, Color.raised], startPoint: .top, endPoint: .bottom))
            Circle().strokeBorder(glow ?? Color.ink.opacity(0.25), lineWidth: size * 0.035)
            Image(systemName: "power").font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(Color.ink)
        }.frame(width: size, height: size)
    }
}

/// One drawn step of the pairing guide.
struct PairingArt: View {
    let step: PairingSteps.Art
    let moving: Bool

    var body: some View {
        Group {
            switch step {
            case .turnOn: PowerButton(size: 64, glow: .ink)
            case .fivePresses: PowerPress(moving: moving, size: 58)
            case .pair: phone { PairPrompt() }
            case .forget: phone { DeviceRow() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: 22))
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .accessibilityHidden(true)
    }

    /// The top of a phone, rising from the foot of the picture.
    private func phone(@ViewBuilder _ content: () -> some View) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18)
            .fill(Color.road)
            .overlay(alignment: .top) { Capsule().fill(Color.ink.opacity(0.25)).frame(width: 22, height: 5).padding(.top, 7) }
            .overlay { content().padding(.horizontal, 8).padding(.top, 10) }
            .overlay { UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18).strokeBorder(Color.ink.opacity(0.35), lineWidth: 2) }
            .frame(width: 92).padding(.top, 14).padding(.bottom, -4)
    }

    private struct PairPrompt: View {
        var body: some View {
            VStack(spacing: 5) {
                Capsule().fill(Color.ink.opacity(0.6)).frame(width: 40, height: 4)
                Capsule().fill(Color.ink.opacity(0.25)).frame(width: 52, height: 4)
                Text("Pair").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(Color.onEmber)
                    .frame(maxWidth: .infinity).frame(height: 22).background(Color.ember, in: Capsule()).padding(.top, 3)
            }.padding(8).background(Color.raised, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private struct DeviceRow: View {
        var body: some View {
            HStack(spacing: 6) {
                Capsule().fill(Color.ink.opacity(0.6)).frame(height: 4)
                Image(systemName: "info.circle").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.ember)
            }.padding(.horizontal, 8).frame(height: 34).background(Color.raised, in: RoundedRectangle(cornerRadius: 10))
        }
    }
}
