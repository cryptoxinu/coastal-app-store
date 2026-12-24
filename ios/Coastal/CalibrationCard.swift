import SwiftUI

/// Offers a GPS-based fine adjustment. Never applies without a tap, and keeps an undo.
struct CalibrationCard: View {
    @Bindable var session: BoardSession
    @State private var confirm = false
    @Environment(\.dynamicTypeSize) private var typeSize
    private var p: Preferences { session.prefs }

    private var suggestion: CalibrationSuggestion? { session.calibrationSuggestion }
    private var locked: Bool { session.active != nil || session.awaitingMileage }

    var body: some View {
        if let suggestion {
            VStack(alignment: .leading, spacing: 10) {
                Label(suggestion.headline, systemImage: "location.north.line.fill")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail(suggestion)).font(.caption).foregroundStyle(Color.quiet)
                if let cause = suggestion.cause { Text(cause).font(.caption.weight(.medium)).foregroundStyle(Color.ember) }
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    if suggestion.applicable {
                        Button { confirm = true } label: { Text("Correct distances").foregroundStyle(BoardAccent.foreground) }
                            .buttonStyle(.borderedProminent).disabled(locked)
                    }
                    Button("Dismiss") { session.dismissCalibration() }.buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("calibrationSuggestion")
            .confirmationDialog("Correct distances for this setup?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Correct \(p.setupTitle)") {
                    guard !locked, p.setup.sameParts(as: suggestion.setup) else { return }
                    session.applyCalibration(suggestion)
                }
            } message: {
                Text("Speed and distance change by \(percent(suggestion.change)). Saved rides stay unchanged.")
            }
        } else if let change = p.lastCalibrationChange {
            HStack {
                Text("Distances corrected \(change.date.formatted(date: .abbreviated, time: .omitted)).")
                    .font(.caption).foregroundStyle(Color.quiet)
                Spacer()
                Button { session.prefs.undoCalibration() } label: { Text("Undo").tapArea() }
                    .buttonStyle(.borderless).disabled(locked)
            }
        }
    }

    static func rideCount(_ count: Int) -> String {
        count == 1 ? "1 ride" : "\(count) rides"
    }

    private func detail(_ s: CalibrationSuggestion) -> String {
        Self.rideCount(s.rides) + " · \(p.number(s.miles)) \(p.unit) of steady GPS · \(percent(s.measuredChange))"
    }

    private func percent(_ change: Double) -> String {
        (change * 100).formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())) + "%"
    }
}
