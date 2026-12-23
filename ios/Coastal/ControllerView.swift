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
        VStack(alignment: .leading, spacing: 16) {
            guide("Check the connection") {
                Text("The remote’s connection light is solid blue when it’s paired and connected.")
                Text("Coastal can’t check this for you.").foregroundStyle(Color.quiet)
            }
            guide("Pair a new remote") {
                step(1, "Park the board and turn both on.")
                step(2, "Press the remote’s button 5 times quickly.")
                step(3, "Press the board’s power button 5 times quickly.")
                step(4, "Wait for solid blue.")
                if !session.demo { search }
            }
            guide("Change mode") {
                Text("Stop completely. Tap the remote’s button 3 times. The beeps count the mode.")
            }
            guide("Charging") {
                if session.historyUnavailable {
                    Text("Ride history is unavailable.").foregroundStyle(Color.quiet)
                } else if let seconds = session.prefs.remoteRideTime(active: session.active) {
                    let time = Duration.seconds(seconds.rounded(.down)).formatted(.units(
                        allowed: [.hours, .minutes], width: .abbreviated, fractionalPart: .hide(rounded: .down)))
                    Text("\(time) of recorded rides since you charged it.").monospacedDigit()
                    Text("Time outside recorded rides isn’t counted.").font(.footnote).foregroundStyle(Color.quiet)
                }
                Button {
                    session.prefs.remoteChargedAt = .now
                    session.prefs.remoteCheck = nil
                } label: { Text("I charged the remote").tapArea() }
            }
            guide("Which light is on?") {
                ForEach(RemoteCheck.Light.allCases, id: \.self) { light in
                    Button {
                        session.prefs.remoteCheck = RemoteCheck(light: light, date: .now)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(light.title)
                                Text(light.meaning).font(.footnote).foregroundStyle(Color.quiet)
                            }
                            Spacer()
                            let picked = session.prefs.remoteCheck?.light == light
                            Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(picked ? Color.ember : Color.quiet)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel("\(light.title). \(light.meaning)")
                    .accessibilityAddTraits(session.prefs.remoteCheck?.light == light ? .isSelected : [])
                    .accessibilityIdentifier("remoteLight-\(light)")
                }
                if let check = session.prefs.remoteCheck {
                    Text("Last logged \(check.date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote).foregroundStyle(Color.quiet)
                    Button { session.prefs.remoteCheck = nil } label: { Text("Clear").tapArea() }
                }
            }
        }.padding(20)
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
            Text("Scan ended. Check for a solid blue light on the remote.").foregroundStyle(Color.quiet)
        case .idle: EmptyView()
        }
        if scanner.state != .scanning {
            Button { scanner.start() } label: { Text("Look for remote").tapArea() }
        }
    }

    private func guide(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(.headline.monospacedDigit()).foregroundStyle(Color.quiet)
            Text(text)
        }.accessibilityElement(children: .combine)
    }
}
