import SwiftUI

struct FullBatteryNotice: View {
    let dismiss: () -> Void
    @State private var details = false

    var body: some View {
        Button { details = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.caution)
                Text(FullBatteryWarning.title).font(.headline)
                Image(systemName: "info.circle").foregroundStyle(Color.quiet)
            }
            .padding(.horizontal, 20).frame(maxWidth: .infinity, minHeight: 44)
            .background(Color.surface)
        }
        .accessibilityHint("Read about braking downhill.")
        .accessibilityIdentifier("fullBatteryNotice")
        .alert(FullBatteryWarning.title, isPresented: $details) {
            // One button, so the warning keeps the room at the largest text. It comes back with the next charge.
            Button("Got it", action: dismiss)
        } message: { Text(FullBatteryWarning.detail) }
    }
}
