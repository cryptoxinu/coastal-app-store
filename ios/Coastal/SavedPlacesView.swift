import MapKit
import SwiftUI

extension SavedPlace.Kind {
    var icon: String {
        switch self {
        case .home: "house.fill"
        case .work: "briefcase.fill"
        case .other: "bookmark.fill"
        }
    }
    var addTitle: String {
        switch self {
        case .home: "Add home"
        case .work: "Add work"
        case .other: "Add a place"
        }
    }
}

/// A saved place in a list: what it's called, then where it is.
struct SavedPlaceLabel: View {
    let place: SavedPlace

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name)
                Text(place.detail).font(.caption).foregroundStyle(Color.quiet).lineLimit(2)
            }
        } icon: { Image(systemName: place.kind.icon) }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}

/// Saved places in Plan's search: tap one to go there, or add the ones still missing.
struct SavedPlacesSection: View {
    let model: PlanModel
    let choose: (SavedPlace) -> Void
    let open: (SavedPlacesSheet) -> Void

    var body: some View {
        Section {
            if let problem = model.savedProblem { Text(problem).foregroundStyle(Color.quiet) }
            ForEach(model.saved) { place in
                Button { choose(place) } label: { SavedPlaceLabel(place: place) }.accessibilityIdentifier("saved-\(place.name)")
            }
            ForEach(Self.missing(model.saved), id: \.self) { kind in
                Button { open(.add(kind)) } label: { Label(kind.addTitle, systemImage: kind == .other ? "plus" : kind.icon) }
            }
        } header: {
            HStack {
                Text("Saved places")
                Spacer()
                if !model.saved.isEmpty {
                    Button { open(.list) } label: { Text("Edit").tapArea() }.accessibilityLabel("Edit saved places")
                }
            }.textCase(nil)
        }
    }

    /// Home and Work until they are set. Another place can always be added.
    static func missing(_ saved: [SavedPlace]) -> [SavedPlace.Kind] {
        [.home, .work].filter { kind in !saved.contains { $0.kind == kind } } + [.other]
    }
}

/// Home, Work and the rest in one row under "Where are you going?", so a usual trip is one tap.
struct SavedPlaceButtons: View {
    let places: [SavedPlace]
    let choose: (SavedPlace) -> Void

    /// One long name mustn't push the others off the screen.
    static func short(_ name: String) -> String {
        name.count > 20 ? name.prefix(19).trimmingCharacters(in: .whitespaces) + "…" : name
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(places) { place in
                    Button { choose(place) } label: {
                        Label(Self.short(place.name), systemImage: place.kind.icon).font(.subheadline.weight(.semibold)).lineLimit(1)
                            .padding(.horizontal, 14).frame(minHeight: 44).background(Color.raised, in: Capsule())
                    }
                    .buttonStyle(PressStyle()).accessibilityLabel("Go to \(place.name)").accessibilityIdentifier("goto-\(place.name)")
                }
            }.padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        // A capsule this wide with larger text would hold one word.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, -20)
    }
}

/// What the saved places sheet opens on.
enum SavedPlacesSheet: Identifiable {
    case list, add(SavedPlace.Kind), keep(PlanPlace)

    var id: String {
        switch self {
        case .list: "list"
        case .add(let kind): kind.rawValue
        case .keep(let place): place.name
        }
    }
}

