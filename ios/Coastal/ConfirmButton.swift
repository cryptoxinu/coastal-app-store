import SwiftUI

/// A button that asks first. The question belongs to its own button, so it never competes with another question on the
/// same screen. An alert always shows Cancel, which a confirmation dialog on iOS 26 leaves out.
struct ConfirmButton: View {
    let title: String
    let question: String
    let confirm: String
    var role: ButtonRole? = .destructive
    let detail: String
    let action: () -> Void
    @State private var asking = false

    var body: some View {
        Button(title, role: role) { asking = true }
            .alert(question, isPresented: $asking) {
                Button(confirm, role: role, action: action)
                Button("Cancel", role: .cancel) {}
            } message: { Text(detail) }
    }
}
