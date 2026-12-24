import SwiftUI

/// Offers a GPS-based fine adjustment. Never applies without a tap, and keeps an undo.
struct CalibrationCard: View {
    @Bindable var session: BoardSession
    @State private var confirm = false
    @State private var evidence = false
    private var p: Preferences { session.prefs }

    private var suggestion: CalibrationSuggestion? { session.calibrationSuggestion }
    private var locked: Bool { session.active != nil || session.awaitingMileage }

    var body: some View {
        if let suggestion {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(suggestion.headline).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { evidence = true } label: {
                        Image(systemName: "info.circle").foregroundStyle(Color.quiet).tapArea()
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("About this suggestion")
                    .accessibilityIdentifier("calibrationEvidence")
                }
                if suggestion.applicable {
                    Button { confirm = true } label: {
                        Text("Correct distances").font(.headline).foregroundStyle(BoardAccent.foreground)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent).disabled(locked)
                } else if let cause = suggestion.cause {
                    // GPS points past what the adjustment can fix, so the parts are the thing to check.
                    Text(cause).font(.subheadline).foregroundStyle(Color.quiet)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("calibrationSuggestion")
            .confirmationDialog("Correct distances for this setup?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Correct \(p.setupTitle)") {
                    guard !locked, p.setup.sameParts(as: suggestion.setup) else { return }
                    session.applyCalibration(suggestion)
                }
            } message: {
                Text("Speed and distance change by \(percent(suggestion.change)). Saved rides stay unchanged.")
            }
            .alert(suggestion.headline, isPresented: $evidence) {
                Button("OK", role: .cancel) {}
                Button("Hide suggestion") { session.dismissCalibration() }
            } message: {
                Text([detail(suggestion), suggestion.cause].compactMap { $0 }.joined(separator: "\n"))
            }
        } else if let change = p.lastCalibrationChange {
            HStack {
                Text("Distances corrected \(change.date.formatted(date: .abbreviated, time: .omitted)).")
                    .font(.subheadline).foregroundStyle(Color.quiet)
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
