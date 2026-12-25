import CoreLocation
import SwiftUI

/// Compare two independent measurements. The selected page never changes the ride or controller.
struct LiveSpeed: View {
    @Bindable var session: BoardSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var gpsPage = false
    @ScaledMetric(relativeTo: .largeTitle) private var height: CGFloat = 200

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("Speed source", selection: $gpsPage) {
                        Text("Board").tag(false)
                        Text("iPhone GPS").tag(true)
                    }
                    .pickerStyle(.segmented)
                    TabView(selection: $gpsPage) {
                        ForEach([false, true], id: \.self) { gps in
                            TimelineView(.periodic(from: .now, by: 1)) { tick in
                                dial(gps: gps, at: max(tick.date, Date.now))
                            }.tag(gps)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(height: typeSize.isAccessibilitySize ? max(height, 450) : height)
                    if let active = session.active {
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                        layout {
                            Metric(title: "This ride", amount: session.prefs.number(active.miles, digits: 2), unit: session.prefs.unit)
                            Metric(title: "Battery", amount: session.board.byte(.battery).map(String.init) ?? "—", unit: "%")
                        }
                    }
                    instructions
                }.padding(20)
            }
            .background(Color.road)
            .navigationTitle("Live speed")
            .navigationBarTitleDisplayMode(.inline)
            .solidTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func dial(gps: Bool, at now: Date) -> some View {
        let p = session.prefs
        let sample = session.gps.liveSpeed(at: now)
        let board = session.correctedSpeed(at: now)
        let speed = gps ? (session.demo ? board.map { $0 * 1.03 } : sample?.mph) : board
        let detail = session.demo ? "Sample speed" : gps ? sample.map(p.uncertainty) ?? session.gpsHint
            : speed == nil ? "Waiting for board" : session.ridingSetup.watchLabel
        // The switch above says whose speed this is.
        return VStack(spacing: 8) {
            let placement = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
            placement {
                Text(p.number(speed))
                    .font(.system(size: 82, weight: .heavy, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.45).monospacedDigit()
                    .accessibilityIdentifier(gps ? "gpsReadout" : "boardReadout")
                    .accessibilityLabel(gps ? "iPhone GPS speed" : "Board speed")
                    .accessibilityValue(speed == nil ? "Unavailable" : p.number(speed) + " " + p.speedUnit)
                    .accessibilityAddTraits(.updatesFrequently)
                Text(p.speedUnit).font(.headline).foregroundStyle(.secondary).fixedSize().accessibilityHidden(true)
            }
            Text(detail).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center).padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .privacySensitive()
    }

    @ViewBuilder private var instructions: some View {
        let editable = session.active == nil && !session.demo
        let gpsOff = !session.demo && !session.gps.tracking
        if gpsPage, editable || gpsOff || session.gps.needsSettings {
            VStack(alignment: .leading, spacing: 12) {
                if editable {
                    Toggle("GPS speed", isOn: $session.prefs.useGPS)
                        .disabled(session.awaitingMileage)
                    Text("Uses location only during a ride.")
                } else if gpsOff {
                    Text("GPS is off for this ride.")
                } else {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: { Text("Open Settings").tapArea() }.foregroundStyle(.mint)
                }
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel()
        }
    }
}

extension RideGPS {
    /// Location is denied or approximate, so only Settings can fix it. Compared with the reasons
    /// RideGPS itself reports, so a copy change there can't silently hide the button.
    var needsSettings: Bool {
        [Self.blockedReason(.denied, .fullAccuracy), Self.blockedReason(.authorizedWhenInUse, .reducedAccuracy)]
            .contains(status)
    }
}
