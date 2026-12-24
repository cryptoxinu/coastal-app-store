import SwiftUI

/// Stock parts for the shown model, or the rider's own wheel size and pulley.
struct WheelSettings: View {
    @Bindable var session: BoardSession
    private var p: Preferences { session.prefs }
    private var current: Setup { p.setup }
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editor: WheelSetup?
    @State private var remove: WheelSetup?
    @State private var ordering = false

    var body: some View {
        VStack(spacing: 0) {
            Deck(prefs: p).id(p.profile.underneath)
                .frame(height: typeSize.isAccessibilitySize ? 104 : 160)
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            List {
                if !session.canSwitchBoard {
                    Text(session.active != nil ? "Finish your ride to switch setups." : "Wait for the board to finish updating.")
                        .foregroundStyle(Color.caution)
                }
                DashboardSettings(session: session)
                wheels.disabled(!session.canSwitchBoard)
                Section("Name") {
                    TextField("Name", text: Binding(get: { p.profile.name }, set: {
                        session.prefs.profile.name = String($0.prefix(32))
                    }), prompt: Text(session.boardName)).autocorrectionDisabled().submitLabel(.done).frame(minHeight: 44)
                        .accessibilityLabel("Name").accessibilityIdentifier("Name")
                }
                Section {
                    BoardModelPicker(prefs: $session.prefs).disabled(!session.canSwitchBoard)
                    if session.connected, session.discoveryComplete {
                        NavigationLink("Board details") { BoardDetails(session: session) }
                    }
                } header: { Text("Board model") } footer: { Text(BoardDetails.modelNote) }
                Section {
                    NavigationLink("Battery & range") { BatteryView(session: session) }
                    if p.shownModel != nil { calibration.disabled(!session.canSwitchBoard) }
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .environment(\.editMode, .constant(ordering ? .active : .inactive))
        }
        .background(Color.road)
        .navigationTitle("Your board").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(item: $editor) { item in
            SetupEditor(session: session, item: item, editing: p.setups.contains { $0.id == item.id })
                .sessionAlerts(session)
        }
        .confirmationDialog("Delete this setup?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
                            titleVisibility: .visible, presenting: remove) { item in
            Button("Delete setup", role: .destructive) {
                if session.canSwitchBoard { session.prefs.deleteSetup(item.id) }
            }
        } message: { item in Text("Boards using \(item.name) return to stock. Saved rides keep their setup.") }
    }

    private var wheels: some View {
        Section {
            option(nil).accessibilityIdentifier("stockSetup")
            ForEach(p.setups) { item in
                option(item)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", role: .destructive) { remove = item }.tint(Color.stop)
                        Button("Edit") { editor = item }.tint(Color.ember)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button("Duplicate") { duplicate(item) }.tint(Color.raised)
                    }
                    // The same choices without a swipe.
                    .contextMenu {
                        Button("Edit") { editor = item }
                        Button("Duplicate") { duplicate(item) }
                        Button("Delete", role: .destructive) { remove = item }
                    }
            }
            .onMove { indices, offset in
                session.prefs.setups.move(fromOffsets: indices, toOffset: offset)
            }
            Button {
                editor = WheelSetup(name: "", mm: p.shownModel?.wheelMM ?? 80,
                                    teeth: p.shownModel?.pulleyTeeth ?? 56, color: .charcoal)
            } label: { Label("New setup", systemImage: "plus").frame(minHeight: 44) }
            .disabled(ordering).accessibilityIdentifier("newSetup")
        } header: {
            HStack {
                Text("Wheels & pulley")
                Spacer()
                if p.setups.count > 1 {
                    Button(ordering ? "Done" : "Reorder") { ordering.toggle() }.frame(minHeight: 44)
                }
            }
        } footer: {
            if !p.setups.isEmpty { Text("Touch and hold a setup to edit it.") }
        }
    }

    private func duplicate(_ item: WheelSetup) {
        editor = WheelSetup(name: String(item.name.prefix(27)) + " copy", mm: item.mm, teeth: item.teeth, color: item.color)
    }

    private func option(_ item: WheelSetup?) -> some View {
        let selected = p.profile.activeSetup == item?.id
        let setup = p.setup(for: item)
        return Button {
            guard session.canSwitchBoard else { return }
            session.prefs.profile.activeSetup = item?.id
        } label: {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                if setup.stock && setup.model == nil { Image(systemName: "circle.dotted").frame(width: 44) }
                else { HubDetail(setup: setup, color: item?.color ?? .charcoal).frame(width: 44, height: 44) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item?.name ?? "Stock").font(.headline).foregroundStyle(Color.ink)
                    Text(setup.detail).font(.footnote).foregroundStyle(Color.quiet)
                }
                Spacer()
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.ember).accessibilityHidden(true) }
            }.frame(minHeight: 48).contentShape(Rectangle())
        }
        .accessibilityLabel((item?.name ?? "Stock") + ", " + setup.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var calibration: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Distance adjustment", value: current.calibration == 1 ? "None" : (current.calibration - 1).formatted(.percent.precision(.fractionLength(2)).sign(strategy: .always())))
            if current.calibration != 1 {
                // Its own style, or a tap anywhere in this row would press it.
                Button("Reset") { session.prefs.setup.calibration = 1 }.buttonStyle(.borderless)
                    .accessibilityLabel("Reset distance adjustment")
            }
            CalibrationCard(session: session)
            // The manual form for a measured course. GPS suggestions above are the everyday path.
            if let ride = p.rides.first(where: { RideCalibration.available($0, session: session) }) {
                NavigationLink { RideCalibration(session: session, ride: ride) } label: {
                    Text("Use a measured ride").frame(minHeight: 44)
                }
                .accessibilityIdentifier("measuredCalibration")
            }
        }
    }
}
