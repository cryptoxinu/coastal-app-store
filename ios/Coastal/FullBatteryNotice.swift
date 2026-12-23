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
            Button("Dismiss for this charge", action: dismiss)
            Button("Close", role: .cancel) {}
        } message: { Text(FullBatteryWarning.detail) }
    }
}
