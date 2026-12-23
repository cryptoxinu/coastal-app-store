import SwiftUI

/// Stock parts for the shown model, or the rider's own wheel size and pulley.
struct WheelSettings: View {
    @Bindable var session: BoardSession
    private var p: Preferences { session.prefs }
    private var current: Setup { p.setup }
    var body: some View {
        List {
            Section("Wheels & pulley") {
                Button("Stock") { session.prefs.profile.activeSetup = nil }.accessibilityIdentifier("stockSetup")
                ForEach(p.setups) { item in
                    Button(item.name) { session.prefs.profile.activeSetup = item.id }
                }
            }
            calibration
        }.disabled(!session.canSwitchBoard)
    }

    private var calibration: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Distance adjustment", value: String(format: "%+.2f%%", (current.calibration - 1) * 100))
            if current.calibration != 1 {
                Button("Reset") { session.prefs.setup.calibration = 1 }.accessibilityLabel("Reset distance adjustment")
            }
            CalibrationCard(session: session)
            // The manual form for a measured course. GPS suggestions above are the everyday path.
            if let ride = p.rides.first(where: { RideCalibration.available($0, session: session) }) {
                NavigationLink { RideCalibration(session: session, ride: ride) } label: {
                    HStack {
                        Text("Calibrate with a measured ride")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("measuredCalibration")
            }
        }.panel()
    }
}
