import ActivityKit
import CoreBluetooth
import CoreLocation
import HealthKit
import OSLog
import SwiftUI
import UserNotifications

struct PrivacyView: View {
    let state: CoastalState
    let shown: BoardSession
    let reset: () -> Void
    @State private var deletion: Deletion?
    @State private var newRider = false
    @State private var problem: String?
    @State private var status: String?
    @State private var sharing: ExportFile?
    @State private var exportTask: Task<Void, Never>?
    private var exporting: Bool { exportTask != nil }
    @Environment(\.scenePhase) private var scene
    @Environment(\.openURL) private var openURL
    @State private var permissions: [Permission] = []

    private var prefs: Preferences { state.session.riderPreferences }
    private var canDelete: Bool { state.canErase && shown.active == nil && !exporting }

    private static let contact = (Bundle.main.object(forInfoDictionaryKey: "CoastalContact") as? String)
        .flatMap { $0.contains("@") ? $0 : nil }

    var body: some View {
        List {
            exportSection
            deleteSection
            legalSection
            permissionSection
            sharingSection
        }
        .navigationTitle("Legal & privacy").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(Color.road)
        .task(id: scene) { if scene == .active { permissions = await Permission.current() } }
        .confirmationDialog("Review agreements for another rider?", isPresented: $newRider, titleVisibility: .visible) {
            Button("Review agreements") {
                guard canDelete, !shown.demo else { return }
                state.health.set(nil)
                state.access.newRider()
                state.session.disconnect()
                state.watch.publish(WatchPacket(sentAt: .now, connected: false, recording: false,
                                                dashboard: WatchDashboard(), setup: "", readings: [:], noBoard: true))
                reset()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The next rider must confirm their age and accept both agreements. Saved data stays on this iPhone.")
        }
        .confirmationDialog(deletion?.question ?? "", isPresented: Binding(get: { deletion != nil }, set: {
            if !$0 { deletion = nil }
        }), titleVisibility: .visible, presenting: deletion) { item in
            Button(item.rawValue, role: .destructive) { Task { await erase(item) } }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text(item.detail) }
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .sheet(item: $sharing, onDismiss: RiderArchive.cleanUp) { file in
            ShareFile(url: file.url) { sharing = nil }
        }
        .onDisappear {
            exportTask?.cancel()
            if sharing == nil { RiderArchive.cleanUp() }
        }
    }

    private var exportSection: some View {
        Section {
            Text("\(prefs.profiles.count) boards · \(prefs.setups.count) setups")
            Text("\(prefs.rides.count) rides · \(state.plan.recent.count) recent places")
            if shown.demo { Text("These are your saved items. Demo changes are temporary.") }
            Button { export() } label: {
                Label(exporting ? "Preparing file…" : "Export my data", systemImage: "square.and.arrow.up")
            }.disabled(exporting).accessibilityIdentifier("exportData")
            BackupImportButton(session: state.session)
                .disabled(!canDelete || shown.demo || !state.access.allowed)
            if let status { Text(status) }
        } header: { Text("On this iPhone") } footer: {
            Text("One JSON file includes your boards, setups, photos, saved rides, routes, heart rate, trips, places and terms decision. It also includes trips and charges estimated from board readings. Share it only with someone you trust.")
        }
    }

    private var deleteSection: some View {
        Section {
            ForEach(Deletion.allCases, id: \.self) { item in
                Button(item.rawValue, role: .destructive) { deletion = item }
                    .disabled(!canDelete)
            }
        } header: { Text("Delete data") } footer: {
            if !canDelete { Text("Finish the ride, trip or current action before deleting.") }
            Text("An offline Watch clears its copies when it next connects. Workouts saved in Health stay there. Manage them in Health.")
        }
    }

    private var legalSection: some View {
        Section("Legal") {
            DocumentLinks()
            if let decision = state.access.decision {
                NavigationLink("Your decision") {
                    ScrollView { DecisionRecord(decision: decision).padding(20) }
                        .navigationTitle("Your decision").background(Color.road)
                }
            }
            if state.access.allowed {
                Button("Someone else is riding") { newRider = true }.disabled(!canDelete || shown.demo)
            }
            if let publisher = Bundle.main.object(forInfoDictionaryKey: "CoastalPublisher") as? String,
               !publisher.isEmpty, !publisher.hasPrefix("$(") {
                LabeledContent("Publisher", value: publisher)
            }
            if let address = Self.contact, let url = URL(string: "mailto:" + address) {
                SwiftUI.Link("Contact", destination: url)
            } else {
                Text("Contact address pending").foregroundStyle(Color.quiet)
            }
        }
    }

    private var permissionSection: some View {
        Section("Permissions") {
            ForEach(permissions, id: \.name) { permission in
                VStack(alignment: .leading, spacing: 8) {
                    Text(permission.name).font(.headline)
                    Text(permission.state)
                    Text(permission.use).font(.subheadline).foregroundStyle(Color.quiet)
                }.accessibilityElement(children: .combine)
            }
            Button("Open iOS Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }
    }

    private var sharingSection: some View {
        Section("What leaves this iPhone") {
            Text("Apple Maps receives map areas, place searches and directions requests, including route endpoints and transit time checks. Opening directions in Apple Maps or Google Maps shares the selected places and any waypoints with that app.")
            Text("For weather, Coastal sends a location rounded to two decimal places to the US National Weather Service.")
            Text("Schedule updates request regional files from GitHub Pages. If a live service is configured, Coastal requests subway feeds, bus stop IDs and alerts from that relay. Internet services also see your IP address.")
            Text("Your Watch receives board readings, ride status, settings and trip directions, including your position and the route ahead. It can send ride heart rate back. Widgets use a local copy of readings and board artwork.")
            Text("Your iPhone backup can include ride history, estimated trips and charges, board settings and the names of places you followed trips to. Coastal leaves saved routes, heart rate readings and board photos out of that backup. Sharing a file makes a separate copy you control.")
        }
    }

    private func export() {
        guard !exporting else { return }
        exportTask = Task {
            defer { exportTask = nil }
            do {
                guard !state.session.riderDataUnavailable, UIApplication.shared.isProtectedDataAvailable else { throw CocoaError(.fileReadNoPermission) }
                let file = try await RiderArchive.write(prefs, decision: state.access.decision)
                try Task.checkCancellation()
                sharing = ExportFile(url: file)
            } catch {
                RiderArchive.cleanUp()
                Logger(subsystem: "Coastal", category: "Privacy").error("Export failed, code \((error as NSError).code)")
                problem = "Couldn’t export all saved data. Unlock your phone and check available storage."
            }
        }
    }

    private func erase(_ item: Deletion) async {
        guard canDelete else { problem = "Finish your ride or trip first."; return }
        if item == .places {
            state.plan.clearRecent()
            problem = state.plan.recentProblem
            if problem == nil { status = "Recent places deleted." }
            return
        }
        do {
            try await state.erase(everything: item == .everything)
            reset()
        } catch {
            Logger(subsystem: "Coastal", category: "Privacy").error("Deletion incomplete, code \((error as NSError).code)")
            problem = "Some data couldn’t be deleted. Unlock your iPhone and try again."
        }
    }
}

private enum Deletion: String, CaseIterable {
    case places = "Delete recent places"
    case rides = "Delete all rides"
    case everything = "Delete all Coastal data"

    var question: String { rawValue + "?" }
    var detail: String {
        switch self {
        case .places: "Remove the recent list from Plan. Saved trips and rides stay."
        case .rides: "Remove rides, routes, heart rate, trips, charges, recovery copies and learned estimates. Boards, setups and recent places stay."
        case .everything: "Remove all Coastal data, including boards, photos, settings, trips, rides, backups, places and agreement. Watch copies clear on next connection. Health workouts and copies you shared stay."
        }
    }
}

private struct ExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ShareFile: UIViewControllerRepresentable {
    let url: URL
    let finished: @MainActor @Sendable () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.view.accessibilityIdentifier = "riderShare"
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in finished() }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct Permission {
    let name, state, use: String

    @MainActor static func current() async -> [Self] {
        let bluetooth = switch CBManager.authorization {
        case .allowedAlways: "Allowed"
        case .denied: "Off"
        case .restricted: "Restricted"
        case .notDetermined: "Not requested"
        @unknown default: "Unknown"
        }
        let manager = CLLocationManager()
        let precision = manager.accuracyAuthorization == .fullAccuracy ? "precise" : "approximate"
        let location = switch manager.authorizationStatus {
        case .authorizedAlways: "Always, " + precision
        case .authorizedWhenInUse: "While using the app, " + precision
        case .denied: "Off"
        case .restricted: "Restricted"
        case .notDetermined: "Not requested"
        @unknown default: "Unknown"
        }
        let notifications = switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized: "Allowed"
        case .provisional: "Quiet delivery"
        case .ephemeral: "Temporary"
        case .denied: "Off"
        case .notDetermined: "Not requested"
        @unknown default: "Unknown"
        }
        var workouts = "Unavailable"
        if HKHealthStore.isHealthDataAvailable() {
            workouts = switch HKHealthStore().authorizationStatus(for: HKObjectType.workoutType()) {
            case .sharingAuthorized: "Allowed"
            case .sharingDenied: "Off"
            case .notDetermined: "Not requested"
            @unknown default: "Unknown"
            }
        }
        return [
            Self(name: "Bluetooth", state: bluetooth, use: "Connect to your board, show battery, speed and mileage and record rides."),
            Self(name: "Location", state: location, use: "Find your start, check weather, guide trips and measure or map rides, even with the screen locked."),
            Self(name: "Notifications", state: notifications, use: "Battery reserve, schedule and trip alerts."),
            Self(name: "Live Activities", state: ActivityAuthorizationInfo().areActivitiesEnabled ? "Allowed" : "Off",
                 use: "Show ride readings or directions on the Lock Screen."),
            Self(name: "Save workouts", state: workouts, use: "Your Watch can save workouts and display heart rate and energy. Review read permissions in Health."),
            Self(name: "Photos", state: "Only what you choose", use: "Use a board picture from the system picker.")
        ]
    }
}
