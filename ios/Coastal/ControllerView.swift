import SwiftUI

struct ControllerView: View {
    @Bindable var session: BoardSession
    @State private var scanner = RemoteScanner()
    @Environment(\.scenePhase) private var scene

    var body: some View {
        // The charging lines come and go. Sliding them would lay large text over the button for a moment.
        ScrollView { guideContent.transaction { $0.animation = nil } }
        .background(Color.road.ignoresSafeArea())
        .tint(.ember)
        .navigationTitle("Remote").navigationBarTitleDisplayMode(.inline)
        .onChange(of: scene) { _, phase in if phase != .active { scanner.stop() } }
        .onDisappear { scanner.stop() }
    }

    var guideContent: some View {
        VStack(alignment: .leading, spacing: 32) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(RemoteStep.pairing, id: \.self) { RemoteStepRow(step: $0, prefs: session.prefs) }
                if !session.demo { search }
            }
            card {
                NavigationLink { RideModeGuide(prefs: session.prefs) } label: {
                    HStack {
                        Text("Change ride mode")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }.frame(minHeight: 52).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("changeRideMode")
            }
            battery
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
    }

    private var battery: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Which light is on?").font(.headline).accessibilityAddTraits(.isHeader)
            card {
                ForEach(RemoteCheck.Light.allCases, id: \.self) { light in
                    if light != RemoteCheck.Light.allCases.first { line }
                    lamp(light)
                }
            }
            Text("Not green? Charge it before you ride.").font(.subheadline).foregroundStyle(Color.quiet)
            card {
                if session.historyUnavailable {
                    charged("Ride history is unavailable.")
                } else if let seconds = session.prefs.remoteRideTime(active: session.active) {
                    let time = Duration.seconds(seconds.rounded(.down)).formatted(.units(
                        allowed: [.hours, .minutes], width: .abbreviated, fractionalPart: .hide(rounded: .down)))
                    charged("\(time) of recorded rides")
                }
                Button {
                    session.prefs.remoteChargedAt = .now
                    session.prefs.remoteCheck = nil
                } label: {
                    Text("I charged the remote").frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    /// The light the rider saw is saved with its time, and shown with its day. A second tap takes it back.
    private func lamp(_ light: RemoteCheck.Light) -> some View {
        let saved = session.prefs.remoteCheck.flatMap { $0.light == light ? $0.date : nil }
        let detail = light.state + (saved.map { " · Saved " + $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "")
        return Button {
            session.prefs.remoteCheck = saved == nil ? RemoteCheck(light: light, date: .now) : nil
        } label: {
            HStack(spacing: 12) {
                BatteryLamp(light: light)
                words(light.title, detail)
                Spacer(minLength: 0)
                if saved != nil { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.ember) }
            }.padding(.vertical, 12).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel("\(light.title). \(detail)")
        .accessibilityAddTraits(saved == nil ? [] : .isSelected)
        .accessibilityHint(saved == nil ? "Saves this light." : "Clears it.")
        .accessibilityIdentifier("remoteLight-\(light)")
    }

    @ViewBuilder private func charged(_ text: String) -> some View {
        words("Since charging", text).monospacedDigit().padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine).accessibilityIdentifier("remoteRideTime")
        line
    }

    private func card(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: rows).padding(.horizontal, 16)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: 22))
    }

    @ViewBuilder private var search: some View {
        switch scanner.state {
        case .scanning:
            Button { scanner.stop() } label: { Text("Stop looking").tapArea() }
        case .pairing:
            Text("A Boosted remote nearby is ready to pair. It could be another rider’s.")
        case .unavailable:
            Text("Bluetooth is unavailable. Check Settings.").foregroundStyle(Color.quiet)
        case .ended:
            Text("Scan ended. Check the remote’s light.").foregroundStyle(Color.quiet)
        case .idle: EmptyView()
        }
        if scanner.state != .scanning {
            Button { scanner.start() } label: { Text("Look for remote").tapArea() }
        }
    }

    private var line: some View { Rectangle().fill(Color.line).frame(height: 1).accessibilityHidden(true) }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Text(text).font(.subheadline).foregroundStyle(Color.quiet)
        }
    }
}

/// Ride modes are changed on the remote. Two drawn steps, one tap below Remote.
struct RideModeGuide: View {
    let prefs: Preferences

    var body: some View {
        ScrollView { content }
            .background(Color.road.ignoresSafeArea())
            .navigationTitle("Ride mode").navigationBarTitleDisplayMode(.inline)
    }

    var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(RemoteStep.rideMode, id: \.self) { RemoteStepRow(step: $0, prefs: prefs) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
    }
}
