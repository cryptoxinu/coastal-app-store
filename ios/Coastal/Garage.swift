import SwiftUI
import os

struct Garage: View {
    @discardableResult
    static func deleteLocationHistory(routes: RouteStore = .shared, legacyFile: URL = LegacyTransitHistory.file) async -> Bool {
        let removed = routes.deleteAllRoutes()
        RideAnalysisCache.removeAll()
        // Retry a legacy cleanup that may have failed while the phone was locked.
        do {
            try LegacyTransitHistory.remove(legacyFile)
            return removed
        } catch {
            Logger(subsystem: "Coastal", category: "Garage").error("Legacy location history not deleted, code \((error as NSError).code).")
            return false
        }
    }

    static let notDeleted = "Some routes or trip history couldn’t be deleted. Unlock your iPhone and try again."

    @Bindable var session: BoardSession

    let state: CoastalState
    let reset: () -> Void
    let openBoard: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var guide = false

    private var p: Preferences { session.prefs }

    var body: some View {
        List {
            if state.access.permits(.pairing) || session.demo { settings }
            Section("Help & privacy") {
                if !state.access.allowed {
                    Button("Review terms") { state.access.reviewing = true }
                }
                Button("How to pair") { guide = true }.tint(Color.ink).disabled(session.active != nil)
                NavigationLink("How Coastal works") { HowItWorksView(session: session) }.accessibilityIdentifier("howItWorks")
                if state.access.permits(.controls) {
                    NavigationLink("Remote") { ControllerView(session: session) }
                    NavigationLink("Readings") { Diagnostics(session: session) }
                    NavigationLink("Battery log") { BatteryLog(session: session) }
                }
                NavigationLink("Legal & privacy") { PrivacyView(state: state, shown: session, reset: reset) }
                    .accessibilityIdentifier("privacy")
            }
            Section {
                if let url = SupportLinks.github { SwiftUI.Link(destination: url) { Label("Star on GitHub", systemImage: "star") } }
                if let url = SupportLinks.post { SwiftUI.Link(destination: url) { Label("Like on X", systemImage: "heart") } }
                if let url = SupportLinks.profile { SwiftUI.Link(destination: url) { Label("Follow on X", systemImage: "person.badge.plus") } }
            } header: { Text("Show some love") } footer: { Text("Coastal is free. A star helps other riders find it.") }
                .tint(Color.ink)
            if state.access.permits(.controls), session.savedID != nil, !session.demo {
                Section {
                    ConfirmButton(title: "Forget board", question: "Forget \(p.profile.title)?", confirm: "Forget board",
                                  detail: "Its photo, settings and learned range go. Your setups and rides stay. This can’t be undone.") {
                        if session.canSwitchBoard { session.disconnect(forget: true) }
                    }.disabled(!session.canSwitchBoard)
                }
            }
        }
        .scrollContentBackground(.hidden).background(Color.road)
        .navigationTitle("Garage")
        .sheet(isPresented: $guide) {
            PairingGuide(guide: session.pairingSteps, canConnect: state.access.permits(.pairing) && !session.demo) {
                guide = false
                guard state.access.permits(.pairing), !session.demo, session.canSwitchBoard else { return }
                session.disconnect()
                openBoard()
                session.scan()
            }
            .sessionAlerts(session)
        }
        .toolbar {
            if session.demo {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Leave demo") { session.disconnect() }.disabled(session.active != nil)
                }
            }
        }
    }

    @ViewBuilder private var settings: some View {
        Section {
            NavigationLink { WheelSettings(session: session) } label: {
                card(p.profile, selected: true)
            }.accessibilityIdentifier("yourBoard")
            ForEach(p.profiles.filter { $0.id != p.selected }) { profile in
                if let id = profile.peripheral {
                    Button {
                        session.selectBoard(id)
                        openBoard()
                    } label: { card(profile, selected: false) }
                    .disabled(!session.canSwitchBoard)
                    .accessibilityHint("Switches to this board.")
                } else if profile.restored {
                    card(profile, selected: false)
                }
            }
            if !session.demo {
                Button("Add board") {
                    guard session.canSwitchBoard else { return }
                    session.disconnect()
                    openBoard()
                    session.scan()
                }.disabled(!session.canSwitchBoard)
                TransferBoardButton(session: session)
                if session.savedID != nil {
                    Toggle("Connect automatically", isOn: $session.autoConnect)
                    if session.connected {
                        Button("Disconnect") { session.disconnect() }.tint(Color.ink).disabled(!session.canSwitchBoard)
                    }
                }
            }
        } header: { Text("Boards") } footer: {
            if session.active != nil { Text("Finish your ride to switch boards.") }
        }
        Section("Riding") {
            NavigationLink("Odometer & trip") { MileageView(session: session) }
            Toggle("GPS speed", isOn: $session.prefs.useGPS)
                .disabled(!session.canSwitchBoard || session.demo)
            Toggle("Save ride routes", isOn: $session.prefs.keepRoutes)
                .disabled(session.active != nil || session.demo || !p.useGPS)
            LocationFactsLink()
        }
        Section("Watch & widgets") {
            NavigationLink("Apple Watch") {
                WatchSettings(dashboard: $session.prefs.watchLayout, setup: p.activeSetup?.name ?? p.setup.watchLabel, preferences: p)
            }.disabled(session.demo)
            NavigationLink("Home Screen widgets") { FactsPage(title: "Home Screen widgets", facts: Facts.widgets) }
        }
        Section("Units & alerts") {
            Picker("Units", selection: $session.prefs.metric) {
                Text("Miles").tag(false)
                Text("Kilometers").tag(true)
            }.disabled(!session.canSwitchBoard)
            LowBatteryAlertToggle(session: session)
        }
    }

    private func card(_ profile: BoardProfile, selected: Bool) -> some View {
        let wheels = p.setups.first { $0.id == profile.activeSetup }
        let setup = Setup(model: profile.model, parts: wheels?.parts, id: wheels?.id)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            BoardArtwork(setup: setup, underside: profile.underneath, look: profile.look, color: wheels?.color ?? .charcoal)
                .frame(width: 88, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(profile.title).font(.headline).foregroundStyle(Color.ink)
                    if selected {
                        Image(systemName: "checkmark.circle.fill").font(.subheadline).foregroundStyle(Color.charge)
                            .accessibilityLabel("Current board")
                    }
                }
                Text(detail(profile, wheels: wheels, selected: selected)).font(.footnote).foregroundStyle(Color.quiet)
            }.multilineTextAlignment(.leading)
        }.padding(.vertical, 4).accessibilityElement(children: .combine)
    }

    /// The setup, then what a rider can't see from the mark: that it's connected, sample data or waiting to be paired.
    private func detail(_ profile: BoardProfile, wheels: WheelSetup?, selected: Bool) -> String {
        let setup = wheels?.name ?? (profile.model == nil ? "Model unknown" : "Stock")
        if selected { return session.demo ? setup + " · Demo" : session.connected ? setup + " · Connected" : setup }
        return profile.restored ? "From backup · Pair to connect" : setup
    }
}

