import SwiftUI
import UniformTypeIdentifiers

extension BoardSession {
    enum RideDeletion { case done, notSaved, filesLeft }

    /// The history goes first: a ride still in the list keeps its route, log and heart rate.
    func deleteRide(_ id: UUID, files: RouteStore) -> RideDeletion {
        guard deleteRide(id) else { return .notSaved }
        return deleteFiles(of: id, in: files) ? .done : .filesLeft
    }

    /// Everything kept outside the history for a ride that's already deleted. False when some of it is still here.
    func deleteFiles(of id: UUID, in files: RouteStore) -> Bool {
        let forgotten = forgetWaitingHeartRate(store: files)
        return files.delete(id) && forgotten
    }
}

struct RideList: View {
    let session: BoardSession
    private var p: Preferences { session.prefs }
    @State private var deletion: UUID?
    @State private var notDeleted = false
    /// A deleted ride whose route, log or heart rate is still on this iPhone.
    @State private var leftover: UUID?
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        Group {
            if p.rides.isEmpty {
                ContentUnavailableView {
                    Text("No rides yet")
                } description: {
                    Text("Tap Start ride on Board to record one.")
                }
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.road)
        .navigationTitle("Rides")
        .toolbar {
            if !p.rides.isEmpty { ToolbarItem(placement: .primaryAction) { export } }
        }
        .confirmationDialog("Delete this ride?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), titleVisibility: .visible, presenting: deletion) { id in
            Button("Delete ride", role: .destructive) {
                Task { delete(id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its route and heart rate go too. Health workouts stay. This can’t be undone.")
        }
        .alert("Couldn’t delete this ride", isPresented: $notDeleted) {
            Button("OK", role: .cancel) {}
        } message: { Text("The ride and its route are still here. Unlock your iPhone and try again.") }
        .alert("Some of this ride is still here", isPresented: Binding(
            get: { leftover != nil }, set: { if !$0 { leftover = nil } }
        ), presenting: leftover) { id in
            Button("Try again") {
                // After this alert closes, so a second failure can show it again.
                Task { leftover = session.deleteFiles(of: id, in: .shared) ? nil : id }
            }
            Button("Not now", role: .cancel) {}
        } message: { _ in
            Text("Coastal deleted the ride but not its saved route or heart rate. Unlock your iPhone and try again.")
        }
        .onDisappear { deletion = nil }
    }
    private func delete(_ id: UUID) {
        switch session.deleteRide(id, files: .shared) {
        case .done: break
        case .notSaved: notDeleted = true
        case .filesLeft: leftover = id
        }
        RideAnalysisCache.invalidate(id)
    }

    /// The latest ride leads with its route. The rest follow, smaller.
    private var list: some View {
        let trips = TripSummary.group(p.rides, trips: p.trips)
        return List {
            Section {
                if let latest = p.rides.first { row(latest, lead: true, trips: trips).listRowInsets(EdgeInsets()) }
            } header: {
                if session.demo { Text("Demo rides") }
            }
            .listRowBackground(Color.surface)
            Section {
                NavigationLink { RideSummary(session: session) } label: {
                    LabeledContent("All rides", value: "\(p.number(p.rides.reduce(0) { $0 + $1.miles })) \(p.unit)")
                }
                .accessibilityIdentifier("allRides")
            }
            .listRowBackground(Color.surface)
            if session.calibrationSuggestion != nil {
                Section { CalibrationCard(session: session) }.listRowBackground(Color.surface)
            }
            if p.rides.count > 1 {
                Section("Earlier") {
                    ForEach(p.rides.dropFirst()) { row($0, lead: false, trips: trips) }
                }
                .listRowBackground(Color.surface)
            }
            if session.calibrationSuggestion == nil, p.lastCalibrationChange != nil {
                Section { CalibrationCard(session: session) }.listRowBackground(Color.surface)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func row(_ ride: Ride, lead: Bool, trips: [UUID: TripSummary]) -> some View {
        let demo = session.demo && ride.source == "demo"
        return NavigationLink { RideDetail(session: session, ride: ride) } label: {
            if lead {
                VStack(alignment: .leading, spacing: 0) {
                    if demo || RouteStore.shared.exists(ride.id) {
                        RouteThumbnail(ride: ride, demo: demo, wide: true)
                    }
                    facts(ride, lead: true, trips: trips).padding(16)
                }
            } else {
                HStack(spacing: 12) {
                    if !typeSize.isAccessibilitySize { RouteThumbnail(ride: ride, demo: demo) }
                    facts(ride, lead: false, trips: trips)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationLinkIndicatorVisibility(lead ? .hidden : .automatic)
        .accessibilityIdentifier("rideRow")
        .swipeActions(allowsFullSwipe: false) {
            Button("Delete", role: .destructive) { deletion = ride.id }
        }
        // The same choice without a swipe.
        .contextMenu { Button("Delete", role: .destructive) { deletion = ride.id } }
    }

    private func facts(_ ride: Ride, lead: Bool, trips: [UUID: TripSummary]) -> some View {
        let large = typeSize.isAccessibilitySize
        let headline = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return VStack(alignment: .leading, spacing: 4) {
            headline {
                Text("\(p.rideDistance(ride.miles)) \(p.unit)")
                    .font(.system(lead ? .title : .title3, design: .rounded).weight(.bold)).monospacedDigit()
                if !large { Spacer() }
                Text(ride.timeText).font(.subheadline).foregroundStyle(Color.quiet)
            }
            Text(ride.startText()).font(.subheadline).foregroundStyle(Color.quiet)
            if ride.interrupted { Text("Partial ride").font(.subheadline).foregroundStyle(Color.caution) }
            if let trip = ride.tripID.flatMap({ trips[$0] }),
               // The newest leg carries the trip; the others say which leg they are.
               let text = trip.rides.last?.id == ride.id ? trip.text(p) : trip.position(of: ride) {
                Text(text).font(.subheadline).foregroundStyle(Color.quiet).accessibilityIdentifier("rideTrip")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var export: some View {
        Menu {
            ShareLink(item: RideDataFile(rides: p.rides, format: .csv), preview: SharePreview("Coastal rides.csv")) {
                Label("CSV", systemImage: "tablecells")
            }
            ShareLink(item: RideDataFile(rides: p.rides, format: .json), preview: SharePreview("Coastal rides.json")) {
                Label("JSON", systemImage: "curlybraces")
            }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
        }
        .accessibilityIdentifier("exportRides")
    }
}

extension Preferences {
    /// A ride's distance without its unit. One that barely moved says so instead of reading 0.00.
    func rideDistance(_ miles: Double) -> String {
        guard miles > 0 else { return "0" }
        return miles * conversion < 0.01 ? "<" + number(0.01 / conversion, digits: 2) : number(miles, digits: 2)
    }
}

extension Ride {
    /// "22 min", or "5 sec" for a ride under a minute.
    var timeText: String {
        Duration.seconds(duration < 60 ? duration.rounded(.down) : (duration / 60).rounded() * 60)
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
    }

    /// "Wed, Dec 23 at 5:15 PM", with the year once it isn't this one.
    func startText(now: Date = .now) -> String {
        let style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()
        return start.formatted(Calendar.current.isDate(start, equalTo: now, toGranularity: .year) ? style : style.year())
    }
}

/// Ride statistics for sharing. Built only when the rider picks a format, so nothing is prepared in advance.
/// Board and battery identifiers are left out.
struct RideDataFile: Transferable {
    enum Format { case csv, json }
    let rides: [Ride]
    let format: Format

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { file in Data(Self.csv(file.rides).utf8) }
            .exportingCondition { $0.format == .csv }
            .suggestedFileName("Coastal rides.csv")
        DataRepresentation(exportedContentType: .json) { file in Data(try RideExport.json(file.rides).utf8) }
            .exportingCondition { $0.format == .json }
            .suggestedFileName("Coastal rides.json")
    }

    static func csv(_ rides: [Ride]) -> String {
        (["date_utc,duration_s,miles,peak_mph,battery_start,battery_end,wheel_mm,pulley_teeth,modes,celsius,interrupted"] + rides.map {
            "\($0.start.ISO8601Format()),\(Int($0.duration)),\($0.miles),\($0.peak),\($0.initial),\($0.remaining),\($0.setup.diameter),"
                + "\($0.setup.teeth),\(RideExport.modes($0)),\($0.celsius.map { String($0) } ?? ""),\($0.interrupted)"
        }).joined(separator: "\n")
    }
}

/// Manual distance adjustment from a measured course. Reached from Wheels; the GPS
/// suggestion card is the everyday path.
struct RideCalibration: View {
    let session: BoardSession
    let ride: Ride
    @State private var reference = ""
    @State private var confirm = false
    private var p: Preferences { session.prefs }
    private var tuned: Setup? {
        guard let n = Double(reference.replacingOccurrences(of: ",", with: ".")) ?? (try? Double(reference, format: .number))
        else { return nil }
        return ride.setup.calibrated(referenceMiles: n / p.conversion, measuredMiles: ride.miles)
    }

    /// The same board and setup, connected and parked, with a clean ride of a mile or more.
    static func available(_ ride: Ride, session: BoardSession) -> Bool {
        session.active == nil && ride.canCalibrate && session.prefs.setup == ride.setup &&
            session.source == ride.source && session.connected
    }

    var body: some View {
        Form {
            Section(ride.startText()) {
                LabeledContent("Setup", value: ride.setupTitle)
                LabeledContent("Distance", value: "\(p.number(ride.miles, digits: 2)) \(p.unit)")
                if let miles = ride.gpsMiles {
                    LabeledContent("GPS distance", value: "\(p.number(miles, digits: 2)) \(p.unit)")
                    if !ride.gpsReliable { Text("GPS had gaps.").font(.footnote).foregroundStyle(Color.quiet) }
                }
            }
            .listRowBackground(Color.surface)
            if Self.available(ride, session: session) {
                Section {
                    TextField("Measured route in \(p.unit)", text: $reference).keyboardType(.decimalPad)
                    if let gps = ride.gpsMiles, ride.gpsReliable, gps >= 1 {
                        Button("Use GPS distance") {
                            reference = (gps * p.conversion).formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
                        }
                    }
                    if let tuned {
                        LabeledContent("Distance adjustment", value: (tuned.calibration - 1)
                            .formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always())))
                    }
                    Button("Apply") { confirm = true }.disabled(tuned == nil)
                } header: { Text("Measured distance") } footer: {
                    Text("Applies to future rides.")
                }
                .listRowBackground(Color.surface)
            }
        }
        .scrollContentBackground(.hidden).background(Color.road)
        .navigationTitle("Calibrate distance").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Adjust distance for this setup?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Apply") {
                if let tuned, !session.awaitingMileage, Self.available(ride, session: session) { session.prefs.setup = tuned }
            }
        }
    }
}
