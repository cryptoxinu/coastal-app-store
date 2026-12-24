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
                Text("Pair a remote").font(.title.bold()).accessibilityAddTraits(.isHeader)
                step(1, "Park the board and turn both on.")
                step(2, "Press the remote’s button 5 times quickly.")
                step(3, "Press the board’s power button 5 times quickly.")
                step(4, "Wait for solid blue.")
                if !session.demo { search }
            }
            VStack(alignment: .leading, spacing: 0) {
                row("Connected", "Solid blue light. Coastal can’t check it.")
                line
                row("Change mode", "Stop completely, then tap the remote’s button 3 times. Beeps count the mode.")
            }
            battery
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
    }

    private var battery: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Battery light").font(.headline).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            ForEach(RemoteCheck.Light.allCases, id: \.self) { light in
                Button {
                    session.prefs.remoteCheck = RemoteCheck(light: light, date: .now)
                } label: {
                    HStack(spacing: 12) {
                        words(light.title, light.meaning)
                        Spacer(minLength: 0)
                        let picked = session.prefs.remoteCheck?.light == light
                        Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(picked ? Color.ember : Color.quiet)
                    }.padding(.vertical, 12).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel("\(light.title). \(light.meaning)")
                .accessibilityAddTraits(session.prefs.remoteCheck?.light == light ? .isSelected : [])
                .accessibilityIdentifier("remoteLight-\(light)")
                line
            }
            if let check = session.prefs.remoteCheck {
                row("Last logged", check.date.formatted(date: .abbreviated, time: .shortened))
                Button { session.prefs.remoteCheck = nil } label: { Text("Clear").tapArea() }.tint(Color.ink)
                line
            }
            if session.historyUnavailable {
                row("Since charging", "Ride history is unavailable.")
            } else if let seconds = session.prefs.remoteRideTime(active: session.active) {
                let time = Duration.seconds(seconds.rounded(.down)).formatted(.units(
                    allowed: [.hours, .minutes], width: .abbreviated, fractionalPart: .hide(rounded: .down)))
                row("Since charging", "\(time) of recorded rides").monospacedDigit().accessibilityIdentifier("remoteRideTime")
            }
            Button {
                session.prefs.remoteChargedAt = .now
                session.prefs.remoteCheck = nil
            } label: { Text("I charged the remote").tapArea() }.tint(Color.ink)
        }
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
            Text("Scan ended. Look for solid blue on the remote.").foregroundStyle(Color.quiet)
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

    private func row(_ title: String, _ text: String) -> some View {
        words(title, text).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").monospacedDigit().foregroundStyle(Color.quiet)
            Text(text)
        }.font(.title3).accessibilityElement(children: .combine)
    }
}
