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
                Text("On rides and trips, your Watch reads heart rate and active energy. Heart rate is saved with your rides on this iPhone, and workouts in Apple Health. We never receive either. Turning this off deletes heart rate from your rides. Health workouts stay until you delete them.")
                if let legal = LegalDocuments.bundled, let policy = legal.documents.first(where: { $0.id == "health-data" }) {
                    NavigationLink("Health data policy") { DocumentView(document: policy, text: legal.text[policy.id] ?? "") }
                }
                Button("Use heart rate") { choose(true) }.frame(minHeight: 44)
                Button("Not now") { choose(false) }.tint(Color.ink).frame(minHeight: 44)
            } else {
                Toggle("Use heart rate and workouts", isOn: Binding(get: { health.enabled }, set: { on in
                    if on { choose(true) } else { asking = true }
                }))
                .accessibilityIdentifier("healthChoice")
                .alert("Turn off heart rate?", isPresented: $asking) {
                    Button("Turn off and delete", role: .destructive) { choose(false) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This deletes the heart rate saved with your rides on this iPhone and can’t be undone. Rides, routes and Health workouts stay. A Watch out of reach stops reading when it reconnects.")
                }
            }
            if !health.enabled, hasSaved {
                ConfirmButton(title: "Delete saved heart rate", question: "Delete saved heart rate?", confirm: "Delete",
                              detail: "It goes from every ride on this iPhone. Rides, routes and Health workouts stay. This can’t be undone.",
                              action: health.deleteSaved)
            }
        } header: {
            Text(health.choice == nil ? "Use heart rate?" : "Heart rate")
        } footer: {
            if health.enabled { Text("Turning this off deletes heart rate saved with your rides.") }
        }
    }

    private func choose(_ enabled: Bool) {
        health.set(enabled)
        dashboard.showsHeartRate = health.enabled
        if !health.enabled { dashboard.tracksTrips = false }
    }
}
