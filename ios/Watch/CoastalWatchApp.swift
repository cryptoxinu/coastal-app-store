import SwiftUI
import WatchKit

@main
struct CoastalWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchAppDelegate
    @State private var bridge: WatchReceiver
    @State private var ride: WatchRideController
    @Environment(\.scenePhase) private var phase
    @Environment(\.isLuminanceReduced) private var dimmed

    init() {
        let bridge = WatchReceiver()
        let ride = WatchRideController(receiver: bridge)
        WatchAppDelegate.controller = ride
        bridge.start()
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-watch-sample"), arguments.indices.contains(index + 1) {
            let state = arguments.firstIndex(of: "-watch-state").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            bridge.startSample(arguments[index + 1], state: state.flatMap(WatchReceiver.SampleState.init) ?? .riding)
            if arguments.contains("-watch-riding") { RideWorkout.shared.simulateRide() }
            if arguments.contains("-watch-finished") { RideWorkout.shared.simulateSummary() }
        }
        #endif
        _bridge = State(initialValue: bridge)
        _ride = State(initialValue: ride)
    }

    private var visible: Bool { phase == .active && !dimmed }

    var body: some Scene {
        WindowGroup {
            Group {
                if bridge.setupComplete || ride.workout.running || bridge.nav != nil {
                    Instruments(packet: bridge.packet ?? .placeholder, bridge: bridge, ride: ride)
                        .modifier(SampleDimming())
                } else {
                    NavigationFace(face: .notice(.init(symbol: "iphone", title: SetupGate.watchInstruction(bridge.packet), mood: .plain)),
                                   accent: WatchAccent.orange.color, dimmed: dimmed)
                }
            }
                .onAppear {
                    bridge.start()
                    ride.workout.recover()
                }
                .onChange(of: phase, initial: true) { _, phase in
                    bridge.foreground = phase == .active
                    if phase == .active { bridge.refreshNav() }
                }
                .onChange(of: visible, initial: true) { _, active in
                    if active { bridge.requestUpdate() } else { bridge.pauseRequests() }
                }
                // Normal pushes cancel this task. If they pause, ask once for the latest
                // reading. A missing or duplicate reply cannot start a retry loop.
                .task(id: bridge.packet?.refreshKey(visible: visible)) {
                    guard visible, let packet = bridge.packet, packet.isFresh(at: .now) else { return }
                    let delay: Duration = ProcessInfo.processInfo.isLowPowerModeEnabled ? .seconds(3) : .seconds(2)
                    do { try await Task.sleep(for: delay) } catch { return }
                    guard !Task.isCancelled, visible, bridge.packet?.sentAt == packet.sentAt else { return }
                    bridge.requestUpdate()
                }
        }
        .backgroundTask(.watchConnectivity) { [bridge] in
            await bridge.receiveBackgroundUpdate()
        }
    }
}

extension WatchPacket {
    /// Shown before the first packet so the Ride page is still reachable.
    static let placeholder = WatchPacket(sentAt: .distantPast, connected: false, recording: false,
                                         dashboard: WatchDashboard(), setup: "", readings: [:])
}

/// Screenshot fixture for Always On: `-watch-dimmed`. Simulator debug builds only.
private struct SampleDimming: ViewModifier {
    func body(content: Content) -> some View {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-watch-dimmed") {
            content.environment(\.isLuminanceReduced, true)
        } else {
            content
        }
        #else
        content
        #endif
    }
}
