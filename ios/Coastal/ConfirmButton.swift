import SwiftUI

/// A button that asks first. The question belongs to its own button, so it opens beside it and never competes with
/// another question on the same screen.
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
            .confirmationDialog(question, isPresented: $asking, titleVisibility: .visible) {
                Button(confirm, role: role, action: action)
                Button("Cancel", role: .cancel) {}
            } message: { Text(detail) }
    }
}