/// The model Coastal shows: detected by default, or the rider's pick when the controller reports another
/// model. The pick changes the stock parts and range Coastal assumes. Nothing is sent to the board.
struct BoardModelPicker: View {
    @Binding var prefs: Preferences

    var body: some View {
        Picker(selection: Binding(get: { prefs.profile.override }, set: { prefs.setModel($0, reported: false) })) {
            Text("Automatic").tag(BoardModel?.none)
            ForEach(BoardModel.allCases) { model in Text(model.name).tag(BoardModel?.some(model)) }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(prefs.shownModel?.name ?? "Not detected yet")
                    Text(note).font(.caption).foregroundStyle(Color.quiet)
                }
            } icon: { Image(systemName: "skateboard") }
        }
        .accessibilityIdentifier("boardModel")
    }

    private var note: String {
        guard let model = prefs.shownModel else { return "Connect or choose a model" }
        let stock = "Stock " + model.stockParts
        if prefs.profile.override != nil {
            return prefs.profile.reported.map { "Your pick · board reports \($0.shortName)" } ?? "Your pick · " + stock
        }
        return "Detected · " + stock
    }
}

/// What changed since Coastal last trusted this board, and the one way to accept it.
struct BoardReview: View {
    let session: BoardSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                if session.boardDifferences.isEmpty {
                    Text(session.boardChanged ? "Waiting for the board…" : "Nothing changed.")
                } else {
                    ForEach(session.boardDifferences, id: \.self) { Text($0.prefix(1).uppercased() + $0.dropFirst()) }
                }
            } header: { Text("Changed") } footer: { Text("Use the new details only if you changed this board yourself.") }
            Section {
                if session.state == .offline {
                    Button("Connect") { session.connect() }
                } else {
                    Button("Use new details") {
                        session.useNewDetails(on: session.linkID)
                        dismiss()
                    }.disabled(!session.canUseNewDetails)
                }
            }
        }.scrollContentBackground(.hidden).background(Color.road)
        .navigationTitle("Board changed").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

