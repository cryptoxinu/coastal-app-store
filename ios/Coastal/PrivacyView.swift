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
    @State private var problem: String?
    @State private var status: String?
    @State private var deleted: String?
    @State private var sharing: ExportFiles?
    @State private var exportTask: Task<Void, Never>?
    private var exporting: Bool { exportTask != nil }

    private var prefs: Preferences { state.session.riderPreferences }
    private var canDelete: Bool { state.canErase && shown.active == nil && !exporting }
    /// Routes can go while a trip is followed, but the demo has none of the rider's.
    private func allows(_ item: Deletion) -> Bool {
        item == .routes ? shown.active == nil && !shown.demo && !exporting : canDelete
    }

    var body: some View {
        List {
            exportSection
            deleteSection
            privacySection
            legalSection
        }
        .navigationTitle("Legal & privacy").navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden).background(Color.road)
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .sheet(item: $sharing, onDismiss: RiderArchive.cleanUp) { file in
            ShareFiles(urls: file.urls) { sharing = nil }.sessionAlerts(state.session)
        }
        .onDisappear {
            exportTask?.cancel()
            if sharing == nil { RiderArchive.cleanUp() }
        }
    }

    private var exportSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(SavedCounts.lines(prefs, places: state.plan.recent.count, saved: state.plan.saved.count), id: \.self) { Text($0) }
                if shown.demo { Text("Your own items, not the demo’s.").font(.footnote).foregroundStyle(Color.quiet) }
            }.accessibilityElement(children: .combine)
            Button(exporting ? "Preparing file…" : "Export my data") { export() }
                .disabled(exporting).accessibilityIdentifier("exportData")
            if let status { Text(status) }
            BackupImportButton(session: state.session, plan: state.plan)
                .disabled(!canDelete || shown.demo || !state.access.allowed)
            NavigationLink("What’s in an export") { FactsPage(title: "What’s in an export", facts: Facts.export) }
        } header: { Text("On this iPhone") } footer: {
            Text("An export includes routes, saved places and heart rate, so share it with care.")
        }
    }

    private var deleteSection: some View {
        Section {
            ForEach(Deletion.allCases, id: \.self) { item in
                ConfirmButton(title: item.rawValue, question: item.question, confirm: "Delete", detail: item.detail) {
                    Task { await erase(item) }
                }.disabled(!allows(item))
            }
            if let deleted { Text(deleted) }
            NavigationLink("What deleting leaves") { FactsPage(title: "What deleting leaves", facts: Facts.deleting) }
        } header: { Text("Delete data") } footer: {
            Text(canDelete ? "Workouts saved in Apple Health stay there." : "Finish the ride, trip or current action before deleting.")
        }
    }

    private var privacySection: some View {
        Section("Privacy") {
            NavigationLink("Permissions") { PermissionsView() }
            LocationFactsLink()
            NavigationLink("What leaves this iPhone") { FactsPage(title: "What leaves this iPhone", facts: Facts.sharing) }
        }
    }

    private var legalSection: some View {
        Section {
            if let legal = LegalDocuments.bundled {
                ForEach(legal.documents) { doc in
                    NavigationLink(doc.title) { DocumentView(document: doc, text: legal.text[doc.id] ?? "") }
                }
            } else {
                Text("The documents couldn’t be verified. Update Coastal to read them.")
            }
            if let decision = state.access.decision {
                NavigationLink("Your decision") {
                    ScrollView { DecisionRecord(decision: decision).padding(20) }
                        .navigationTitle("Your decision").background(Color.road)
                }
            }
            if state.access.allowed {
                ConfirmButton(title: "Someone else is riding", question: "Review agreements for another rider?",
                              confirm: "Review agreements", role: nil,
                              detail: "They must confirm their age and accept both agreements. Saved data stays on this iPhone.",
                              action: startNewRider)
                    .tint(Color.ink)
                    .disabled(!canDelete || shown.demo)
            }
            if let publisher = PublisherInfo.bundled.name { LabeledContent("Publisher", value: publisher) }
            if let contact = PublisherInfo.bundled.contact {
                SwiftUI.Link(destination: contact) { Text(PublisherInfo.bundled.messageLabel).tapArea() }
                    .accessibilityIdentifier("contactPublisher")
            } else {
                Text("This build doesn’t name a contact.").foregroundStyle(Color.quiet)
            }
        } header: { Text("Legal") } footer: {
            if PublisherInfo.bundled.contact != nil {
                Text(PublisherInfo.bundled.messageNote)
            }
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
                let missing: String? = switch file.leftOut {
                case 0: nil
                case 1: "1 photo or ride file couldn’t be read, so your export doesn’t include it."
                default: "\(file.leftOut) photos or ride files couldn’t be read, so your export doesn’t include them."
                }
                let parts = file.urls.count > 1
                    ? "Your export has \(file.urls.count) files. Keep them all. To restore everything, import each one." : nil
                let lines = [parts, missing].compactMap { $0 }
                status = lines.isEmpty ? nil : lines.joined(separator: " ")
                sharing = ExportFiles(urls: file.urls)
            } catch {
                RiderArchive.cleanUp()
                // Leaving the screen stops the export. That isn't a failure.
                guard !Task.isCancelled else { return }
                Logger(subsystem: "Coastal", category: "Privacy").error("Export failed, code \((error as NSError).code)")
                problem = "Export failed. Unlock your iPhone and free some space."
            }
        }
    }

    private func startNewRider() {
        guard canDelete, !shown.demo else { return }
        state.health.set(nil)
        state.access.newRider()
        state.session.disconnect()
        state.watch.publish(WatchPacket(sentAt: .now, connected: false, recording: false,
                                        dashboard: WatchDashboard(), setup: "", readings: [:], noBoard: true))
        reset()
    }

    private func erase(_ item: Deletion) async {
        guard allows(item) else { problem = "Finish your ride or trip first."; return }
        deleted = nil
        if item == .routes {
            if await Garage.deleteLocationHistory() { deleted = "Routes deleted." } else { problem = Garage.notDeleted }
            return
        }
        if item == .places {
            state.plan.clearRecent()
            problem = state.plan.recentProblem
            if problem == nil { deleted = "Recent places deleted." }
            return
        }
        if item == .saved {
            state.plan.clearSaved()
            problem = state.plan.savedProblem
            if problem == nil { deleted = "Saved places deleted." }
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
    case saved = "Delete saved places"
    case routes = "Delete all routes"
    case rides = "Delete all rides"
    case everything = "Delete all Coastal data"

    /// Short, so the largest text still leaves room for Cancel.
    var question: String {
        switch self {
        case .everything: "Delete everything?"
        case .routes: "Delete all saved routes?"
        default: rawValue + "?"
        }
    }
    var detail: String {
        switch self {
        case .places: "The recent list in Plan goes. Saved places, trips and rides stay. This can’t be undone."
        case .saved: "Home, Work and the places you named go. Recent places, trips and rides stay. This can’t be undone."
        case .routes: "Ride stats and heart rate stay. This can’t be undone."
        case .rides: "Rides, routes, heart rate, trips, charges, recovery copies and learned estimates go. Boards, setups and places stay. This can’t be undone."
        case .everything: "Boards, photos, settings, trips, rides, backups, places and your agreement go. Health workouts and copies you shared stay. This can’t be undone."
        }
    }
}

/// "1 board · 2 setups", for what an export holds.
enum SavedCounts {
    static func lines(_ prefs: Preferences, places: Int, saved: Int = 0) -> [String] {
        // A draft is the empty profile a new rider starts with, not a saved board.
        let boards = prefs.profiles.filter { !$0.isDraft }.count
        let lines = [[count(boards, "board"), count(prefs.setups.count, "setup")], [count(prefs.rides.count, "ride")],
                     [count(saved, "saved place"), count(places, "recent place")]]
            .map { $0.compactMap(\.self).joined(separator: " · ") }.filter { !$0.isEmpty }
        return lines.isEmpty ? ["Nothing saved yet"] : lines
    }

    /// Nil for none, which needs no words.
    private static func count(_ number: Int, _ name: String) -> String? {
        number == 0 ? nil : "\(number) \(name)" + (number == 1 ? "" : "s")
    }
}

private struct ExportFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

private struct ShareFiles: UIViewControllerRepresentable {
    let urls: [URL]
    let finished: @MainActor @Sendable () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.view.accessibilityIdentifier = "riderShare"
        controller.completionWithItemsHandler = { _, _, _, _ in
            Task { @MainActor in finished() }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct PermissionsView: View {
    @Environment(\.scenePhase) private var scene
    @Environment(\.openURL) private var openURL
    @State private var permissions: [Permission] = []

    var body: some View {
        List {
            ForEach(permissions, id: \.name) { permission in
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(permission.name, value: permission.state)
                    Text(permission.use).font(.footnote).foregroundStyle(Color.quiet)
                }.accessibilityElement(children: .combine)
            }
            Button("Open iOS Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }
        .scrollContentBackground(.hidden).background(Color.road)
        .navigationTitle("Permissions").navigationBarTitleDisplayMode(.inline)
        .task(id: scene) { if scene == .active { permissions = await Permission.current() } }
    }
}

/// Something a rider needs to know once, told in full on its own page and never on a main screen.
struct Fact: Equatable {
    let title, text: String
}

struct FactsPage: View {
    let title: String
    let facts: [Fact]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(facts, id: \.title) { fact in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(fact.title).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(fact.text).foregroundStyle(Color.quiet)
                    }.fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .accessibilityIdentifier("facts")
        .background(Color.road.ignoresSafeArea())
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

/// The same page from Garage and from Legal & privacy.
struct LocationFactsLink: View {
    var body: some View {
        NavigationLink("How Coastal uses your location") { FactsPage(title: "Your location", facts: Facts.location) }
            .accessibilityIdentifier("locationFacts")
    }
}

enum Facts {
    /// Every time Coastal uses location, in the Info.plist purpose string's terms, and everyone who receives it.
    static let location = [
        Fact(title: "When it’s used", text: "To plan trips, give directions and record ride speed, distance and routes, including while the screen is locked."),
        Fact(title: "Saved routes", text: "They stay on this iPhone unless you share them."),
        Fact(title: "Saved places", text: "If you save where you are as a place, Coastal keeps that spot until you delete it."),
        Fact(title: "Apple Maps", text: "Gets trip start and end points, place searches and the map area. While you follow a trip, it can get your exact location for new directions and transit checks."),
        Fact(title: "National Weather Service", text: "This US service gets an approximate location for rain checks, rounded to two decimal places, about 1 km."),
        Fact(title: "Apple Watch", text: "Gets your position and the route ahead while you follow a trip."),
        Fact(title: "Directions in another app", text: "Apple Maps or Google Maps gets the places you picked and any stops between, only when you open it from Coastal."),
    ]
    static let sharing = [
        Fact(title: "Your location", text: "Apple Maps, the National Weather Service and your Watch get it. “How Coastal uses your location” says when."),
        Fact(title: "Schedules", text: "Region files come from GitHub Pages, which sees which ones you ask for."),
        Fact(title: "Live times and alerts", text: "Our relay on Cloudflare gets train lines and bus stops, never your exact location. A bus stop can show the area you’re in."),
        Fact(title: "Your IP address", text: "Every internet service named here can see it."),
        Fact(title: "Apple Watch and widgets", text: "Your Watch gets board readings, ride status, settings and trip directions. It can send ride heart rate back. Widgets use a local copy of readings and board artwork."),
        Fact(title: "iPhone backup", text: "It can include ride history, estimated trips and charges, board settings, your weight if you gave it, your saved places, the names of places you followed trips to, and the IDs your board, its motor and its battery report. Saved routes, heart rate readings and board photos are left out."),
        Fact(title: "Files you share", text: "Each is a separate copy that you control."),
    ]
    static let export = [
        Fact(title: "Included", text: "Boards, setups, photos, saved rides, routes, heart rate, trips, saved and recent places, and your terms decision."),
        Fact(title: "Estimates", text: "Trips and charges estimated from board readings."),
        Fact(title: "Large exports", text: "They come as several files. Keep them all."),
        Fact(title: "Sharing", text: "Share it only with someone you trust."),
    ]
    static let deleting = [
        Fact(title: "Apple Health", text: "Workouts saved there stay. Delete them in the Health app."),
        Fact(title: "Apple Watch", text: "A Watch out of reach clears its copies when it next connects."),
        Fact(title: "Your copies", text: "Files you shared and older backups stay."),
    ]
    static let widgets = [
        Fact(title: "Add one", text: "Touch and hold the Home Screen, tap Edit, then Add Widget."),
        Fact(title: "Find Coastal", text: "Search for Coastal and pick a size."),
    ]
    static let backup = [
        Fact(title: "Photos and routes", text: "They come with new boards and rides."),
        Fact(title: "Your board", text: "Pair it, then choose “Same board, new controller” in Garage."),
        Fact(title: "What you have", text: "Items already on this iPhone stay as they are."),
        Fact(title: "Saved places", text: "New ones are added. A Home or Work you already set stays."),
        Fact(title: "Not imported", text: "Pairing, permissions, agreements, heart rate, recent places and phone settings stay on the original phone."),
    ]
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
            Self(name: "Bluetooth", state: bluetooth, use: "Board readings and ride recording."),
            Self(name: "Location", state: location, use: "Trips, weather and ride maps, even with the screen locked."),
            Self(name: "Notifications", state: notifications, use: "Battery reserve, schedule and trip alerts."),
            Self(name: "Live Activities", state: ActivityAuthorizationInfo().areActivitiesEnabled ? "Allowed" : "Off",
                 use: "Rides and directions on the Lock Screen."),
            Self(name: "Save workouts", state: workouts, use: "Watch workouts. Heart rate and energy access is in the Health app."),
            Self(name: "Photos", state: "Only what you choose", use: "Your board’s picture.")
        ]
    }
}
