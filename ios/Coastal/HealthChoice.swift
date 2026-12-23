import SwiftUI

/// The choice belongs to this rider on this phone. A backup or a dashboard reset cannot opt in.
@MainActor @Observable
final class HealthChoice {
    private let defaults: UserDefaults
    private static let permissionKey = "allowWatchHealth"
    private static let versionKey = "healthPolicyVersion"
    private let version: String?
    private static let cutoffKey = "heartRateDiscardedThrough"
    private static let deletionKey = "heartRateDeletionDue"
    /// Deletes saved heart rate. False when some is left.
    @ObservationIgnored var onDisable: (() -> Bool)?
    private(set) var choice: Bool?
    private var discardedThrough: Date
    var enabled: Bool { choice == true }
    /// The rider asked for saved heart rate to be deleted. Checked at launch, in case files were locked the first time.
    var deletionDue: Bool { !enabled && defaults.bool(forKey: Self.deletionKey) }

    init(defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments,
         version: String? = LegalDocuments.bundled?.documents.first { $0.id == "health-data" }?.version) {
        self.version = version
        self.defaults = defaults
        discardedThrough = defaults.object(forKey: Self.cutoffKey) as? Date ?? .distantPast
        choice = defaults.object(forKey: Self.permissionKey) as? Bool
        if choice == true, version == nil || defaults.string(forKey: Self.versionKey) != version { choice = nil }
        #if DEBUG && targetEnvironment(simulator)
        if arguments.contains("-health-fixture") || arguments.contains("-trip-watch") { choice = true }
        #endif
    }

    func accepts(_ sampleStart: Date) -> Bool { enabled && sampleStart > discardedThrough }

    /// Only turning it off deletes saved heart rate. "Not now" and a change of rider leave it alone.
    /// It stays off while an earlier deletion can't finish: those readings must not come back with the new choice.
    func set(_ enabled: Bool?, at time: Date = .now) {
        if enabled == true, defaults.bool(forKey: Self.deletionKey) {
            guard onDisable?() != false else { return }
            defaults.removeObject(forKey: Self.deletionKey)
        }
        let turnedOff = self.enabled && enabled == false
        if enabled != true {
            discardedThrough = max(time, discardedThrough)
            defaults.set(discardedThrough, forKey: Self.cutoffKey)
        }
        if enabled == true { defaults.set(version, forKey: Self.versionKey) }
        else { defaults.removeObject(forKey: Self.versionKey) }
        if enabled == false { defaults.removeObject(forKey: HeartRateInbox.legacyKey) }
        choice = enabled
        defaults.set(enabled, forKey: Self.permissionKey)
        if turnedOff { deleteSaved() }
    }

    func deleteSaved() {
        defaults.set(true, forKey: Self.deletionKey)
        _ = onDisable?()
    }
}

struct HealthSettings: View {
    @Environment(HealthChoice.self) private var health
    @Binding var dashboard: WatchDashboard
    /// Whether any saved ride still has heart rate.
    let hasSaved: Bool
    @State private var asking = false

    var body: some View {
        Section {
            if health.choice == nil {
                Text("Your Apple Watch can show heart rate and active energy, save rides as workouts in Apple Health and add heart rate to a ride on your iPhone. It is never sent to us. Turn it off at any time in Watch settings, which also deletes heart rate saved with rides. Workouts stay in Apple Health until you delete them there.")
                Button("Use heart rate") { choose(true) }.frame(minHeight: 44)
                Button("Not now") { choose(false) }.frame(minHeight: 44)
            } else {
                Toggle("Use heart rate and workouts", isOn: Binding(get: { health.enabled }, set: { on in
                    if on { choose(true) } else { asking = true }
                }))
                .accessibilityIdentifier("healthChoice")
                .alert("Turn off heart rate?", isPresented: $asking) {
                    Button("Turn off and delete", role: .destructive) { choose(false) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This deletes the heart rate saved with your rides on this iPhone. Your rides, routes and Health workouts stay.")
                }
            }
            if !health.enabled, hasSaved {
                ConfirmButton(title: "Delete saved heart rate", question: "Delete saved heart rate?", confirm: "Delete",
                              detail: "Heart rate is removed from every ride on this iPhone. Your rides, routes and Health workouts stay.",
                              action: health.deleteSaved)
            }
        } header: {
            Text(health.choice == nil ? "Use heart rate with your rides?" : "Heart rate & workouts")
        } footer: {
            Text("Turning this off deletes ride heart rate on this iPhone. A disconnected Watch stops reading when it reconnects. Workouts saved in Apple Health stay there.")
        }
    }

    private func choose(_ enabled: Bool) {
        health.set(enabled)
        dashboard.showsHeartRate = health.enabled
        if !health.enabled { dashboard.tracksTrips = false }
    }
}
