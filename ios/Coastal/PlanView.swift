import MapKit
import SwiftUI

struct PlanView: View {
    let session: BoardSession
    /// Owned by the app, so a guided trip's promise is bound and closed whichever tab shows.
    let model: PlanModel
    @Environment(RiderAccess.self) private var access
    @Environment(TripSession.self) private var trips
    @State private var starting: TripStart?
    private enum Field: String, Identifiable { case from = "From", to = "To"; var id: String { rawValue } }
    @State private var fromQuery = ""
    @State private var toQuery = ""
    @State private var choosingPoint: Field?
    @State private var editingPlaces: SavedPlacesSheet?
    @State private var editingBattery = false
    @State private var choosingTime = false
    @State private var showStreets = true
    @State private var showLegend = false
    @State private var searchProblem: String?
    @State private var expanded = false
    @State private var moreDetails = false
    @State private var showSteps = false
    @State private var headerHeight: CGFloat = 116
    @State private var visible = false
    @State private var recenter = 0
    @State private var handoff = PlanHandoff(opener: PlanMaps.forLaunch)
    @GestureState private var drag: CGFloat = 0
    @FocusState private var focused: Field?
    @State private var editing: Field?
    @Namespace private var modeSpace
    @Environment(\.scenePhase) private var scene
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var rangeSize: CGFloat = 44
    @ScaledMetric(relativeTo: .largeTitle) private var totalSize: CGFloat = 46
    @ScaledMetric(relativeTo: .title2) private var totalUnitSize: CGFloat = 22
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var prefs: Preferences { session.prefs }
    private var boardKey: String? { session.demo ? "demo" : session.savedID?.uuidString }
    /// Trip checks belong to one real board. Demo rides never become checks.
    private var checkBoard: String? { PlanModel.checkBoard(session) }
    /// Without a saved board, a typed battery level still works.
    private var current: PlanRider {
        let rider = PlanRider(session, saved: model.savedCharge(boardKey ?? "none"), timing: model.timing(for: checkBoard))
        #if DEBUG
        if !session.demo { return rider.forSample(ProcessInfo.processInfo.arguments) }
        #endif
        return rider
    }
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.84) }
    private var isSearching: Bool { editing != nil }
    private var query: String { editing == .from ? fromQuery : toQuery }
    private var refreshing: Bool { Self.refreshes(visible: visible, active: scene == .active, plan: model.plan != nil, guiding: trips.guide != nil) }

    /// Plan fetches live times only while it is on screen with a plan, the app is in front, and no trip runs: a trip
    /// refreshes its own (S23).
    static func refreshes(visible: Bool, active: Bool, plan: Bool, guiding: Bool) -> Bool { visible && active && plan && !guiding }

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .bottom) {
                PlanMap(region: model.search.region, streets: model.data?.streets, showStreets: showStreets, option: model.option,
                        others: model.option?.kind == .skate ? (model.plan?.options ?? []).filter { $0.kind == .skate && $0.id != model.option?.id } : [],
                        choose: { id in withAnimation(motion) { model.selected = id } },
                        origin: model.origin, destination: model.destination,
                        top: headerHeight, bottom: restingHeight(space.size.height),
                        recenter: recenter)
                    .ignoresSafeArea()
                // Pinned to the screen, so nothing in the panel can widen the overlay and push the search field's
                // and the map's buttons off the trailing edge.
                panel(space.size.height, inset: space.safeAreaInsets.bottom).frame(width: space.size.width)
                // Suggestions sit below the search field, however tall larger text makes it.
                VStack(spacing: 0) {
                    searchBar.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                    if isSearching {
                        suggestions.transition(.opacity)
                    } else {
                        if !(expanded && model.plan != nil) { streetsButton.transition(.opacity) }
                        Spacer(minLength: 0)
                    }
                }
                .background { if isSearching { Color.road.ignoresSafeArea().transition(.opacity) } }
            }
            .animation(motion, value: isSearching)
        }
        .background(Color.road.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task(id: model.region?.id) { await model.load() }
        .task {
            #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            // A fixed battery for UI tests, so one test's typed level never carries into the next.
            if let flag = arguments.firstIndex(of: "-plan-battery"), arguments.indices.contains(flag + 1), let percent = Int(arguments[flag + 1]) {
                model.save(ChargeReading(percent: percent, date: .now, manual: true), board: boardKey ?? "none")
                model.update(current)
            }
            if arguments.contains("-plan-berlin") {
                model.start(from: PlanPlace(name: "Museum Island", spot: Spot(lat: 52.5169, lon: 13.4019)))
                model.go(to: PlanPlace(name: "Brandenburg Gate", spot: Spot(lat: 52.5163, lon: 13.3777)))
            } else if arguments.contains("-plan-sample"), !arguments.contains("-plan-typed"), model.destination == nil {
                let earlier = arguments.contains("-plan-earlier")
                model.start(from: PlanPlace(name: earlier ? "My location" : "Domino Park",
                                           spot: TripPlanner.sampleStart, isHere: earlier))
                if arguments.contains("-plan-short") {
                    model.go(to: TripPlanner.shortEnd)
                } else {
                    model.go(to: PlanPlace(name: "Bryant Park", spot: Spot(lat: 40.7536, lon: -73.9832)))
                }
            }
            if arguments.contains("-plan") { return }
            #endif
            await model.search.usePhoneRegion()
        }
        .task(id: refreshing) {
            while refreshing, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(model.refreshDelay))
                guard !Task.isCancelled else { return }
                await model.refreshTimes()
            }
        }
        // A timetable activated by the foreground check reaches a plan already open.
        .onChange(of: ScheduleStatus.shared.updates) { Task { await model.load() } }
        .onChange(of: model.phase) { _, phase in
            if phase == .planning { model.replan(current) }
            #if DEBUG
            if phase == .ready, !model.usingEarlierLocation, ProcessInfo.processInfo.arguments.contains("-plan-earlier") {
                model.refresh()
            }
            #endif
        }
        .onChange(of: current, initial: true) { _, rider in withAnimation(motion) { model.update(rider) } }
        .onChange(of: session.board.byte(.battery), initial: true) { rememberCharge() }
        .onChange(of: scene) { _, phase in
            if phase == .background { model.close() }
            // Back in front: live times and Apple's time now, not at the next tick (S23).
            if visible, phase == .active, trips.guide == nil {
                Task { await model.reappeared() }
            }
        }
        .onAppear {
            // The first appearance has no plan yet, so this only refreshes a plan coming back into view.
            if !visible, scene == .active, trips.guide == nil {
                Task { await model.reappeared() }
            }
            visible = true
        }
        .onDisappear { visible = false; model.close() }
        .sensoryFeedback(.selection, trigger: model.selected)
        .sensoryFeedback(.selection, trigger: model.preview)
        .sensoryFeedback(.error, trigger: handoff.failures)
        .onChange(of: model.selected) { _, id in handoff.selected(id) }
        .sheet(isPresented: $editingBattery) {
            BatteryEntry(percent: model.rider.charge?.percent ?? 80) { percent in
                model.save(ChargeReading(percent: percent, date: .now, manual: true), board: boardKey ?? "none")
                withAnimation(motion) { model.update(current) }
            }
            .sessionAlerts(session)
        }
        .sheet(isPresented: $choosingTime) {
            TripTimePicker(model.when, now: model.clock(), zone: tripZone) { model.schedule($0) }.sessionAlerts(session)
        }
        .sheet(item: $choosingPoint) { field in
            PlanPointPicker(title: field == .from ? "Choose start" : "Choose destination", region: model.search.region) { place in
                model.pick(place, asStart: field == .from)
            }
            .sessionAlerts(session)
        }
        .sheet(item: $editingPlaces) { SavedPlacesView(model: model, session: session, start: $0).sessionAlerts(session) }
        .sheet(isPresented: $showLegend) { legend.sessionAlerts(session) }
        .tripChooser($starting, session: session)
    }

    private func rememberCharge() {
        guard let percent = session.board.byte(.battery), let date = session.board.dates[.battery] else { return }
        model.save(ChargeReading(percent: percent, date: date), board: boardKey)
    }

    // MARK: Search

    private var searchBar: some View {
        HStack(spacing: 4) {
            VStack(spacing: 0) {
                field(.from, $fromQuery, model.origin)
                Divider()
                field(.to, $toQuery, model.destination)
            }
            if model.resolving { ProgressView() }
            if isSearching {
                Button { endSearch() } label: { Image(systemName: "xmark.circle.fill").dynamicTypeSize(...Self.chromeGlyphs).tapArea() }
                    .accessibilityLabel("Cancel search")
            } else {
                VStack(spacing: 0) {
                    Button { model.swap() } label: { Image(systemName: "arrow.up.arrow.down").dynamicTypeSize(...Self.chromeGlyphs).tapArea() }
                        .accessibilityLabel("Swap places")
                        .disabled(model.origin == nil && model.destination == nil)
                    if model.destination != nil || model.origin != nil {
                        Button { model.clear() } label: { Image(systemName: "xmark.circle.fill").dynamicTypeSize(...Self.chromeGlyphs).tapArea() }
                            .accessibilityLabel("Clear start and destination")
                    }
                }
            }
        }
        .font(.body).buttonStyle(.plain)
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 4)
        .background(Color.surface, in: .rect(cornerRadius: 22))
        // Past this size long names shrink to fit, each to its own size, and the card hides the map.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .onChange(of: focused) { _, field in
            if let field { editing = field }
        }
        .onChange(of: editing) { old, new in
            model.cancelSearch()
            searchProblem = nil
            if old == .from { fromQuery = "" }
            if old == .to { toQuery = "" }
            model.search.update(new == nil ? "" : query)
        }
        .onChange(of: query) { _, text in
            model.cancelSearch()
            searchProblem = nil
            model.search.update(text)
        }
    }

    private func field(_ field: Field, _ text: Binding<String>, _ place: PlanPlace?) -> some View {
        HStack(spacing: 8) {
            Text(field.rawValue).font(.footnote.weight(.medium)).foregroundStyle(Color.quiet)
                .fixedSize().accessibilityHidden(true)
            let hint = field == .from && model.locationAllowed && model.destination?.isHere != true ? "My location"
                : field == .from && !model.canChooseLocation ? (stacked ? "Location off" : "Location is off. Choose a start") : "Choose place"
            TextField(field.rawValue, text: text, prompt: Text(editing == field ? "Search" : place?.name ?? hint)
                .foregroundStyle(place == nil || editing == field ? Color.quiet : .primary))
                .focused($focused, equals: field).submitLabel(.search).autocorrectionDisabled()
                .accessibilityIdentifier("plan" + field.rawValue)
                .accessibilityValue(editing == field ? text.wrappedValue : place?.name ?? hint)
                .frame(minHeight: 44)
                .onSubmit { submit() }
        }.frame(minHeight: 44)
    }

    private func endSearch() {
        model.cancelSearch()
        focused = nil
        editing = nil
        fromQuery = ""
        toQuery = ""
        searchProblem = nil
    }

    private var suggestions: some View {
        List {
            if let field = editing, query.isEmpty {
                if model.canChooseLocation {
                    Button { endSearch(); model.useMyLocation(asStart: field == .from) } label: {
                        Label("My location", systemImage: "location")
                    }.listRowBackground(Color.surface)
                }
                Button { endSearch(); choosingPoint = field } label: {
                    Label("Choose on map", systemImage: "mappin.and.ellipse")
                }.listRowBackground(Color.surface)
                SavedPlacesSection(model: model) { place in
                    endSearch()
                    model.use(place, asStart: field == .from)
                } open: { openPlaces($0) }.listRowBackground(Color.surface)
                if let problem = model.recentProblem { Text(problem).foregroundStyle(Color.quiet) }
                if !model.otherRecent.isEmpty {
                    Section("Recent places") {
                        ForEach(model.otherRecent, id: \.spot) { place in
                            HStack(spacing: 4) {
                                Button { endSearch(); model.pick(place, asStart: field == .from) } label: {
                                    Text(place.name).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }
                                Button { openPlaces(.keep(place)) } label: {
                                    Image(systemName: "bookmark").foregroundStyle(Color.quiet).dynamicTypeSize(...Self.chromeGlyphs).tapArea()
                                }.accessibilityLabel("Save \(place.name)")
                            }
                        }
                        Button("Clear recent places") { model.clearRecent() }
                    }.listRowBackground(Color.surface)
                }
            }
            #if DEBUG
            if let sample = model.search.sample {
                Button(sample.name) { submit() }.accessibilityIdentifier("samplePlace")
            }
            #endif
            if let field = editing {
                ForEach(model.saved.matching(query)) { place in
                    Button { endSearch(); model.use(place, asStart: field == .from) } label: { SavedPlaceLabel(place: place) }
                        .listRowBackground(Color.surface)
                }
            }
            if let searchProblem { Text(searchProblem).foregroundStyle(Color.quiet).listRowBackground(Color.clear) }
            else if model.search.failed { Text("Search isn’t available. Check your connection.").foregroundStyle(Color.quiet).listRowBackground(Color.clear) }
            ForEach(model.search.results, id: \.self) { result in
                Button { pick(MKLocalSearch.Request(completion: result)) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title)
                        if !result.subtitle.isEmpty { Text(result.subtitle).font(.caption).foregroundStyle(Color.quiet) }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.listRowBackground(Color.surface)
            }
        }
        .buttonStyle(.plain).scrollContentBackground(.hidden).scrollDismissesKeyboard(.immediately)
        .accessibilityIdentifier("planSuggestions")
    }

    /// The keyboard goes, and the list is still there when the sheet closes.
    private func openPlaces(_ sheet: SavedPlacesSheet) {
        focused = nil
        editingPlaces = sheet
    }

    private func submit() {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        pick(request)
    }

    private func pick(_ request: MKLocalSearch.Request) {
        guard !model.resolving else { return }
        guard let editing else { return }
        model.choose(asStart: editing == .from, find: { try await model.search.resolve(request) }) { problem in
            if let problem { searchProblem = problem } else { endSearch() }
        }
    }

    private var streetsButton: some View {
        HStack {
            Spacer()
            VStack(spacing: 10) {
                if model.data?.streets != nil, model.plan == nil { mapButton("bicycle", "Street colors") { showLegend = true } }
                if model.plan != nil { mapButton("scope", "Show whole route") { recenter += 1 } }
            }
        }.padding(.horizontal, 16)
    }

    private func mapButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.body.weight(.semibold)).dynamicTypeSize(...Self.chromeGlyphs)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle()).overlay(Circle().stroke(.white.opacity(0.08)))
        }.buttonStyle(PressStyle()).accessibilityLabel(label).accessibilityShowsLargeContentViewer()
    }

    /// Glyphs on Plan's round 44-point buttons (clear, map controls, a card's quick start) stop growing here so
    /// they stay inside their circles and on screen. A long press shows them large instead (Large Content Viewer).
    static let chromeGlyphs = DynamicTypeSize.accessibility1

    private var legend: some View {
        NavigationStack {
            List {
                Toggle("Show streets", isOn: $showStreets).tint(.ember)
                Section {
                    ForEach(StreetKind.allCases, id: \.self) { kind in
                        HStack(spacing: 14) {
                            Canvas { context, size in
                                var path = Path()
                                path.move(to: CGPoint(x: 0, y: size.height / 2))
                                path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                                context.stroke(path, with: .color(Color(kind.uiColor)), style: StrokeStyle(
                                    lineWidth: kind.width + 1, dash: (kind.dash ?? []).map { CGFloat(truncating: $0) }))
                            }.frame(width: 36, height: 12).accessibilityHidden(true)
                            Text(kind.title)
                        }
                    }
                } footer: {
                    Text(model.region?.legend ?? "")
                }
            }
            .navigationTitle("Streets").navigationBarTitleDisplayMode(.inline).solidTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showLegend = false } } }
        }.presentationDetents([.medium, .large]).preferredColorScheme(.dark)
    }

    static let legendFooter = RegionPack.bundled.legend

    // MARK: Panel

    private func restingHeight(_ height: CGFloat) -> CGFloat {
        // Leave room for both map controls when the two place rows grow with Dynamic Type.
        let available = max(0, height - headerHeight - 108)
        return min(available, model.plan == nil ? (offersPlaces ? 246 : 190) : min(height * 0.6, 500))
    }

    private func panel(_ height: CGFloat, inset: CGFloat) -> some View {
        let high = max(0, height - headerHeight)
        let low = min(restingHeight(height), high)
        let base = expanded && model.plan != nil ? high : low
        return VStack(spacing: 0) {
            let grip = Capsule().fill(.white.opacity(0.25)).frame(width: 38, height: 5).frame(maxWidth: .infinity, minHeight: model.plan == nil ? 26 : 44)
            if model.plan == nil {
                // With no plan it has nothing to show, so it isn't offered as a button.
                grip.accessibilityHidden(true)
            } else {
                grip.contentShape(Rectangle())
                    .gesture(DragGesture(coordinateSpace: .global)
                        .updating($drag) { value, state, _ in state = value.translation.height }
                        .onEnded { value in
                            withAnimation(motion) { expanded = value.predictedEndTranslation.height < (expanded ? 160 : -60) }
                        })
                    .onTapGesture { withAnimation(motion) { expanded.toggle() } }
                    .accessibilityLabel(expanded ? "Show map" : "Show details").accessibilityAddTraits(.isButton)
                    .accessibilityAction { expanded.toggle() }
            }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { content }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).id("top")
                }
                .contentMargins(.bottom, 16, for: .scrollContent)
                .scrollIndicators(.hidden)
                .onChange(of: expanded) { _, open in if !open { withAnimation(motion) { scroll.scrollTo("top", anchor: .top) } } }
                // A way chosen low in the list, or on the map, comes into view with what it opened. At the largest
                // sizes one way fills the panel, so the list stays where the rider left it.
                .onChange(of: model.selected) { _, id in
                    guard let id, !stacked else { return }
                    withAnimation(motion) { scroll.scrollTo(id) }
                }
            }
            // Scroll content otherwise extends through the safe area behind the floating tabs.
            .clipped()
            // Start stays on screen under the routes. Nothing scrolls behind it.
            if let plan = model.plan, let option = model.option, !followingRide { startBar(plan, option) }
        }
        .padding(.bottom, max(0, 96 - inset))
        .frame(height: model.plan == nil ? base : min(high, max(low * 0.8, base - drag)))
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous).fill(Color.road)
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                        .stroke(LinearGradient(colors: [.white.opacity(0.14), .clear], startPoint: .top, endPoint: .center))
                }
                .shadow(color: .black.opacity(0.5), radius: 20, y: -4).ignoresSafeArea(edges: .bottom)
        }
        .animation(motion, value: model.plan == nil)
    }

    /// The plan's own ride is recording, so the panel shows its progress instead of the routes.
    private var followingRide: Bool { session.active.map { model.promise?.ride == $0.id } ?? false }

    @ViewBuilder private var content: some View {
        if let ride = session.active, let promise = model.promise, promise.ride == ride.id {
            riding(ride, promise)
            if let option = model.option {
                RouteStrip(option: option)
                if option.kind == .transit { steps(option, model.plan?.live ?? LiveTransit()) }
                if let road = option.road, let quality = option.quality { RoadDetails(road: road, quality: quality, distance: distance) }
            }
        } else if case .needsStart(let text) = model.phase {
            Text(text).font(.headline)
            HStack {
                Button("Try again") { model.retry() }.buttonStyle(.borderedProminent)
                Button(Self.settingsTitle) { URL(string: UIApplication.openSettingsURLString).map { openURL($0) } }.buttonStyle(.bordered)
            }
        } else if case .failed(let text) = model.phase {
            Text(text).font(.headline)
            Button("Try again") { model.retry() }.buttonStyle(.bordered)
        } else if let plan = model.plan, let option = model.option {
            if model.usingEarlierLocation {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Using your earlier location").font(.headline)
                    if model.locator.state == .approximate { Text("Precise Location is off.").foregroundStyle(Color.quiet) }
                    Button { model.retry() } label: { Text("Retry").tapArea() }.disabled(model.phase != .ready)
                }
            }
            results(plan, option).transition(.opacity.combined(with: .move(edge: .bottom)))
        } else if model.phase == .empty {
            emptyState
        } else {
            PlanSkeleton(text: model.phase == .locating ? "Finding your location" : "Finding the best way")
        }
    }

    /// With no destination yet, a saved place is one tap away.
    private var offersPlaces: Bool { model.phase == .empty && model.destination == nil && !model.saved.isEmpty }

    @ViewBuilder private var emptyState: some View {
        Button { focused = .to } label: { Text("Where are you going?").tapArea() }
            .font(.title2.bold()).foregroundStyle(Color.ink).buttonStyle(.plain)
            .accessibilityIdentifier("planWhere")
        if offersPlaces { SavedPlaceButtons(places: model.saved) { model.use($0, asStart: false) } }
        let rider = model.rider
        let mode = min(rider.mode ?? 2, max(0, (rider.energy?.modeCount ?? 1) - 1))
        let charge = rider.charge?.percent
        if let range = rider.energy?.range(mode: mode, charge: charge ?? 100, reserve: charge == nil ? 0 : rider.reserve,
                                            celsius: session.outsideNow) {
            // At accessibility sizes the battery goes under the range, so neither squeezes the other.
            let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .lastTextBaseline))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(prefs.number(range.shown)).font(.system(size: rangeSize, weight: .bold, design: .rounded)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .contentTransition(.numericText(value: range.shown))
                        Text(prefs.unit).font(.title3.weight(.semibold)).foregroundStyle(Color.quiet)
                    }
                    Text(charge == nil ? "Your range in \(Snapshot.modes[mode]), full battery" : "Your range in \(Snapshot.modes[mode])")
                        .font(.subheadline).foregroundStyle(Color.quiet)
                }.accessibilityElement(children: .combine)
                if !stacked { Spacer() }
                batteryButton
            }
            BatteryTrail(charge: charge ?? 100, arrival: nil, reserve: rider.reserve)
        } else { batteryButton }
    }

    private var batteryButton: some View {
        let charge = model.rider.charge
        return Button { editingBattery = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "battery.100percent", variableValue: Double(charge?.percent ?? 0) / 100)
                if let charge {
                    Text("\(charge.percent)%").monospacedDigit().contentTransition(.numericText(value: Double(charge.percent)))
                    if !charge.isCurrent(at: .now) { Text(charge.date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))).foregroundStyle(Color.quiet) }
                } else { Text("Set battery") }
            }
            .font(.footnote.weight(.semibold)).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(charge == nil ? Color.ember : .white)
        .disabled(session.connected && charge?.isCurrent(at: .now) == true)
        .accessibilityHint("Sets the battery level used for this plan")
        .accessibilityIdentifier("planBattery")
    }

    // MARK: Results

    /// Every way to get there. The chosen way opens its steps in place when asked; its battery, hills and streets wait
    /// under one button.
    @ViewBuilder private func results(_ plan: TripPlan, _ option: TripOption) -> some View {
        if let warning = plan.banner(for: option) {
            WeatherBanner(text: warning, icy: plan.context(for: option).weather?.road == .ice)
        }
        if let problem = plan.streetProblem {
            Text(problem).font(.headline).fixedSize(horizontal: false, vertical: true)
            Button("Retry") { model.retry() }.buttonStyle(.bordered).disabled(model.phase == .planning)
                .accessibilityIdentifier("retryStreetRoutes")
        } else {
            // With a way to recommend, its own row says why.
            if plan.best == nil, !plan.reason.isEmpty {
                Text(plan.reason).font(.headline).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
                    .accessibilityAddTraits(.isHeader)
            }
            timeBar(plan, option)
            if plan.tooLate {
                Text("Nothing gets there in time. These leave now.").font(.subheadline.weight(.semibold)).foregroundStyle(Color.caution)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("tooLate")
            }
        }
        if let title = option.fullBatteryNotice(at: model.clock(), charge: model.rider.charge) {
            TripBatteryNotice(title: title)
        }
        if model.rider.charge == nil, option.skateMiles > 0 { batteryButton }
        let ways = Self.listed(plan)
        VStack(spacing: 0) {
            ForEach(ways) { way in
                route(way, plan, chosen: way.id == option.id)
                Divider().opacity(way.id == option.id ? 0 : 1)
            }
            if let apple = plan.options.first(where: { $0.kind == .apple }) { appleRow(apple, plan) }
        }
        footnotes(plan)
    }

    /// When the trip is for, and the zone its times are in when the phone's clock reads differently.
    private func timeBar(_ plan: TripPlan, _ option: TripOption) -> some View {
        (stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))) {
            Button { choosingTime = true } label: {
                HStack(spacing: 6) {
                    Text(model.when.title(at: model.clock(), in: option.zone))
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).accessibilityHidden(true)
                }.font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).tapArea()
            }
            .buttonStyle(.plain).accessibilityHint("Changes when to leave or arrive").accessibilityIdentifier("planWhen")
            if !stacked { Spacer(minLength: 0) }
            if let note = RegionClock.zoneNote(at: plan.updated, in: option.zone) {
                Text(note).font(.footnote).foregroundStyle(Color.quiet)
            }
        }
        // It stops growing before it would push the first way off the panel.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // The tap area already leaves room above and below the words.
        .padding(.vertical, -10)
    }

    private var tripZone: TimeZone { model.option?.zone ?? .current }

    /// Coastal's own ways: the recommended one, then whichever arrives first, or to be there by a time, whichever leaves
    /// last. Ways with no train now come last.
    nonisolated static func listed(_ plan: TripPlan) -> [TripOption] {
        let ways = plan.options.filter { $0.kind != .apple }
        func group(_ way: TripOption) -> Int { way.id == plan.best ? 0 : way.running ? 1 : 2 }
        func order(_ way: TripOption) -> Double {
            guard plan.when.deadline != nil, !plan.tooLate, let start = way.start else { return way.minutes.rounded() }
            return -(start.timeIntervalSinceReferenceDate / 60).rounded()
        }
        // Equal minutes keep the plan's own order.
        return ways.enumerated().sorted { a, b in
            (group(a.element), order(a.element), a.offset) < (group(b.element), order(b.element), b.offset)
        }.map(\.element)
    }

    /// One line in the list. Only the chosen one has a background, so the list reads as a list and not as boxes.
    private func route(_ way: TripOption, _ plan: TripPlan, chosen: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(motion) { model.selected = way.id } } label: {
                RouteRow(option: way, live: plan.live, updated: way.start ?? plan.updated, distance: distance,
                         tag: way.id == plan.best ? .recommended : way.id == plan.fastest ? .fastest : nil,
                         skateName: plan.skateName(way), note: way.id == plan.best ? lead(plan, way) : nil,
                         showsStart: plan.when.deadline != nil && !plan.tooLate, clock: model.clock(for: way), seen: model.seen(for: way))
            }
            .buttonStyle(PressStyle()).accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityIdentifier("option-" + way.id)
            if chosen { opened(way, plan).transition(.opacity) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background { if chosen { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.raised) } }
        // The background reaches past the text, so every row's words line up with the title above.
        .padding(.horizontal, -14)
    }

    /// What the chosen way adds under its row: anything wrong with it, and its steps when asked.
    @ViewBuilder private func opened(_ way: TripOption, _ plan: TripPlan) -> some View {
        if way.id != plan.best, let note = plan.cardReason(way) {
            Text(note).font(.footnote).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
        }
        if way.kind != .skate, let note = way.routeNote {
            Label(note, systemImage: "arrow.triangle.branch").font(.footnote).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
        }
        if let alert = way.alert {
            Label(alert.header, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Color.caution)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(way.notices.filter(Self.warns), id: \.self) { Text($0).font(.footnote).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true) }
        (stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 24))) {
            if way.kind == .transit { opener("Steps", isOpen: $showSteps).accessibilityIdentifier("routeSteps") }
            opener("Details", isOpen: $moreDetails)
                .accessibilityLabel(way.skateMiles > 0 ? "Details, battery and route" : "Details").accessibilityIdentifier("planDetails")
        }
        // The tap area already leaves room under the words.
        .padding(.bottom, showSteps || moreDetails ? 0 : -10)
        if way.kind == .transit, showSteps { steps(way, plan.live).transition(.opacity) }
        if moreDetails { details(plan, way).transition(.opacity) }
    }

    private func opener(_ title: String, isOpen: Binding<Bool>) -> some View {
        Button { withAnimation(motion) { isOpen.wrappedValue.toggle() } } label: {
            HStack(spacing: 6) {
                Text(title)
                Image(systemName: "chevron.down").font(.caption.weight(.bold)).rotationEffect(.degrees(isOpen.wrappedValue ? 180 : 0)).accessibilityHidden(true)
            }.font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).tapArea()
        }
        .buttonStyle(.plain).accessibilityValue(isOpen.wrappedValue ? "Shown" : "Hidden")
    }

    /// Apple's route notices are whole sentences when something may be wrong, a flood or a closure, and a few words when
    /// they describe the streets. Only the first kind belongs on the card. The words are in Details.
    /// "May require walking." is a sentence too, but it warns of nothing.
    nonisolated static func warns(_ notice: String) -> Bool {
        notice != "May require walking." && (notice.last.map { ".!。".contains($0) } ?? false)
    }

    private func steps(_ way: TripOption, _ live: LiveTransit) -> some View {
        RouteSteps(option: way, live: live, distance: distance,
                   destination: model.destination?.name ?? "your destination", clock: model.clock(for: way), seen: model.seen(for: way))
    }

    /// Apple gives apps a time but no steps, so its transit is a link after Coastal's own ways.
    private func appleRow(_ apple: TripOption, _ plan: TripPlan) -> some View {
        Button { openMaps(apple) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Image(systemName: Self.actionIcon(maps: true)).foregroundStyle(Color.quiet).accessibilityHidden(true)
                    Text("Transit in Apple Maps").fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if apple.timeKnown, !stacked { appleMinutes(apple) }
                    Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.quiet).accessibilityHidden(true)
                }
                // Beside the name, larger text would leave it one letter wide.
                if apple.timeKnown, stacked { appleMinutes(apple) }
                if let note = plan.notes[apple.id] {
                    Text(note).font(.footnote).foregroundStyle(Color.quiet).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).accessibilityLabel(PlanMaps.label(apple)).accessibilityHint(PlanMaps.hint(apple))
        .accessibilityIdentifier("option-apple")
    }

    private func appleMinutes(_ apple: TripOption) -> some View {
        Text("\(Int(apple.minutes.rounded())) min").monospacedDigit().foregroundStyle(Color.quiet).fixedSize()
    }

    private func details(_ plan: TripPlan, _ option: TripOption) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if stacked, access.permits(.guidance) { sideActions(option, blocked: plan.isBlocked(option)) }
            battery(option)
            if !option.modes.isEmpty { modePicker(option) }
            if let road = option.road, let quality = option.quality {
                BarTitle(title: "Streets you’ll skate", topic: .streets, session: session)
                RoadDetails(road: road, quality: quality, distance: distance, smoothest: option.id == plan.smoothest,
                            transit: option.kind == .skate && plan.options.contains { $0.kind != .skate && $0.running }, traffic: option.traffic)
            }
            let streets = option.notices.filter { !Self.warns($0) }
            if !streets.isEmpty {
                Label(streets.joined(separator: " · "), systemImage: "road.lanes").font(.subheadline.weight(.medium)).foregroundStyle(Color.quiet)
                    .accessibilityIdentifier("routeNotices")
            }
            if let text = conditions(plan, option) {
                Label(text.0, systemImage: text.1).font(.subheadline.weight(.medium)).foregroundStyle(Color.quiet)
                    .accessibilityLabel(text.0).accessibilityIdentifier("planConditions")
            }
            if model.data?.terrain == nil {
                Label("Range is an estimate on flat ground.", systemImage: "mountain.2")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.quiet).accessibilityIdentifier("flatRange")
            } else if option.skateMiles > 0 {
                let hills = Self.hills(option.conditions, prefs: prefs)
                Label(hills.text, systemImage: "mountain.2.fill").font(.subheadline.weight(.medium)).foregroundStyle(Color.quiet)
                    .accessibilityElement(children: .ignore).accessibilityLabel(hills.spoken).accessibilityIdentifier("planHills")
            }
            if option.skateMinutes > 0.5, let later = plan.context(for: option).weather?.later {
                Label(Self.wayBack(RideWeather.when(later, now: plan.updated, in: option.zone)), systemImage: "cloud.sun.rain.fill")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.quiet).accessibilityIdentifier("laterRain")
            }
        }
    }

    @ViewBuilder private func battery(_ option: TripOption) -> some View {
        if let charge = model.rider.charge, let battery = option.battery {
            BarTitle(title: "Battery", topic: .range, session: session)
            BatteryTrail(charge: charge.percent, arrival: battery.oneWay, reserve: model.rider.reserve)
            BatteryTrailKey(charge: charge.percent, arrival: battery.oneWay, reserve: model.rider.reserve)
            // At accessibility sizes the rows stack, so a narrow column can't stretch the text into a tower.
            (stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())) {
                Text(battery.roundTrip.reach == .short ? "Not enough to skate back" : battery.roundTrip.reach == .tight ? "Skating back is tight" : "\(battery.roundTrip.middle)% after skating back")
                    .font(.footnote).foregroundStyle(Color.quiet)
                if !stacked { Spacer() }
                batteryButton
            }.padding(.vertical, stacked ? 0 : -8)
        }
    }

    @ViewBuilder private func ridingCaption(_ plan: TripPlan) -> some View {
        if let short = plan.ridingCaption, let full = plan.ridingNotice { RidingCaption(short: short, full: full) }
    }

    /// When a way arrives. Apple's comes from when it was asked; Coastal's ways are timed at `updated`, and a way
    /// whose timetable run is missed or unknown claims none.
    nonisolated static func arrival(_ option: TripOption, at updated: Date, phone: TimeZone = .current) -> String? {
        guard option.kind != .apple else { return PlanMaps.arrival(option, from: updated) }
        guard !option.estimated else { return nil }
        let arrives = RegionClock.time(updated.addingTimeInterval(option.minutes * 60), in: option.zone, phone: phone)
        // A live departure with the ride's own timetable minutes: the arrival is inferred (delta audit R1). A straight-line
        // stretch makes it one too.
        if option.unverified || option.rides.first?.source.advisory != nil || (option.isLive && !option.liveArrival) { return "Arrive about \(arrives)" }
        return "Arrive \(arrives)"
    }

    private var stacked: Bool { typeSize.isAccessibilitySize }

    static let settingsTitle = "Open Settings"
    /// Later rain, without assuming where the rider goes next.
    static func wayBack(_ when: String) -> String { "Rain \(when). The way back may be wet." }
    static let paused = "Arrival battery paused after a mode change or signal gap."
    /// Rides L3: the typical miss is in points of battery percent, and only planned trips become checks.
    static func tripAccuracy(_ checks: [TripCheck]) -> String? {
        TripCheck.typicalError(checks).map {
            "Your last \(min(10, checks.count)) planned trips usually arrived within \($0)% battery of the estimate."
        }
    }
    /// MTA terms, clause 2: say the times come through Coastal's server and may lag.
    static let liveCredit = RegionPack.bundled.liveCredit

    /// Grows with the rider's text up to the first accessibility size, so it is never smaller than its own caption.
    private func bigNumber(_ value: Int, unit: String, color: Color = .white) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: unit == "%" ? 1 : 5) {
            Text("\(value)").font(.system(size: min(totalSize, 60), weight: .bold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText(value: Double(value)))
            Text(unit).font(.system(size: min(totalUnitSize, 34), weight: .semibold, design: .rounded)).foregroundStyle(unit == "%" ? color : Color.quiet)
        }.foregroundStyle(color)
    }

    /// Segments at default sizes. At accessibility sizes, full-width rows whose text keeps growing, since this is
    /// where the rider compares modes.
    private func modePicker(_ option: TripOption) -> some View {
        let selected = option.battery?.mode
        return VStack(alignment: .leading, spacing: 10) {
            Group {
                if stacked {
                    VStack(spacing: 2) { ForEach(option.modes) { mode in modeButton(mode, isOn: mode.mode == selected, row: true) } }
                } else {
                    HStack(spacing: 2) { ForEach(option.modes) { mode in modeButton(mode, isOn: mode.mode == selected, row: false) } }
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
            }
            .padding(4).background(Color.surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            if let advice = modeAdvice(option) { Text(advice).font(.footnote).foregroundStyle(Color.quiet).contentTransition(.opacity) }
        }
    }

    private func modeButton(_ mode: ModePlan, isOn: Bool, row: Bool) -> some View {
        let arrival = Text(row && mode.oneWay.reach != .short ? "Arrive with \(mode.oneWay.label)" : mode.oneWay.label)
            .monospacedDigit().foregroundStyle(isOn ? .black : mode.oneWay.reach.color)
        return Button { withAnimation(motion) { model.preview(mode.mode) } } label: {
            Group {
                if row {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mode.name).font(.body.weight(.semibold))
                        arrival.font(.subheadline.weight(.bold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
                } else {
                    VStack(spacing: 3) {
                        Text(mode.name).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        arrival.font(.caption2.weight(.bold)).lineLimit(2).minimumScaleFactor(0.7)
                    }
                }
            }
            .foregroundStyle(isOn ? .black : .white)
            .frame(maxWidth: .infinity, minHeight: row ? 44 : 48)
            .background { if isOn { RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.ember).matchedGeometryEffect(id: "mode", in: modeSpace) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.name + (mode.mode == model.rider.mode ? ", current mode" : ""))
        .accessibilityValue(spoken(mode)).accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("mode-\(mode.mode)")
    }

    private func modeAdvice(_ option: TripOption) -> String? {
        if let preview = model.preview, let current = model.rider.mode {
            return "Your board is in \(Snapshot.modes[current]). Switch to \(Snapshot.modes[preview]) before you go."
        }
        // The round trip is already shown above.
        if option.battery?.oneWay.reach == .ok, option.modes.allSatisfy({ $0.roundTrip.reach != .ok }) { return nil }
        return ModePlan.advice(option.modes, current: model.rider.mode)
    }

    private func spoken(_ mode: ModePlan) -> String {
        "\(mode.oneWay.spoken). Round trip: \(mode.roundTrip.spoken)"
    }

    /// The selected option's own weather, from now until it arrives.
    private func conditions(_ plan: TripPlan, _ option: TripOption) -> (String, String)? {
        let context = plan.context(for: option), weather = context.weather
        // The banner already says rain or ice.
        let banner = plan.banner(for: option) != nil
        var parts: [String] = []
        if let celsius = weather?.celsius {
            parts.append(Measurement(value: celsius, unit: UnitTemperature.celsius)
                .formatted(.measurement(width: .narrow, numberFormatStyle: .number.precision(.fractionLength(0)))))
        }
        var icon = context.dark ? "moon.stars.fill" : "sun.max.fill"
        switch weather?.road {
        case .ice where !banner: parts.append("Ice risk"); icon = "snowflake"
        case .rain(let date) where !banner:
            parts.append("Rain " + RideWeather.when(date, now: plan.updated, in: option.zone))
            icon = "cloud.rain.fill"
        case .ice, .rain: break
        case .wet: parts.append("Wet streets"); icon = "drop.fill"
        case .dry:
            parts.append("Dry")
            // A skate shows later rain on its own line, with the way back.
            if let later = weather?.later, option.skateMinutes <= 0.5 {
                parts.append("Rain " + RideWeather.when(later, now: plan.updated, in: option.zone))
                icon = "cloud.sun.rain.fill"
            }
        case nil: break
        }
        if let celsius = weather?.celsius, celsius <= 0, option.skateMinutes > 0.5 { parts.append("Freezing") }
        if let wind = weather?.windMPH, wind >= 15 { parts.append("Wind \(prefs.number(wind, digits: 0)) \(prefs.speedUnit)") }
        if context.dark {
            // Beams only matter on the board, and a connected board says when it has none.
            let beams = !session.connected || session.discovered.contains(.lights)
            parts.append(option.skateMinutes > 0.5 && beams ? "Dark, use Beams" : "Dark")
        }
        return parts.isEmpty ? nil : (parts.joined(separator: " · "), icon)
    }

    /// "↑46 m ↓52 m" for the skating, or "Hills unknown" where elevation data doesn't reach.
    static func hills(_ conditions: TripConditions, prefs: Preferences) -> (text: String, spoken: String) {
        guard conditions.hillsKnown else { return ("Hills unknown", "Hills unknown") }
        let unit = prefs.metric ? "m" : "ft", word = prefs.metric ? "meters" : "feet"
        func height(_ meters: Double) -> Int { Int((prefs.metric ? meters : meters * 3.28084).rounded()) }
        return ("↑\(height(conditions.climb)) \(unit) ↓\(height(conditions.descent)) \(unit)",
                "Climbs \(height(conditions.climb)) \(word), descends \(height(conditions.descent)) \(word)")
    }

    private func distance(_ miles: Double) -> String { TurnWords.distance(miles * 1609.344, metric: prefs.metric) }

    @ViewBuilder private func footnotes(_ plan: TripPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let region = model.region, region.streets == nil {
                Text(region.legend)
                if !plan.subwayExpired, !plan.options.contains(where: \.isLive) { Text("Train times are scheduled.") }
            }
            if model.region != nil, let warning = ScheduleStatus.shared.warning {
                Text(warning.text).foregroundStyle(Color.ember).accessibilityIdentifier("scheduleWarning")
            } else {
                if plan.subwayExpired { Text("Subway schedule is out of date.") }
                if plan.busExpired { Text("Bus schedule is out of date.") }
            }
            // What the timetable leaves out, such as a closure it can't route around.
            ForEach(plan.dataNotes, id: \.self) { Text($0) }
            if plan.mapsBusy, plan.streetProblem == nil { Text("Apple Maps is busy, so some street routes are missing. Try again in a few minutes.") }
            // MTA terms, clause 2: say the times come through Coastal's server and may lag.
            if let credit = model.region?.liveCredit, plan.options.contains(where: { $0.rides.contains { $0.source != .scheduled } }) { Text(credit) }
            let checks = model.checks(for: checkBoard)
            if let accuracy = Self.tripAccuracy(checks) { Text(accuracy) }
            if let accuracy = TimingCheck.accuracy(model.timing(for: checkBoard)) {
                Text(accuracy).accessibilityLabel(accuracy.replacingOccurrences(of: " min ", with: " minutes "))
            }
            if let credit = plan.credit {
                // The forecast gets the trip's start, rounded to about half a mile. Name who gets it.
                SwiftUI.Link(destination: credit.page) {
                    Text("Weather from the \(credit.name), using your approximate start.").underline()
                        .multilineTextAlignment(.leading).frame(minHeight: 44)
                }.accessibilityHint("Opens \(credit.name) in Safari.")
            }
        }.font(.caption).foregroundStyle(Color.quiet)
    }

    // MARK: Ride

    /// The same arrival as the route card under it, from `PlanModel.arrival`.
    private func riding(_ ride: Ride, _ promise: TripPromise) -> some View {
        let arrival = model.progress(ride)
        let left = max(0, promise.miles - ride.miles)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                if let arrival {
                    VStack(alignment: .leading, spacing: 2) {
                        bigNumber(arrival.middle, unit: "%", color: arrival.reach.color)
                        Text(arrival.caption).font(.subheadline).foregroundStyle(Color.quiet)
                    }.accessibilityElement(children: .combine)
                } else {
                    Text(Self.paused).font(.headline).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(distance(left)).font(.title2.bold().monospacedDigit()).contentTransition(.numericText(value: -left))
                    Text("to go").font(.subheadline).foregroundStyle(Color.quiet)
                }.accessibilityElement(children: .combine)
            }
            if let arrival {
                BatteryTrail(charge: ride.remaining, arrival: arrival, reserve: prefs.reserve)
                if arrival.reach != .ok {
                    Text(arrival.reach == .short ? "Won’t make it above your reserve at this rate." : "Getting tight. A slower mode helps.").font(.headline)
                }
            }
        }.animation(motion, value: arrival)
    }

    /// Pinned under the routes: one action for the chosen way, with the local rule in small print under it.
    private func startBar(_ plan: TripPlan, _ option: TripOption) -> some View {
        let blocked = plan.isBlocked(option)
        return VStack(spacing: 4) {
            if handoff.problem != nil {
                Label(PlanMaps.failure, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.caution).fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .ignore).accessibilityLabel(PlanMaps.failure).accessibilityIdentifier("mapsProblem")
                    .padding(.bottom, 8)
            }
            if plan.isLater(at: model.clock()) {
                // Directions start from where the rider is now, so a trip for later has none yet.
                Button { model.schedule(.now) } label: {
                    Text("Leave now instead").font(.headline).foregroundStyle(Color.ink)
                        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }.buttonStyle(PressStyle()).accessibilityIdentifier("leaveNow")
            } else if access.permits(.guidance) {
                HStack(spacing: 10) {
                    if !stacked { sideActions(option, blocked: blocked) }
                    mainAction(option, blocked: blocked)
                }
            } else {
                Text("Trip guidance and ride recording are off until you agree to the terms.").font(.footnote).fixedSize(horizontal: false, vertical: true)
                Button { access.reviewing = true } label: { Text("Review terms").tapArea() }
            }
            ridingCaption(plan)
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 4)
        .background(Color.road)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.08)).frame(height: 1) }
    }

    /// Coastal's own directions for every way it can guide. A ruled-out skate and Apple's transit open Maps, toned
    /// down, so neither starts a ride.
    private func mainAction(_ option: TripOption, blocked: Bool) -> some View {
        let maps = PlanMaps.opens(option, blocked: blocked)
        return Button { if maps { openMaps(option) } else { startTrip(option) } } label: {
            Label(maps ? PlanMaps.button : stacked ? "Start" : Self.startTitle, systemImage: Self.actionIcon(maps: maps)).font(.headline)
                .foregroundStyle(blocked ? Color.ink : Color.onEmber)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 56)
                .background(blocked ? Color.surface : Color.ember, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(maps ? PlanMaps.label(option) : Self.startTitle)
        .accessibilityValue(maps ? "" : Self.way(option))
        .accessibilityHint(maps ? PlanMaps.hint(option) : Self.startHint(option, recording: session.connected || session.active != nil))
        .accessibilityIdentifier(maps ? "openMaps" : "startTrip")
    }

    /// Record without directions, and directions in another app. Beside Start, or in the details at large text sizes.
    @ViewBuilder private func sideActions(_ option: TripOption, blocked: Bool) -> some View {
        if option.kind == .skate, session.connected, session.active == nil, !blocked {
            sideButton(session.awaitingMileage ? "hourglass" : "record.circle", session.awaitingMileage ? "Starting…" : "Start ride") {
                guard access.permits(.recording) else { access.reviewing = true; return }
                model.expectRide()
                session.requestBoundary(.start)
            }
            .disabled(session.awaitingMileage || session.limited)
        }
        if !PlanMaps.opens(option, blocked: blocked) {
            sideButton(Self.actionIcon(maps: true), "Use another maps app") { startTrip(option, asking: true) }
                .accessibilityIdentifier("chooseMaps")
        }
    }

    private func sideButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if stacked {
                    Label(label, systemImage: icon).font(.headline).padding(.horizontal, 16).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                } else {
                    Image(systemName: icon).font(.title3.weight(.semibold)).frame(width: 56, height: 56)
                }
            }
            .foregroundStyle(Color.ink).background(Color.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressStyle()).accessibilityLabel(label).accessibilityShowsLargeContentViewer()
    }

    static let startTitle = "Start directions"

    /// One symbol per meaning: every Coastal trip starts with the arrow, every handoff to Apple Maps shows the map.
    static func actionIcon(maps: Bool) -> String { maps ? "map.fill" : "location.north.fill" }

    /// "Skating, 21 min" or "Subway L then M from Bedford Av, 34 min": what Start begins, for VoiceOver.
    static func way(_ option: TripOption) -> String {
        var way = TripScore.mode(option)
        if option.kind == .transit, let first = option.rides.first {
            way += " " + option.rides.map(\.line).joined(separator: " then ") + " from " + first.from.name
        }
        return "\(way), \(Int(option.minutes.rounded())) min"
    }

    /// Promises turns only when every street stretch has a route, and recording only when the board can record. A
    /// trip with straight-line guesses is an overview, and says how many (delta audit R1).
    nonisolated static func startHint(_ option: TripOption, recording: Bool) -> String {
        let moves = option.draft.moves, guessed = moves.filter(\.straightGuess).count
        var hint = guessed == 1 ? "Opens a trip overview. One stretch is estimated, without turns."
            : guessed > 1 ? "Opens a trip overview. \(guessed) stretches are estimated, without turns."
            : option.kind != .transit ? "Shows each turn."
            : moves.contains { $0.route != nil } ? "Shows each step, with turns on the streets." : "Shows each step."
        if option.skateMiles > 0 { hint += recording ? " Records the skating." : " The board isn’t connected, so the skating won’t record." }
        return hint
    }

    /// What to do and why, in the recommended row. When the weather banner already names the recommended way, it says why.
    private func lead(_ plan: TripPlan, _ option: TripOption) -> String {
        if let banner = plan.banner(for: option), banner == plan.headline || plan.headline.hasPrefix("Rain ") { return plan.reason }
        return plan.headline
    }

    /// Opens Coastal's step-by-step trip, or with `asking` lets the rider pick another maps app for it. A skate leg first
    /// starts a ride through the usual ride boundary.
    private func startTrip(_ option: TripOption, asking: Bool = false) {
        guard access.permits(.guidance) else { access.reviewing = true; return }
        guard trips.guide == nil else { return }
        // Start asks Apple again, within its 2 minute limit, so its time is current for the trip's own check.
        model.checkApple()
        let start = Self.tripStart(option, model: model, control: session, board: checkBoard)
        if asking { starting = start } else { start?.begin(in: trips) }
    }

    /// The trip for `option`, waiting for the chooser. Its promise is made, from the option as it was at Start, just
    /// before the trip begins, so a ride already recording is bound to its leg.
    static func tripStart(_ option: TripOption, model: PlanModel, control: any TripRideControl, board: String?) -> TripStart? {
        guard let plan = model.plan, let destination = model.destination else { return nil }
        let others = plan.options.filter { $0.kind == .transit && $0.running && $0.id != option.id }
        var selected = option
        selected.startingCharge = model.rider.charge
        let guide = TripGuide(option: selected, alternatives: others, destination: destination.name, live: plan.live,
                              control: control, source: model.liveSource, clock: model.clock)
        return TripStart(guide: guide, routes: option.followRoutes) { [model] in model.guided(guide.id, board: board, started: option) }
    }

    /// Apple's transit option and a ruled-out skate. Every other way starts the trip, whose chooser hands a leg to Maps.
    private func openMaps(_ option: TripOption) {
        guard let origin = model.origin, let destination = model.destination else { return }
        handoff.open(option, from: origin, to: destination)
    }
}

private struct BatteryEntry: View {
    @State var percent: Int
    let save: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text("\(percent)%").font(.system(size: 54, weight: .bold, design: .rounded)).monospacedDigit().accessibilityHidden(true)
                Slider(value: Binding(get: { Double(percent) }, set: { percent = Int($0) }), in: 0...100, step: 1)
                    .accessibilityLabel("Battery").accessibilityValue("\(percent) percent")
            }
            .padding(24).navigationTitle("Battery").navigationBarTitleDisplayMode(.inline).solidTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save(percent); dismiss() } }
            }
        }.presentationDetents([.height(260)]).preferredColorScheme(.dark)
    }
}