struct Diagnostics: View {
    @State private var remove = false
    let session: BoardSession
    private var board: Snapshot { session.board }
    var body: some View {
        List {
            Section {
                LabeledContent("Model", value: board.display(.model))
                LabeledContent("Firmware", value: board.display(.firmware))
                LabeledContent("Modes", value: board.display(.modeCount))
                if let note = board.fewerModes {
                    Text(note).foregroundStyle(Color.caution)
                }
                if let count = board.byte(.modeCount), count < 3 {
                    Label(ControlLock.modes(count).text, systemImage: "exclamationmark.triangle").foregroundStyle(Color.caution)
                }
                LabeledContent("Stock odometer", value: session.prefs.number(board.stockMiles) + " " + session.prefs.unit)
                if let id = session.savedID, !session.demo { LabeledContent("Board ID", value: String(id.uuidString.suffix(4))) }
                if let detail = session.failureDetail { LabeledContent("Last problem", value: detail) }
            } header: { Text("Board details") }
            beamsAccess
            if session.baseline != nil {
                Section {
                    if session.boardChanged {
                        NavigationLink("Review changes") { BoardReview(session: session) }
                    }
                    Button("Remove board details", role: .destructive) { remove = true }
                        .disabled(session.active != nil || session.pending != nil)
                }
            }
            if !session.connected { Text("Connect to load readings.").foregroundStyle(Color.quiet) }
            ForEach(["Board", "Battery", "Beams", "Device"], id: \.self) { title in
                let available = Field.allCases.filter {
                    session.discovered.contains($0) && group($0) == title
                }
                if !available.isEmpty {
                    Section(title) {
                        ForEach(available) { field in
                            DisclosureGroup {
                                if let flags = session.access[field] {
                                    Text(flags.channels).font(.caption)
                                    Text(flags.status(field, on: board)).font(.subheadline.bold())
                                }
                                Text(field.uuid).font(.caption.monospaced()).textSelection(.enabled)
                                if let data = board.values[field] {
                                    Text(data.map { String(format: "%02X", $0) }.joined(separator: " "))
                                        .font(.caption.monospaced()).textSelection(.enabled)
                                }
                                if let time = board.dates[field] { Text(time, style: .time).font(.caption) }
                            } label: { LabeledContent(field.label, value: board.display(field)) }
                        }
                    }
                }
            }
            if session.connected {
                Section("Readings") {
                    LabeledContent("Found", value: "\(session.discovered.count)")
                    LabeledContent("Received", value: "\(board.values.count)")
                    if !session.demo {
                        DisclosureGroup("Other readings") {
                            ForEach(Field.allCases.filter { board.values[$0] == nil }) { field in
                                LabeledContent(field.label, value: session.access[field]?.status(field, on: board)
                                               ?? (session.discoveryComplete ? "Not offered" : "Not discovered"))
                            }
                        }
                    }
                    ShareLink(item: report) { Label("Share report", systemImage: "square.and.arrow.up") }
                }
            }
        }.scrollContentBackground(.hidden).background(Color.road)
        .navigationTitle("Readings").navigationBarTitleDisplayMode(.inline)
        .onAppear { session.inspecting = true }
        .onDisappear { session.inspecting = false }
        .confirmationDialog("Remove board details?", isPresented: $remove, titleVisibility: .visible) {
            Button("Remove and disconnect", role: .destructive) { session.removeBaseline() }
        } message: {
            Text("Coastal disconnects and reads them again when you connect. This can’t be undone.")
        }
    }

    /// What each Beams characteristic offers, on one screen with Last problem above it.
    @ViewBuilder private var beamsAccess: some View {
        let fields = Field.allCases.filter { $0.beams && session.access[$0] != nil }
        if !fields.isEmpty {
            Section {
                ForEach(fields) { field in
                    LabeledContent(field.label, value: session.access[field]?.properties ?? "—")
                        .accessibilityIdentifier("beamsAccess-" + field.rawValue)
                }
            } header: { Text("Beams access") } footer: {
                Text("Coastal changes only settings tested on this model and firmware.")
            }
        }
    }

    private func group(_ f: Field) -> String {
        if f.beams { return "Beams" }
        if f.service == Field.vehicle { return "Board" }
        return f.service == "180A" ? "Device" : "Battery"
    }

    private var report: String {
        let context = session.demo ? "demo" : "board"
        return "Coastal • \(context) • \(session.prefs.shownModel?.name ?? "No model") • \(session.prefs.setup.detail)\n" +
            board.report(access: session.access, simulated: session.demo, discoveryComplete: session.discoveryComplete) +
            (session.failureDetail.map { "\nLast problem · " + $0 } ?? "")
    }
}
