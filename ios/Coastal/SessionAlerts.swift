import Observation
import SwiftUI

/// Alerts are kept for lost data and unconfirmed board changes. These are the screens that can show one, the screen in
/// front last. An alert behind a sheet never appears, so a trip or an open sheet shows it instead of Board.
@MainActor @Observable
final class AlertHosts {
    static let shared = AlertHosts()
    private(set) var ids: [UUID] = []

    func add(_ id: UUID) {
        remove(id)
        ids.append(id)
    }

    func remove(_ id: UUID) { ids.removeAll { $0 == id } }
}

private struct SessionAlertHost: ViewModifier {
    let session: BoardSession
    @State private var id = UUID()
    private var inFront: Bool { AlertHosts.shared.ids.last == id }

    func body(content: Content) -> some View {
        content
            // Only OK clears the message. If this screen closes first, the one behind it shows the alert.
            .alert(session.message?.title ?? "", isPresented: Binding(get: { session.message != nil && inFront }, set: { _ in }),
                   presenting: session.message) { _ in
                Button("OK") { session.message = nil }
            } message: { alert in
                if let text = alert.text { Text(text) }
            }
            .onAppear { AlertHosts.shared.add(id) }
            .onDisappear { AlertHosts.shared.remove(id) }
    }
}

extension View {
    /// Goes on the root and on everything that covers it: a trip and each sheet.
    func sessionAlerts(_ session: BoardSession) -> some View { modifier(SessionAlertHost(session: session)) }
}