struct SavedPlacesView: View {
    let model: PlanModel
    let session: BoardSession
    let start: SavedPlacesSheet
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            switch start {
            case .list: list
            case .add(let kind): SavedPlaceEditor(model: model, session: session, kind: kind, cancels: true)
            case .keep(let place): SavedPlaceEditor(model: model, session: session, kind: .other, keeping: place, cancels: true)
            }
        }.preferredColorScheme(.dark)
    }

    private var list: some View {
        List {
            Section {
                ForEach(model.saved) { place in
                    NavigationLink { SavedPlaceEditor(model: model, session: session, kind: place.kind, editing: place) } label: { SavedPlaceLabel(place: place) }
                }
                .onDelete { rows in
                    let ids = rows.map { model.saved[$0].id }
                    do { for id in ids { try model.removeSaved(id) } } catch { problem = SavedPlaceEditor.notSaved }
                }
                ForEach(SavedPlacesSection.missing(model.saved), id: \.self) { kind in
                    NavigationLink { SavedPlaceEditor(model: model, session: session, kind: kind) } label: {
                        Label(kind.addTitle, systemImage: kind == .other ? "plus" : kind.icon)
                    }
                }
            } footer: { Text("Saved on this iPhone. Your iPhone backup and exports include them.") }
            if let problem { Text(problem) }
        }
        .scrollContentBackground(.hidden).background(Color.road)
        .navigationTitle("Saved places").navigationBarTitleDisplayMode(.inline).solidTitle()
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

/// Sets a place's name and where it is. Nothing changes until Save.
struct SavedPlaceEditor: View {
    let model: PlanModel
    let session: BoardSession
    let kind: SavedPlace.Kind
    let original: SavedPlace?
    /// On its own in a sheet, so it needs a way out that a back button would give.
    let cancels: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var address: String?
    @State private var spot: Spot?
    /// The name Coastal suggested, which a new address may replace. A name the rider typed stays.
    @State private var suggested: String
    @State private var query = ""
    @State private var search = PlanSearch()
    @State private var locator = PlanLocator()
    @State private var lookup: Task<Void, Never>?
    @State private var choosingPoint = false
    @State private var problem: String?
    @FocusState private var searching: Bool

    static let notSaved = "Couldn’t save this place. Unlock your iPhone, free some space and try again."

    init(model: PlanModel, session: BoardSession, kind: SavedPlace.Kind, editing: SavedPlace? = nil, keeping: PlanPlace? = nil, cancels: Bool = false) {
        self.model = model
        self.session = session
        self.kind = kind
        self.cancels = cancels
        original = editing
        let suggestion = keeping.flatMap { $0.isPoint ? nil : $0.name } ?? ""
        _name = State(initialValue: editing?.name ?? suggestion)
        _suggested = State(initialValue: suggestion)
        _address = State(initialValue: editing?.address ?? keeping.flatMap { $0.isPoint ? nil : $0.name })
        _spot = State(initialValue: editing?.spot ?? keeping?.spot)
    }

    private var draft: SavedPlace? {
        spot.map { SavedPlace(id: original?.id ?? UUID(), kind: kind, name: name, address: address, spot: $0) }.flatMap { $0.valid ? $0 : nil }
    }
    private var title: String { SavedPlace.fixedName(kind) ?? (original == nil ? "New place" : "Edit place") }

    var body: some View {
        List {
            if kind == .other {
                Section("Name") {
                    TextField("Name", text: $name, prompt: Text("Gym, school, a friend’s").foregroundStyle(Color.quiet))
                        .onChange(of: name) { _, value in if value.count > SavedPlace.nameLimit { name = String(value.prefix(SavedPlace.nameLimit)) } }
                        .submitLabel(.done).frame(minHeight: 44).accessibilityIdentifier("placeName")
                }.listRowBackground(Color.surface)
            }
            if let spot { chosen(spot) } else { finder }
            if let problem { Text(problem).listRowBackground(Color.clear) }
            if let original {
                Section {
                    ConfirmButton(title: "Delete place", question: "Delete \(original.name)?", confirm: "Delete",
                                  detail: "Trips and rides you saved stay.") {
                        do { try model.removeSaved(original.id); dismiss() } catch { problem = Self.notSaved }
                    }
                }.listRowBackground(Color.surface)
            }
        }
        .scrollContentBackground(.hidden).background(Color.road).scrollDismissesKeyboard(.immediately)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline).solidTitle()
        .toolbar {
            if cancels { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(draft == nil)
                    .accessibilityHint(spot == nil ? "Choose where it is first." : draft == nil ? "Name the place first." : "")
            }
        }
        .sheet(isPresented: $choosingPoint) {
            PlanPointPicker(title: "Choose place", region: search.region) { set($0) }.sessionAlerts(session)
        }
        .onAppear {
            search.follow(model.search)
            if spot == nil { searching = true }
        }
        .onDisappear {
            lookup?.cancel()
            locator.stop()
        }
        .onChange(of: query) { _, text in
            lookup?.cancel()
            lookup = nil
            // A search the rider started wins over a location that arrives late.
            if !text.isEmpty { locator.stop() }
            problem = nil
            search.update(text)
        }
        .onChange(of: locator.state) { _, state in
            switch state {
            case .found(let spot): set(PlanPlace(point: spot))
            case .denied: problem = "Location is off. Search for an address instead."
            case .approximate: problem = "Precise Location is off. Search for an address instead."
            case .failed: problem = "Couldn’t find your location. Try again outside."
            case .idle, .finding: break
            }
        }
    }

    @ViewBuilder private func chosen(_ spot: Spot) -> some View {
        Section("Where") {
            Text(address ?? "Point on the map").frame(minHeight: 44, alignment: .leading).accessibilityIdentifier("placeAddress")
            Map(initialPosition: .region(MKCoordinateRegion(center: spot.coordinate, latitudinalMeters: 500, longitudinalMeters: 500)),
                interactionModes: []) { Marker("", systemImage: kind.icon, coordinate: spot.coordinate).tint(Color.ember) }
                .frame(height: 150).listRowInsets(EdgeInsets()).allowsHitTesting(false).accessibilityHidden(true)
            Button("Change address") {
                self.spot = nil
                address = nil
                query = ""
                searching = true
            }
        }.listRowBackground(Color.surface)
    }

    @ViewBuilder private var finder: some View {
        Section("Where") {
            HStack {
                TextField("Address or place", text: $query, prompt: Text("Search for an address").foregroundStyle(Color.quiet))
                    .focused($searching).submitLabel(.search).autocorrectionDisabled().frame(minHeight: 44)
                    .accessibilityIdentifier("placeSearch")
                    .onSubmit {
                        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !typed.isEmpty else { return }
                        let request = MKLocalSearch.Request()
                        request.naturalLanguageQuery = typed
                        find(request, address: nil)
                    }
                if lookup != nil || locator.state == .finding { ProgressView() }
            }
            if query.isEmpty {
                if model.canChooseLocation {
                    Button { locate() } label: { Label("Use my location", systemImage: "location") }
                }
                Button { searching = false; choosingPoint = true } label: { Label("Choose on map", systemImage: "mappin.and.ellipse") }
            }
            #if DEBUG
            if let sample = search.sample { Button(sample.name) { set(sample) }.accessibilityIdentifier("samplePlace") }
            #endif
            if search.failed { Text("Search isn’t available. Check your connection.").foregroundStyle(Color.quiet) }
            ForEach(search.results, id: \.self) { result in
                Button {
                    find(MKLocalSearch.Request(completion: result), address: [result.title, result.subtitle].filter { !$0.isEmpty }.joined(separator: ", "))
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title)
                        if !result.subtitle.isEmpty { Text(result.subtitle).font(.caption).foregroundStyle(Color.quiet) }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
            }
        }.listRowBackground(Color.surface).buttonStyle(.plain)
        if query.isEmpty, !model.otherRecent.isEmpty {
            Section("Recent places") {
                ForEach(model.otherRecent, id: \.spot) { place in Button(place.name) { set(place) } }
            }.listRowBackground(Color.surface).buttonStyle(.plain)
        }
    }

    private func locate() {
        problem = nil
        searching = false
        // Asking twice in the same place gives the same answer, which wouldn't count as a change.
        if case .found(let spot) = locator.state { set(PlanPlace(point: spot)) } else { locator.find() }
    }

    private func find(_ request: MKLocalSearch.Request, address: String?) {
        guard lookup == nil else { return }
        problem = nil
        lookup = Task {
            do {
                let place = try await search.resolve(request)
                guard !Task.isCancelled else { return }
                if let place { set(place, address: address) } else { problem = "No results." }
            } catch {
                guard !Task.isCancelled else { return }
                problem = (error as? MKError)?.code == .placemarkNotFound ? "No results." : PlanFailure(error).message
            }
            lookup = nil
        }
    }

    private func set(_ place: PlanPlace, address: String? = nil) {
        // A location still on its way mustn't replace the place the rider just chose.
        locator.stop()
        problem = nil
        searching = false
        spot = place.spot
        self.address = place.isPoint ? nil : address ?? place.name
        guard kind == .other, name.isEmpty || name == suggested else { return }
        suggested = place.isPoint ? "" : String(place.name.prefix(SavedPlace.nameLimit))
        name = suggested
    }

    private func save() {
        guard let draft else { return }
        do {
            try model.save(draft)
            dismiss()
        } catch SavedPlaceStore.Problem.full {
            problem = "You have \(SavedPlaceStore.limit) saved places. Delete one to add another."
        } catch { problem = Self.notSaved }
    }
}
