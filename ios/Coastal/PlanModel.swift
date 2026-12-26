import CoreLocation
import MapKit
import Observation

struct PlanPlace: Codable, Equatable, Sendable {
    let name: String
    let spot: Spot
    var isHere = false

    init(name: String, spot: Spot, isHere: Bool = false) {
        self.name = name
        self.spot = spot
        self.isHere = isHere
    }

    /// A point with no name of its own, so its position stands in for one.
    init(point spot: Spot) { self.init(name: Self.position(spot), spot: spot) }
    var isPoint: Bool { name == Self.position(spot) }
    private static func position(_ spot: Spot) -> String { String(format: "%.4f, %.4f", spot.lat, spot.lon) }
}

struct PlannedRoute: Equatable, Sendable {
    let path: [Spot]
    let miles: Double
    let notices: [String]
    /// Apple had no cycling route, so this is its walking path. It says nothing about bike lanes.
    var walking = false
    /// Apple's route with its turns, kept so the leg follows the exact route the rider accepts.
    var frozen: FrozenRoute?
    var onFoot: Bool { walking || frozen?.walking == true }
}

enum PlanFailure: Error, Equatable {
    case offline, noRoute, busy, timeout

    init(_ error: any Error) {
        if let failure = error as? PlanFailure { self = failure; return }
        switch (error as? MKError)?.code {
        case .loadingThrottled: self = .busy
        case .directionsNotFound, .placemarkNotFound: self = .noRoute
        default: self = .offline
        }
    }

    var message: String {
        switch self {
        case .offline: "Can’t reach Apple Maps. Check your connection."
        case .noRoute: "No route found."
        case .busy: "Apple Maps is busy. Try again in a few minutes."
        case .timeout: "Apple Maps took too long. Try again."
        }
    }
}

protocol RouteSource: Sendable {
    func routes(from: Spot, to: Spot, walking: Bool) async throws -> [PlannedRoute]
    /// Routes already fetched between the same points, which cost Apple nothing. Nil when there are none.
    func saved(from: Spot, to: Spot, walking: Bool) async -> [PlannedRoute]?
    /// When Apple's transit directions arrive, leaving at `leaving`. Only the time: MapKit gives no transit steps.
    func transitArrival(from: Spot, to: Spot, leaving: Date) async throws -> Date

}

extension RouteSource {
    func saved(from: Spot, to: Spot, walking: Bool) async -> [PlannedRoute]? { nil }
    /// Sources that never give Apple's transit time, as in most tests and offline.
    func transitArrival(from: Spot, to: Spot, leaving: Date) async throws -> Date { throw PlanFailure.noRoute }
}

/// Remembers routes between the same two points, so a new plan doesn't repeat requests. Apple limits them.
private actor RouteMemory {
    private struct Key: Hashable { let from: Spot; let to: Spot; let walking: Bool }
    private var saved: [Key: [PlannedRoute]] = [:]
    func get(_ from: Spot, _ to: Spot, _ walking: Bool) -> [PlannedRoute]? { saved[Key(from: from, to: to, walking: walking)] }
    func set(_ from: Spot, _ to: Spot, _ walking: Bool, _ routes: [PlannedRoute]) {
        if saved.count > 200 { saved = [:] }
        saved[Key(from: from, to: to, walking: walking)] = routes
    }
}

/// Apple Maps routes. Cycling directions are the closest match to how a board travels.
struct AppleRoutes: RouteSource {
    private let memory = RouteMemory()
    static func request(_ from: Spot, _ to: Spot, _ type: MKDirectionsTransportType) -> MKDirections.Request {
        let request = MKDirections.Request()
        request.source = item(from)
        request.destination = item(to)
        request.transportType = type
        return request
    }
    private static func item(_ spot: Spot) -> MKMapItem {
        MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: spot.lat, longitude: spot.lon)))
    }

    func saved(from: Spot, to: Spot, walking: Bool) async -> [PlannedRoute]? { await memory.get(from, to, walking) }

    func routes(from: Spot, to: Spot, walking: Bool) async throws -> [PlannedRoute] {
        if let saved = await memory.get(from, to, walking) { return saved }
        let found = try await load(from, to, walking)
        await memory.set(from, to, walking, found)
        return found
    }

    private func load(_ from: Spot, _ to: Spot, _ walking: Bool) async throws -> [PlannedRoute] {
        if !walking {
            do { return try await calculate(from, to, .cycling) } catch {
                // Some places have no cycling data. Other failures would repeat, so report them.
                guard PlanFailure(error) == .noRoute else { throw error }
            }
        }
        return try await calculate(from, to, walking ? .walking : .walkingFallback)
    }

    private func calculate(_ from: Spot, _ to: Spot, _ mode: FrozenRoute.Mode) async throws -> [PlannedRoute] {
        try await Self.limited {
            let request = Self.request(from, to, mode == .cycling ? .cycling : .walking)
            request.requestsAlternateRoutes = mode == .cycling
            // Cycling routes come back labelled as car routes, so transportType can’t be checked here.
            return try await MKDirections(request: request).calculate().routes.map { route in
                // The turns are copied now, so the route the rider accepts needs no second request.
                let frozen = FrozenRoute(route, mode: mode)
                return PlannedRoute(path: frozen.path, miles: route.distance / 1609.344, notices: route.advisoryNotices,
                                    walking: mode != .cycling, frozen: frozen)
            }
        }
    }

    /// Asked for the plan's leave time, not now, so Apple and Coastal are timed from the same moment. With a departure
    /// date, MapKit's arrival is that date plus the travel time (`ETAResponse.expectedArrivalDate`).
    func transitArrival(from: Spot, to: Spot, leaving: Date) async throws -> Date {
        try await Self.limited {
            let request = Self.request(from, to, .transit)
            request.departureDate = leaving
            return try await MKDirections(request: request).calculateETA().expectedArrivalDate
        }
    }

    /// MapKit's answer, or `PlanFailure.timeout` once `seconds` pass, whether or not MapKit has answered.
    static func limited<T: Sendable>(seconds: Double = 15, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await Deadline.race(.seconds(seconds), else: PlanFailure.timeout, work)
    }
}

/// One location fix per request. Nothing runs after the fix arrives or the tab closes.
@MainActor @Observable
final class PlanLocator: NSObject, @preconcurrency CLLocationManagerDelegate {
    enum State: Equatable { case idle, finding, found(Spot), denied, approximate, failed }
    private(set) var state = State.idle
    @ObservationIgnored private var manager: CLLocationManager?

    @ObservationIgnored var finished: (() -> Void)?
    private let makeManager: () -> CLLocationManager
    private let timeout: Duration
    @ObservationIgnored private var deadline: Task<Void, Never>?
    var deadlineRunning: Bool { deadline != nil }

    init(timeout: Duration = .seconds(12), makeManager: @escaping () -> CLLocationManager = { CLLocationManager() }) {
        self.timeout = min(timeout, .seconds(12))
        self.makeManager = makeManager
    }

    @ObservationIgnored private var requestedPermission = false
    private(set) var fixDate: Date?

    var canChoose: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-plan-typed") { return false }
        #endif
        return [.authorizedAlways, .authorizedWhenInUse, .notDetermined].contains(makeManager().authorizationStatus)
    }

    var allowed: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-plan-typed") { return false }
        #endif
        let manager = makeManager()
        return [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus)
            && manager.accuracyAuthorization == .fullAccuracy
    }

    func find() {
        guard state != .finding else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-plan-earlier") {
            state = .finding
            Task { if state == .finding { finish(.failed) } }
            return
        }
        #endif
        let manager = makeManager()
        self.manager = manager
        state = .finding
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        requestedPermission = false
        if manager.authorizationStatus != .notDetermined { startDeadline() }
        manager.delegate = self
    }

    private func startDeadline() {
        guard deadline == nil else { return }
        deadline = Task { [weak self, timeout] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard !Task.isCancelled else { return }
            self?.finish(.failed)
        }
    }

    func stop() {
        deadline?.cancel()
        deadline = nil
        manager?.delegate = nil
        manager?.stopUpdatingLocation()
        manager = nil
        if state == .finding { state = .idle }
    }

    private func finish(_ state: State) {
        stop()
        self.state = state
        finished?()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard manager === self.manager else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            guard !requestedPermission else { return }
            requestedPermission = true
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            startDeadline()
            if manager.accuracyAuthorization == .fullAccuracy { manager.requestLocation() } else { finish(.approximate) }
        default: finish(.denied)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard manager === self.manager else { return }
        guard let point = locations.last, point.horizontalAccuracy >= 0, CLLocationCoordinate2DIsValid(point.coordinate),
              abs(point.timestamp.timeIntervalSinceNow) < 120 else { finish(.failed); return }
        // A fix from a cell tower or a while ago can be streets away. Ask again until the deadline: with nothing better,
        // the plan on screen stays, marked as from an earlier location, or the rider chooses a start.
        guard Self.isStreetLevel(point, at: .now) else { manager.requestLocation(); return }
        fixDate = point.timestamp
        finish(.found(Spot(lat: point.coordinate.latitude, lon: point.coordinate.longitude)))
    }

    /// Good enough to say which street a plan starts on: the trip monitor's accuracy and the guide's freshness.
    static func isStreetLevel(_ point: CLLocation, at now: Date) -> Bool {
        (0...TripMonitor.worstAccuracy).contains(point.horizontalAccuracy) && abs(now.timeIntervalSince(point.timestamp)) <= TripProgress.oldest
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        guard manager === self.manager else { return }
        finish((error as? CLError)?.code == .denied ? .denied : .failed)
    }
}

@MainActor @Observable
final class PlanSearch: NSObject, @preconcurrency MKLocalSearchCompleterDelegate {
    private(set) var results: [MKLocalSearchCompletion] = []
    private(set) var failed = false
    @ObservationIgnored private let completer = MKLocalSearchCompleter()
    private(set) var region = MKCoordinateRegion(.world)
    private var focus: Spot?

    /// Searches around the same area as another search.
    func follow(_ other: PlanSearch) {
        focus = other.focus
        region = other.region
        completer.region = region
    }

    func center(near spot: Spot?) {
        guard focus != spot else { return }
        focus = spot
        if let spot {
            region = RegionPack.covering(spot)?.searchRegion(near: spot)
                ?? MKCoordinateRegion(center: spot.coordinate, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        } else { region = MKCoordinateRegion(.world) }
        completer.region = region
    }

    /// Use the phone's country as a broad hint only. A place chosen during the lookup wins.
    func usePhoneRegion() async {
        guard focus == nil, let code = Locale.current.region?.identifier,
              let country = Locale.current.localizedString(forRegionCode: code) else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = country
        request.resultTypes = .address
        guard let result = try? await MKLocalSearch(request: request).start(),
              focus == nil, !Task.isCancelled else { return }
        region = result.boundingRegion
        completer.region = region
    }

    override init() {
        super.init()
        completer.delegate = self
        completer.region = region
        completer.resultTypes = [.address, .pointOfInterest]
    }

    #if DEBUG
    private(set) var sample: PlanPlace?
    #endif

    func update(_ text: String) {
        failed = false
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-plan-typed") {
            sample = Self.samples.first { !text.isEmpty && $0.name.localizedCaseInsensitiveContains(text) }
            return
        }
        #endif
        if text.isEmpty { completer.cancel(); results = [] } else { completer.queryFragment = text }
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) { results = completer.results }
    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        results = []
        failed = (error as? MKError)?.code != .placemarkNotFound
    }

    func resolve(_ request: MKLocalSearch.Request) async throws -> PlanPlace? {
        #if DEBUG
        if let sample { return sample }
        #endif
        request.region = region
        guard let item = try await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        let point = item.placemark.coordinate
        return PlanPlace(name: item.name ?? "Destination", spot: Spot(lat: point.latitude, lon: point.longitude))
    }
}

/// Map and schedule data. Loaded off the main thread the first time the tab opens.
struct PlanData: Sendable {
    let streets: StreetMap?
    let terrain: Terrain?
    let transit: TransitMap?
    let subwayExpired: Bool
    let busExpired: Bool

    static let outside = PlanData(streets: nil, terrain: nil, transit: nil, subwayExpired: false, busExpired: false)

    static func load(_ bundle: Bundle = .main, at date: Date = .now, pack: RegionPack = .bundled) async -> PlanData {
        await Task.detached(priority: .userInitiated) {
            func file(_ name: String) -> Data? { bundle.url(forResource: name, withExtension: "json").flatMap { try? Data(contentsOf: $0) } }
            let transit = await TransitMap.load(at: date, in: pack)
            return PlanData(streets: pack.streets.flatMap(file).flatMap { try? StreetMap(data: $0) },
                            terrain: pack.elevation.flatMap(file).flatMap { Terrain(data: $0, bridges: pack.bridges) },
                            transit: transit,
                            subwayExpired: pack.transitParts[.subway] != nil && transit?.covers(.subway, at: date) != true,
                            busExpired: pack.transitParts[.bus] != nil && transit?.covers(.bus, at: date) != true)
        }.value
    }
}

extension PlanData {
    /// What a trip on `date` can use. A part that ends before then is expired for that trip.
    func serving(_ date: Date) -> PlanData {
        guard let transit else { return self }
        let then = transit.serving(date)
        func ends(_ part: TransitPart) -> Bool { transit.infos.contains { $0.part == part } && then?.infos.contains { $0.part == part } != true }
        return PlanData(streets: streets, terrain: terrain, transit: then, subwayExpired: subwayExpired || ends(.subway), busExpired: busExpired || ends(.bus))
    }
}

/// Everything the planner takes from the board and settings, copied once per plan.
struct PlanRider: Equatable, Sendable {
    var charge: ChargeReading?
    var reserve = 15
    var mode: Int?
    /// The mode numbers the board has. Nil when unknown, which allows every mode the range model has.
    var modes: [Int]?
    var energy: RangeModel?
    var pace = SkatePace()
    /// The wheels and pulley the pace was learned on. A skate leg's check teaches only its own setup.
    var setup: Setup?
    /// Ignores when the battery was read, so a repeat of the same level doesn't start a new plan.
    var undated: PlanRider {
        var copy = self
        copy.charge = charge.map { ChargeReading(percent: $0.percent, date: .distantPast) }
        return copy
    }
}

/// What weather and daylight are judged from, kept with the plan so every update covers the trips as timed.
struct TripWindow: Sendable {
    let hours: [WeatherHour]
    let start: Spot
    let end: Spot
    /// The straight-line skate estimate, the shortest window judged. Seconds.
    let estimate: TimeInterval

    /// Weather where `option` is outside, as timed, and daylight at its start and arrival. An option without timed street legs, such as Apple's, is judged over its whole time.
    func context(for option: TripOption, at now: Date) -> TripContext {
        guard !option.outside.isEmpty else { return context(at: now, minutes: option.minutes) }
        let arrives = now.addingTimeInterval(option.minutes * 60)
        return TripContext(weather: RideWeather.assess(hours, outside: option.outside, from: now, to: arrives),
                           dark: Daylight.isDark(now, at: start) || Daylight.isDark(arrives, at: end))
    }

    /// Weather and daylight from `now` until the longest trip arrives, waits and changes included.
    func context(at now: Date, minutes: Double) -> TripContext {
        let length = max(estimate, minutes * 60)
        return TripContext(weather: RideWeather.assess(hours, from: now, to: now.addingTimeInterval(length)),
                           dark: Daylight.isDark(now, at: start) || Daylight.isDark(now.addingTimeInterval(length), at: end))
    }
}

struct TripPlan: Sendable {
    /// Options with real street routes.
    private let detailed: [TripOption]
    /// Rougher ones, kept only to say what a shortcut saves.
    private let compared: [TripOption]
    private let window: TripWindow
    /// The outlook over the longest timed option, for the plan as a whole. Each option is judged on its own.
    private(set) var context = TripContext()
    /// Each option's weather and daylight, from now until it arrives.
    private(set) var contexts: [String: TripContext] = [:]
    private(set) var verdicts: [String: TripScore.Verdict] = [:]
    let credit: WeatherCredit?
    /// When it was made, by the clock on the wall.
    let created: Date
    /// When the trip is for.
    let when: TripWhen
    /// Tells this plan's comparison from another's without keeping when it was made.
    let id = UUID()
    let subwayExpired: Bool
    let busExpired: Bool
    /// Apple Maps was throttling or paused, so some routes are straight-line guesses or missing.
    let mapsBusy: Bool
    static let ridingRisk = "This route may include traffic, bad surfaces, hills or places where riding isn’t allowed. You decide where to ride."
    var skating: RegionPack.Skating?
    /// The law where this trip is, if Coastal knows it and the trip could be skated.
    var placeNotice: String? {
        skating?.allowed == false || options.contains { $0.skateMiles > 0 } ? skating?.notice : nil
    }
    var placeHeadline: String? { placeNotice == nil ? nil : skating?.headline }
    var riskNotice: String? { skating?.allowed != false && options.contains { $0.skateMiles > 0 } ? Self.ridingRisk : nil }
    /// One line that stays on screen beside Start. `ridingNotice` has all of it.
    var ridingCaption: String? {
        ridingNotice == nil ? nil : (placeHeadline ?? "You decide where to ride.") + " For information only."
    }
    var ridingNotice: String? {
        let parts = [placeNotice, riskNotice].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    var skateFailure: PlanFailure?
    /// A failed street request must not disappear behind an otherwise empty handoff to Maps.
    var streetProblem: String? {
        guard !options.contains(where: { $0.kind != .apple }), let skateFailure, skateFailure != .noRoute else { return nil }
        return skateFailure.message
    }
    /// Notes about the timetable's age, shown under the options.
    let dataNotes: [String]
    /// The lines the plan's one extra search left out, because they weren't running or were suspended. Empty when
    /// it ran none.
    let banned: Set<String>
    /// Apple's transit time, set by `PlanModel` once MapKit answers. The plan never waits for it.
    var apple = AppleTime.checking
    /// The leave time Apple's known time was asked from. Its arrival is anchored here, never to a later clock.
    var appleAsked: Date?
    /// The start and end Apple's time was asked for.
    var applePlaces: [Spot]?
    /// Coastal's way and runs when Apple answered. The verdict holds only while they stay.
    var appleAgainst: TransitPair.Against?
    /// Coastal's best transit way beside Apple's. Nil without both.
    private(set) var pair: TransitPair?

    private(set) var options: [TripOption] = []
    private(set) var best: String?
    /// The quickest option the rider could take, when it isn't `best` and saves at least 2 minutes.
    private(set) var fastest: String?
    private(set) var reason = ""
    /// What to do, above the routes.
    private(set) var headline = ""
    /// One line for every other shown option.
    private(set) var notes: [String: String] = [:]
    /// When the recommended way sets off, as last timed: the time of the update, or for a later trip its own start. Each
    /// way has its own `start` and `arrives`, which differ in a plan to be there by a time.
    private(set) var updated: Date
    /// The clock at the last update.
    private(set) var timed: Date
    /// Asked to be there by a time, and nothing gets there: the ways shown are the soonest, leaving now.
    private(set) var tooLate = false
    private(set) var live = LiveTransit()
    /// The trip starts later than now, so it can't be guided yet.
    func isLater(at now: Date) -> Bool { updated.timeIntervalSince(now) >= Self.soon }
    /// A start this near counts as now.
    private static let soon: TimeInterval = 300
    /// Live times and alerts can still change it. Later than that, the timetable is all there is.
    func isNear(at now: Date) -> Bool { updated.timeIntervalSince(now) < TripWhen.alertsReach }

    init(detailed: [TripOption], compared: [TripOption], window: TripWindow,
         credit: WeatherCredit?, created: Date, subwayExpired: Bool, busExpired: Bool, mapsBusy: Bool = false,
         dataNotes: [String] = [], banned: Set<String> = [], when: TripWhen = .now) {
        self.detailed = detailed
        self.compared = compared
        self.window = window
        context = window.context(at: created, minutes: 0)
        self.credit = credit
        self.created = created
        self.subwayExpired = subwayExpired
        self.busExpired = busExpired
        self.mapsBusy = mapsBusy
        self.dataNotes = dataNotes
        self.banned = banned
        self.when = when
        updated = when.start(at: created)
        timed = created
    }

    /// A faster departure can bring a hidden transit card back on the next refresh.
    var rides: [TransitRide] { detailed.flatMap(\.draft.rides) }
    var recommended: TripOption? { options.first { $0.id == best } }

    func context(for option: TripOption) -> TripContext { contexts[option.id] ?? context }
    /// Ruled out by ice or the battery, so the plan shouldn't send the rider off on it.
    func isBlocked(_ option: TripOption) -> Bool { verdicts[option.id]?.blocker != nil }
    var smoothest: String? { TripScore.smoothest(options, context(for:)) }

    /// The banner for the selected option, when rain, snow or ice meets it. It names the recommended way.
    func banner(for option: TripOption) -> String? {
        guard let weather = context(for: option).weather, let lead = weather.warning(at: updated, in: option.zone),
              let most = options.map(\.skateMinutes).max(), options.contains(where: { $0.skateMiles > 0 }) else { return nil }
        guard let recommended else { return lead + (weather.road == .ice ? " Don’t skate." : " Skate with care.") }
        if case .rain = weather.road, recommended.id == option.id, option.skateMinutes > TripScore.shortSkate {
            return "\(lead) This way still has \(Int(option.skateMinutes.rounded())) min of skating."
        }
        // The recommended way skates less, or arrives before the weather does.
        let drier = recommended.id != option.id && context(for: recommended).weather.map { $0.warning(at: updated) == nil } == true
        return recommended.skateMinutes < most || drier ? "\(lead) \(TripScore.mode(recommended)) recommended." : "\(lead) Skate with care."
    }

    private func appleOption(_ id: String) -> TripOption {
        var option = TripOption(id: id, kind: .apple, fixedMinutes: apple.minutes ?? 0)
        option.fixedAt = apple.minutes == nil ? nil : appleAsked
        option.fixedZone = RegionPack.zone(at: window.start)
        return option
    }

    /// New battery, mode or train times, with no new routes.
    mutating func update(_ rider: PlanRider, mode: Int?, live: LiveTransit, at now: Date) {
        var timed = detailed.map { option in
            option.kind == .apple ? appleOption(option.id) : option.timed(rider, mode: mode, live: live, when: when, now: now)
        }
        let others = compared.map { $0.timed(rider, mode: mode, live: live, when: when, now: now) }
        // To be there by a time, only ways that make it. When none does, all of them, leaving now.
        let making = timed.filter { $0.kind != .apple && $0.running && $0.inTime }
        tooLate = when.deadline != nil && making.isEmpty
        if !tooLate { timed.removeAll { $0.kind != .apple && !$0.inTime } }
        // The plan's own start, until the recommended way gives it.
        let start = making.compactMap(\.start).min() ?? when.start(at: now)
        func starts(_ option: TripOption) -> Date { option.start ?? start }
        // Two skate routes: compare measured streets and times, in the minutes as timed now.
        if let a = timed.firstIndex(where: { $0.id == "skate" }), let b = timed.firstIndex(where: { $0.id == TripOption.alternateSkate }) {
            func streets(_ option: TripOption) -> Double { TripScore.streetWeight(option.quality, option.roads) }
            let (calm, busy) = streets(timed[b]) < streets(timed[a]) ? (b, a) : (a, b)
            (timed[calm].routeNote, timed[busy].routeNote) = TripScore.routes(calm: timed[calm], busy: timed[busy], now: start)
        }
        context = window.context(at: start, minutes: timed.filter(\.running).map(\.minutes).max() ?? 0)
        contexts = Dictionary(timed.map { ($0.id, window.context(for: $0, at: starts($0))) }, uniquingKeysWith: { first, _ in first })
        verdicts = Dictionary(timed.map { ($0.id, TripScore.judge($0, context(for: $0))) }, uniquingKeysWith: { first, _ in first })
        // Apple's transit card has no steps, so Coastal can't guide it: it is never ranked or recommended.
        var ranked = TripScore.ranked(timed, context(for:))
        let apple = timed.first { $0.kind == .apple }
        // A way Apple Maps found streets for comes before one measured in a straight line, which can cross water. With
        // no such way, as offline, the estimates stay in order.
        ranked = ranked.filter { !$0.unverified } + ranked.filter(\.unverified)
        // A short walk beats carrying the board for a few minutes saved.
        if let walk = ranked.first(where: { TripScore.isShortWalk($0, among: timed) }), ranked.first?.kind == .skate,
           !walk.unverified {
            ranked.removeAll { $0.id == walk.id }
            ranked.insert(walk, at: 0)
        }
        let winner = ranked.first { $0.kind != .walk || $0.walkMiles <= 2 }
        fastest = Self.fastest(timed, best: winner, verdicts: verdicts)
        updated = winner?.start ?? start
        self.timed = now
        // Keep the skate even when it's ruled out, so the rider can see why.
        let skate = timed.filter { option in option.kind == .skate && !ranked.contains { $0.id == option.id } }
        var shown = TripScore.distinct(ranked, keeping: Set([winner?.id, fastest].compactMap { $0 }))
        // Apple's way sits beside Coastal's quickest transit, on top when it is faster. With no Coastal
        // transit at all, it leads the list.
        pair = nil
        if let apple {
            if let coast = TransitPair.coastSide(shown) {
                // Ways that are there by a time set off at different times, so who arrives first says nothing.
                let lead = when.deadline != nil ? nil
                    : TransitPair.comparable(coast: shown[coast], apple: self.apple.minutes, asked: appleAsked, against: appleAgainst, now: updated)
                    .map { TransitPair.lead(coast: $0.coast, apple: $0.apple) }
                let pair = TransitPair(coast: shown[coast].id, lead: lead)
                shown.insert(apple, at: pair.appleFirst ? coast : coast + 1)
                self.pair = pair
            } else {
                shown.insert(apple, at: 0)
            }
        }
        options = shown + skate
        best = winner?.id
        let stuck = skate.isEmpty ? "Transit directions are in Apple Maps."
            : skate.first.map { context(for: $0) }?.weather?.road == .ice ? "Streets may be icy. Don’t skate." : "Not enough battery to skate there."
        reason = winner.map { TripScore.reason($0, among: options + others, context(for:)) } ?? stuck
        notes = [:]
        headline = reason
        if let winner, let won = verdicts[winner.id] {
            for option in options where option.id != winner.id {
                notes[option.id] = TripScore.note(option, verdicts[option.id] ?? .init(), best: winner, won, fastest: option.id == fastest, now: updated)
            }
            if !TripScore.isShortWalk(winner, among: timed), let quick = options.first(where: { $0.id == fastest }), let verdict = verdicts[quick.id],
               let text = TripScore.headline(winner, won, fastest: quick, verdict, now: updated) { headline = text }
        }
        // Apple's row is compared with Coastal's best transit, never with the Recommended way. Alone, it says why.
        if let apple { notes[apple.id] = pair == nil ? TransitPair.noCoastalTransit : nil }
        self.live = live
    }

    func skateName(_ option: TripOption) -> String {
        guard option.kind == .skate, let other = options.first(where: { $0.kind == .skate && $0.id != option.id }) else { return "Skate" }
        if option.minutes < other.minutes { return "Skate, quicker" }
        if (option.roads?.separated ?? 0) * option.trafficCoverage >= 0.5 { return "Skate, protected lanes" }
        return "Skate"
    }

    func comparison(_ option: TripOption) -> String? {
        guard let recommended, option.id != best, option.timeKnown, recommended.timeKnown else { return nil }
        let gap: Int
        if option.kind == .apple {
            guard when.deadline == nil, pair == nil || pair?.lead != nil,
                  let basis = TransitPair.comparable(coast: recommended, apple: apple.minutes, asked: appleAsked,
                                                     against: pair?.coast == best ? appleAgainst : nil, now: updated) else { return nil }
            gap = Int(basis.apple.rounded()) - Int(basis.coast.rounded())
        } else {
            gap = Int(option.span.rounded()) - Int(recommended.span.rounded())
        }
        if gap == 0 { return "Same time as recommended" }
        return "\(abs(gap)) min \(gap > 0 ? "slower" : "faster") than recommended"
    }

    /// The time difference has its own line, so keep only service and route warnings here.
    func cardReason(_ option: TripOption) -> String? {
        guard let recommended, option.id != best, let verdict = verdicts[option.id],
              let winner = verdicts[recommended.id], option.kind != .apple else { return notes[option.id] }
        if option.impact?.kind == .suspended { return notes[option.id] }
        return TripScore.note(option, verdict, best: recommended, winner, fastest: true, now: updated)
    }

    func shortcut(_ option: TripOption) -> String? { TripScore.shortcut(option, among: detailed.isEmpty ? [] : options + compared) }

    /// The quickest option that isn't ruled out by ice or the battery, Apple's excepted, when it beats `best` by 2 shown minutes.
    private static func fastest(_ options: [TripOption], best: TripOption?, verdicts: [String: TripScore.Verdict]) -> String? {
        guard let best else { return nil }
        let quickest = options.filter {
            $0.running && $0.kind != .apple && verdicts[$0.id]?.blocker == nil && (best.unverified || !$0.unverified)
        }
            .min { $0.span == $1.span ? $0.id < $1.id : $0.span < $1.span }
        guard let quickest, quickest.id != best.id, Int(best.span.rounded()) - Int(quickest.span.rounded()) >= 2 else { return nil }
        return quickest.id
    }
}

extension TransitMove {
    /// The street part of a leg into or out of a station goes to the entrance the timetable names, not the platform.
    var atEntrance: TransitMove {
        guard let entrance, !inStation else { return self }
        var move = TransitMove(from: leavesStation ? entrance.spot : from, to: leavesStation ? to : entrance.spot, toward: toward, miles: miles,
                               minutes: minutes, station: station, inStation: inStation, walking: walking, quality: quality, safety: safety,
                               timing: timing, route: route)
        move.entrance = entrance
        move.leavesStation = leavesStation
        move.unverified = unverified
        return move
    }
}

extension TransitRide {
    /// Drawn straight from stop to stop, because the timetable has no shape for this run: buses, and subway runs
    /// whose shape is blank.
    var approximatePath: Bool { !calls.isEmpty && path == calls.map(\.spot) }
}

/// Gathers routes, weather and schedules for one trip.
struct TripPlanner: Sendable {
    var skatingRule: @Sendable (Spot, Spot) -> RegionPack.Skating? = { start, end in
        let rules = [start, end].compactMap { RegionPack.covering($0)?.skating }
        return rules.first { !$0.allowed } ?? rules.first
    }
    var routes: any RouteSource = AppleRoutes()
    var forecast: any ForecastSource = BestForecast.shared
    var live: any LiveSource = RegionalTransit()
    /// The planner's clock. Always the real time in release builds; debug UI tests can start it at a set hour.
    var now: @Sendable () -> Date = { .now }
    /// Fetches a newer timetable when one is due; true when one was activated. Nothing by default, so tests and
    /// samples stay off the network; the app's planner uses `refreshTimetable`, with or without a live relay.
    var timetables: @Sendable (RegionPack) async -> Bool = { _ in false }

    var loadPack: @Sendable (RegionPack) async -> PlanData = { await PlanData.load(pack: $0) }

    /// The timetable server's check, and the schedule warning updated after a new timetable.
    static let refreshTimetable: @Sendable (RegionPack) async -> Bool = { pack in
        guard let base = pack.updates, await pack.store.refreshIfDue(base: base, at: .now) else { return false }
        await ScheduleStatus.shared.check()
        return true
    }
    /// How long a plan waits for live train times before going on with the schedule.
    var liveDeadline = Duration.seconds(4)
    var maps: MapsPause = .shared
    /// Apple transit times asked per pair of places, shared with a trip's pre-boarding check.
    var appleLimit: AppleTransitLimit = .shared
    /// Apple's transit arrival for the pair beside Coastal's transit. Never part of a plan, so a plan never waits for it.
    var appleCheck: AppleTransitCheck { AppleTransitCheck(routes: routes, maps: maps, limit: appleLimit) }
    /// Street routes for transit legs in one plan, leading options first. Apple throttles apps that ask too often;
    /// a leg past the budget keeps its straight-line guess.
    static let legRoutes = 12
    var legBudget = Self.legRoutes
    static let farthestSkate = 25.0
    /// Straight-line miles. Farther than this, walking the whole way isn't worth offering.
    static let farthestWalk = 1.5

    /// `now` is the clock; `when` is when the trip is wanted.
    func plan(from start: Spot, to end: Spot, rider: PlanRider, mode: Int? = nil, data: PlanData, at now: Date,
              when: TripWhen = .now) async throws -> TripPlan {
        let data = when == .now ? data : data.serving(when.date(at: now))
        let straight = start.miles(to: end), apple = AppleAsk(maps: maps, now: now)
        let rule = skatingRule(start, end)
        let canSkate = rule?.allowed != false
        async let weatherResult = try? forecast.hours(at: start, around: now)
        async let skateResult: Result<[PlannedRoute], PlanFailure> = straight > Self.farthestSkate
            ? .failure(.noRoute) : result { try await route(start, end, walking: !canSkate, apple) }
        let speed = rider.pace.mph(mode: mode ?? rider.mode ?? 2)
        let ask = TransitAsk(from: start, to: end, date: when.deadline ?? when.start(at: now), arriving: when.deadline != nil, mph: speed, skating: canSkate)
        // Transit is worth a search past 0.4 straight miles. Apple's row is offered on every plan.
        let transitTrip = straight > Self.nearestTransit
        async let found = transitTrip ? Self.search(data.transit, ask) : TransitOptions.Found()

        let search = await found
        var drafts = search.options
        // Scheduled runs re-time each ride where no live feed does, from before the first timing.
        let scheduled = LiveTransit(schedule: data.transit)
        // Live times only refine the schedule, so a slow relay mustn't hold street routing. The live refresh catches up.
        let rides = drafts.flatMap(\.draft.rides), near = ask.date.timeIntervalSince(now) < TripWhen.alertsReach
        let times = rides.isEmpty || !near ? scheduled : (try? await Deadline.race(liveDeadline, else: PlanFailure.timeout) { [live] in
            await live.update(scheduled, for: rides, at: now)
        }) ?? scheduled
        func time(_ option: TripOption) -> TripOption { option.timed(rider, mode: mode, live: times, when: when, now: now) }
        // Nothing gets there in time, so show what gets there soonest. Those ways come from a search that leaves now.
        if when.deadline != nil, transitTrip, !drafts.map(time).contains(where: { $0.running && $0.inTime }) {
            let soonest = TransitAsk(from: start, to: end, date: now, arriving: false, mph: speed, skating: canSkate)
            drafts += await Self.search(data.transit, soonest).options.filter { option in !drafts.contains { $0.id == option.id } }
        }
        // Late and cancelled trains change which way is best, so search again where the feeds put them.
        let running = when.deadline == nil ? times.runs(at: TripWhen.seen(ask.date, now: now)) : nil
        if let map = data.transit, let running {
            let extra = await Self.search(map, ask, live: running)
            drafts += extra.options.filter { option in !drafts.contains { $0.id == option.id } }
        }
        // One more search without the lines that aren't running or are suspended where the rider would use them.
        var banned: Set<String> = []
        if let map = data.transit, let lines = TransitOptions.extraBan(drafts.map(time), after: search.bans) {
            banned = lines
            let extra = await Self.banning(lines, map, ask, live: running)
            drafts += extra.filter { option in !drafts.contains { $0.id == option.id } }
        }
        let (hours, credit) = await weatherResult ?? ([], nil)
        // A first guess for choosing routes. `TripPlan.update` judges again over the timed options.
        let window = TripWindow(hours: hours, start: start, end: end, estimate: max(10, straight * Self.streetDetour / speed * 60) * 60)
        let context = window.context(at: when.deadline.map { max(now, $0 - window.estimate) } ?? when.start(at: now), minutes: 0)
        let weather = context.weather

        var detailed: [TripOption] = []
        let skate = await skateResult
        let answers = (try? skate.get()) ?? []
        let routed = answers.filter { canSkate && !$0.onFoot }
        let skates = routed.map { skating($0, id: "skate", from: start, to: end, data: data, weather: weather) }
        // Real streets for the leading options only.
        let leading = TripScore.ranked(TripOption.making(drafts.map(time)), context)
        // One of each family first, so a kind of way isn't lost before its streets are asked for.
        var chosen = TripScore.shortlist(leading, count: TripScore.transitWays)
        if let walk = leading.first(where: { $0.walkMiles > 0 }), !chosen.contains(where: { $0.id == walk.id }) { chosen.append(walk) }
        // The leg budget goes to the leading options first.
        var left = min(Self.legRoutes, max(0, legBudget))
        let quotas = chosen.map { option in
            let wanted = option.draft.moves.filter { !$0.inStation && $0.from.miles(to: $0.to) > TripLeg.streetRouteMiles }.count
            defer { left -= min(left, wanted) }
            return min(left, wanted)
        }
        let streets = await withTaskGroup(of: TripOption.self) { group in
            for (option, quota) in zip(chosen, quotas) {
                group.addTask { await detail(option, data: data, weather: weather, mph: speed, quota: quota, apple) }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
        let candidates = skates.map(time)
        // Apple's alternates, judged like options: time, traffic and surface. Apple's first is only its quickest.
        func order(_ option: TripOption) -> Double { (TripScore.cost(option, context) ?? option.minutes + 1000) + TripScore.roadWeight(option) }
        if let pick = candidates.indices.min(by: { order(candidates[$0]) < order(candidates[$1]) }) {
            // The other route stays one tap away, so the rider makes the call. `TripPlan.update` says which is which.
            if let index = Self.alternate(to: pick, among: candidates, routes: routed) {
                detailed.append(skating(routed[index], id: TripOption.alternateSkate, from: start, to: end, data: data, weather: weather))
            }
            detailed.append(candidates[pick])
            if straight <= Self.farthestWalk || RegionPack.covering(start, to: end) == nil {
                detailed.append(await walking(routed[pick], from: start, to: end, apple))
            }
        } else if let foot = answers.first(where: \.onFoot) {
            detailed.append(await walking(foot, from: start, to: end, apple, fallback: canSkate))
        }
        detailed += streets
        try Task.checkCancellation()
        // Apple's transit card is always offered, apart from Coastal's own ways, even when Coastal has no way at all. Its time comes later, from `PlanModel`, and a failed one leaves the card without minutes. Offline on a trip too short for transit, there is nothing to show, so the plan says so instead.
        if detailed.isEmpty, !transitTrip, case .failure(.offline) = skate { throw PlanFailure.offline }
        detailed.append(TripOption(id: "apple", kind: .apple))
        var plan = TripPlan(detailed: detailed, compared: drafts.filter { draft in !chosen.contains { $0.id == draft.id } }, window: window,
                            credit: credit, created: now, subwayExpired: data.subwayExpired, busExpired: data.busExpired,
                            mapsBusy: await apple.busy, dataNotes: data.transit?.notes ?? [], banned: banned, when: when)
        plan.skating = rule
        if straight <= Self.farthestSkate {
            if case .failure(let failure) = skate { plan.skateFailure = failure }
            else if canSkate && routed.isEmpty { plan.skateFailure = .noRoute }
        }
        plan.update(rider, mode: mode, live: times, at: now)
        return plan
    }

    /// Straight miles. Closer than this, Coastal searches no transit of its own. Apple's card is still offered.
    static let nearestTransit = 0.4

    /// One plan's question to the timetable.
    private struct TransitAsk: Sendable {
        let from: Spot
        let to: Spot
        /// When to leave, or with `arriving` when to be there.
        let date: Date
        let arriving: Bool
        let mph: Double
        let skating: Bool
    }

    @concurrent private static func search(_ map: TransitMap?, _ ask: TransitAsk, live: LiveRuns? = nil) async -> TransitOptions.Found {
        map.map { TransitOptions.search($0, from: ask.from, to: ask.to, at: ask.date, skateMPH: ask.mph, skating: ask.skating, arriving: ask.arriving,
                                        live: live, others: live == nil) } ?? TransitOptions.Found()
    }

    @concurrent private static func banning(_ lines: Set<String>, _ map: TransitMap, _ ask: TransitAsk, live: LiveRuns?) async -> [TripOption] {
        TransitOptions.banning(lines, map, from: ask.from, to: ask.to, at: ask.date, skateMPH: ask.mph, skating: ask.skating, arriving: ask.arriving, live: live)
    }

    /// One plan's Apple Maps requests: refused during the app's Maps pause, which they start when Apple throttles
    /// (`MapsPause`, shared with a trip's reroutes).
    private actor AppleAsk {
        let maps: MapsPause
        let now: Date
        private(set) var busy = false
        init(maps: MapsPause, now: Date) { (self.maps, self.now) = (maps, now) }

        func ask<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
            guard maps.allows(at: now) else { busy = true; throw PlanFailure.busy }
            do {
                let answer = try await work()
                maps.answered(asked: now)
                return answer
            } catch {
                if PlanFailure(error) == .busy {
                    busy = true
                    maps.throttled(at: now)
                }
                throw error
            }
        }
    }

    /// A street route: one already fetched costs nothing, otherwise it is an Apple request. Without `apple`, only
    /// one already fetched.
    private func route(_ from: Spot, _ to: Spot, walking: Bool, _ apple: AppleAsk?) async throws -> [PlannedRoute] {
        if let saved = await routes.saved(from: from, to: to, walking: walking) { return saved }
        guard let apple else { throw PlanFailure.noRoute }
        return try await apple.ask { try await routes.routes(from: from, to: to, walking: walking) }
    }

    private func result<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, PlanFailure> {
        do { return .success(try await work()) } catch { return .failure(PlanFailure(error)) }
    }

    private func conditions(_ path: [Spot], data: PlanData, weather: RideWeather?) -> (TripConditions, Bool) {
        let hills = data.terrain?.climb(along: path)
        let bearing = path.first.flatMap { a in path.last.map { a.bearing(to: $0) } } ?? 0
        let conditions = TripConditions(climb: hills?.up ?? 0, descent: hills?.down ?? 0, celsius: weather?.celsius,
                                        headwindMPH: weather?.headwind(bearing: bearing) ?? 0,
                                        hillsKnown: (hills?.covered ?? 0) >= Self.knownHills)
        return (conditions, hills?.earlyDescent == true)
    }

    /// Below this share of the route with known height, a hill may be missing.
    static let knownHills = 0.8

    private typealias StreetProfile = (quality: RouteQuality, safety: RoadSafety)

    private func profile(_ route: PlannedRoute, _ data: PlanData) -> StreetProfile? {
        guard !route.walking,
              let stretches = data.streets?.stretches(of: route.path), let mix = StreetMap.profile(stretches) else { return nil }
        return (mix.quality, mix.safety)
    }

    /// What the skate clock adds to a leg with street data: the climb where terrain covers it.
    private static func timing(_ streets: StreetProfile?, _ leg: TripConditions) -> LegTiming? {
        streets.map { _ in LegTiming(climb: leg.hillsKnown ? leg.climb : nil) }
    }

    private func skating(_ route: PlannedRoute, id: String, from start: Spot, to end: Spot, data: PlanData, weather: RideWeather?) -> TripOption {
        let streets = profile(route, data)
        let (conditions, earlyDescent) = conditions(route.path, data: data, weather: weather)
        var move = TransitMove(from: start, to: end, toward: "", miles: route.miles, minutes: 0, quality: streets?.quality, safety: streets?.safety,
                               timing: Self.timing(streets, conditions))
        move.route = route.frozen
        var option = TripOption(id: id, kind: .skate, draft: Itinerary(steps: [.move(move)], extraFares: 0))
        option.paths = [TripPath(spots: route.path, style: .skate)]
        option.notices = route.notices
        option.conditions = conditions
        option.earlyDescent = earlyDescent
        return option
    }

    static let walkingPath = "No cycling route for this stretch. Walk and carry your board."

    /// The quickest route by Coastal's own timing when Coastal picked another, whatever Apple's order, or
    /// else a route with a lower street penalty. When Coastal picked a route other than Apple's first and
    /// neither applies, Apple's first stays one tap away. A walking path says nothing about lanes, so it is never
    /// offered as the other route.
    static func alternate(to pick: Int, among candidates: [TripOption], routes: [PlannedRoute]) -> Int? {
        guard !routes[pick].walking else { return nil }
        let others = candidates.indices.filter { $0 != pick && !routes[$0].walking }
        if let quickest = others.min(by: { candidates[$0].minutes < candidates[$1].minutes }),
           candidates[quickest].minutes < candidates[pick].minutes { return quickest }
        guard pick == 0 else { return routes[0].walking ? nil : 0 }
        func streets(_ option: TripOption) -> Double { TripScore.streetWeight(option.quality, option.roads) }
        // A twentieth of a minute per skated minute: a minute on a 20-minute ride.
        return candidates.indices.dropFirst().filter { !routes[$0].walking && streets(candidates[$0]) < streets(candidates[0]) - 0.05 }
            .min { streets(candidates[$0]) < streets(candidates[$1]) }
    }

    /// Street miles per straight mile, for a trip without a street route.
    static let streetDetour = 1.3
    static let walkEstimate = "Walking time is an estimate: Apple Maps had no walking route."
    static let legEstimate = "Part of this way is an estimate: Apple Maps had no street route."
    static let noBattery = "Battery on arrival isn’t known."

    /// Walk on Apple's walking route. The skate's route is reused only when it already was Apple's walking
    /// answer; otherwise one walking request. Without one, the time is an estimate and there are no turns.
    private func walking(_ skate: PlannedRoute, from start: Spot, to end: Spot, _ apple: AppleAsk, fallback: Bool = true) async -> TripOption {
        let answer = skate.onFoot ? skate : (try? await route(start, end, walking: true, apple))?.first
        let foot = answer?.frozen?.walked
        var move = TransitMove(from: start, to: end, toward: "", miles: foot?.miles ?? answer?.miles ?? start.miles(to: end) * Self.streetDetour,
                               minutes: 0, walking: true)
        move.route = foot
        move.unverified = answer == nil
        var option = TripOption(id: "walk", kind: .walk, draft: Itinerary(steps: [.move(move)], extraFares: 0))
        if let answer {
            option.paths = [TripPath(spots: answer.path, style: .walk)]
            option.notices = answer.notices
            if fallback && skate.onFoot { option.routeNote = Self.walkingPath }
        } else {
            option.paths = [TripPath(spots: [start, end], style: .walk, approximate: true)]
            option.routeNote = Self.walkEstimate
        }
        return option
    }

    /// Replaces straight-line guesses with street routes, for up to `quota` legs. A leg that fails or is past the
    /// quota keeps its guess.
    private func detail(_ option: TripOption, data: PlanData, weather: RideWeather?, mph: Double, quota: Int, _ apple: AppleAsk) async -> TripOption {
        var draft = option.draft, paths: [TripPath] = [], notices: [String] = [], walkingPath = false, quota = quota
        var total = TripConditions(celsius: weather?.celsius), wind = 0.0
        var firstDescent: Bool?
        for index in draft.steps.indices {
            switch draft.steps[index] {
            case .ride(let ride): paths.append(TripPath(spots: ride.path, style: .ride(ride.line), approximate: ride.approximatePath))
            case .move(let leg):
                guard !leg.inStation else { continue }
                var move = leg.atEntrance
                var path = [move.from, move.to], routed = false
                var streets: StreetProfile?
                let far = move.from.miles(to: move.to) > TripLeg.streetRouteMiles, asking = far && quota > 0
                if asking { quota -= 1 }
                // Past the quota, only a route already fetched.
                if far, let route = await street(move, data: data, mph: mph, asking ? apple : nil) {
                    move.miles = route.miles
                    if route.onFoot && !move.walking {
                        move.walking = true
                        walkingPath = true
                    }
                    streets = move.walking ? nil : profile(route, data)
                    move.quality = streets?.quality
                    move.safety = streets?.safety
                    path = route.path
                    move.route = move.walking ? route.frozen?.walked : route.frozen
                    routed = true
                    notices += route.notices
                }
                move.unverified = far && !routed
                if !move.walking {
                    let (leg, descent) = conditions(path, data: data, weather: weather)
                    if firstDescent == nil, move.miles > 0 { firstDescent = routed && descent }
                    move.timing = Self.timing(streets, leg)
                    total.climb += leg.climb
                    total.descent += leg.descent
                    // A straight-line guess has no street path, so its hills are unknown.
                    total.hillsKnown = total.hillsKnown && leg.hillsKnown && (routed || move.from.miles(to: move.to) <= TripLeg.streetRouteMiles)
                    wind += leg.headwindMPH * move.miles
                }
                draft.steps[index] = .move(move)
                paths.append(TripPath(spots: path, style: move.walking ? .walk : .skate, approximate: !routed))
            }
        }
        var result = TripOption(id: option.id, kind: .transit, draft: draft)
        if result.skateMiles > 0 { total.headwindMPH = wind / result.skateMiles }
        result.conditions = total
        result.earlyDescent = firstDescent == true
        result.paths = paths
        result.notices = Array(Set(notices)).sorted()
        result.routeNote = [walkingPath ? Self.walkingPath : nil, result.unverified ? Self.legEstimate : nil,
                            result.unverifiedSkate ? Self.noBattery : nil].compactMap { $0 }.joined(separator: " ")
        if result.routeNote?.isEmpty == true { result.routeNote = nil }
        return result
    }

    /// The leg's street route. For skating, the alternate with the least time, traffic and rough surface, judged
    /// as `TripScore` judges a skate. Uses the alternates already returned, so it asks Apple for nothing more.
    private func street(_ move: TransitMove, data: PlanData, mph: Double, _ apple: AppleAsk?) async -> PlannedRoute? {
        guard let found = try? await route(move.from, move.to, walking: move.walking, apple) else { return nil }
        guard !move.walking else { return found.first }
        let cycling = found.filter { !$0.onFoot }
        guard !cycling.isEmpty else { return found.first }
        return cycling.min { a, b in
            func cost(_ route: PlannedRoute) -> Double {
                route.miles / mph * 60 * Self.streetFactor(route.path, walking: route.walking, data: data)
            }
            return cost(a) < cost(b)
        }
    }

    /// 1 plus the traffic and rough-surface weight of a skate route, from the street map already loaded. Plan picks a
    /// leg's streets by time times this; a mid-trip reroute picks the same way (S22), with no new requests.
    static func streetFactor(_ path: [Spot], walking: Bool, data: PlanData?) -> Double {
        guard !walking else { return 1 }
        let mix = data?.streets?.profile(of: path)
        return 1 + TripScore.streetWeight(mix?.quality, mix?.safety)
    }
}

@MainActor @Observable
final class PlanModel {
    enum Phase: Equatable { case empty, locating, planning, ready, failed(String), needsStart(String) }
    let locator: PlanLocator
    private(set) var usingEarlierLocation = false
    private(set) var locatingStart = true
    private(set) var locationAllowed = false
    private(set) var canChooseLocation = false
    private var lastFix: Date?
    private var isRecent: Bool {
        guard let lastFix else { return false }
        return (0...30).contains(planner.now().timeIntervalSince(lastFix))
    }
    /// Keep the displayed plan and its endpoints together while checking a replacement route.
    private var pendingHere: PlanPlace?
    private var earlierHere: PlanPlace?
    private var interrupted: Phase?
    let search = PlanSearch()
    private(set) var data: PlanData?
    private(set) var region: RegionPack?
    private var nearby: Spot?
    @ObservationIgnored private var loading: (generation: Int, task: Task<PlanData, Never>)?
    private func updateRegion() {
        let from = origin?.spot, to = destination?.spot
        let usual = recent.first?.spot ?? saved.first?.spot
        search.center(near: nearby ?? usual ?? from ?? to)
        let next = (from ?? to ?? nearby ?? usual).flatMap { RegionPack.covering($0, to: to) }
        if next?.id != region?.id {
            region = next
            data = nil
            loading = nil
        }
        if defaults === UserDefaults.standard, from != nil, to != nil {
            ScheduleStatus.shared.planned(in: next)
        }
    }
    /// The schedule update `data` was loaded from.
    @ObservationIgnored private var dataUpdates = 0
    private(set) var phase = Phase.empty
    private(set) var plan: TripPlan?
    private(set) var recent: [PlanPlace]
    private(set) var recentProblem: String?
    private let history: RecentPlaces?
    /// Home, Work and the places the rider named.
    private(set) var saved: [SavedPlace]
    private(set) var savedProblem: String?
    private let places: SavedPlaceStore?
    /// Recent places that aren't already in the saved list.
    var otherRecent: [PlanPlace] { recent.filter { place in !saved.contains { $0.spot == place.spot } } }
    private(set) var destination: PlanPlace?
    private(set) var origin: PlanPlace?
    var selected: String?
    /// When the trip is for. Set it with `schedule(_:)`.
    private(set) var when = TripWhen.now
    /// A ride mode being compared. It never changes the board.
    private(set) var preview: Int?
    private(set) var promise: TripPromise?
    /// When the Plan tab asked for a ride to start. A start takes a few seconds at most.
    @ObservationIgnored private var expected: Date?
    /// The session's recording ride, as `follow` last saw it.
    @ObservationIgnored private var recording: UUID?
    /// The plan's own plain ride is recording, so the plan holds still under the riding view: no replan, and its
    /// card stays selected.
    private var riding: Bool { promise?.ride != nil && promise?.ride == recording }
    private(set) var checks: [TripCheck]
    /// A copy of the board's state, so drawing the screen doesn't rebuild the range model.
    private(set) var rider = PlanRider()
    /// A search result being looked up.
    private(set) var resolving = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lookup: Task<Void, Never>?
    /// Apple transit requests still out. Each answer is kept only for the places it was asked for.
    @ObservationIgnored private var appleAsking = 0
    @ObservationIgnored private let planner: TripPlanner
    @ObservationIgnored private let defaults: UserDefaults

    init(planner: TripPlanner = TripPlanner(), defaults: UserDefaults = .standard,
         legacyFile: URL? = nil, locator: PlanLocator = PlanLocator(), history: RecentPlaces? = nil,
         places: SavedPlaceStore? = nil) {
        self.locator = locator
        locationAllowed = locator.allowed
        canChooseLocation = locator.canChoose
        if let legacyFile = legacyFile ?? (defaults === UserDefaults.standard ? LegacyTransitHistory.file : nil) {
            LegacyTransitHistory.cleanUp(legacyFile, defaults: defaults)
        }
        self.planner = planner
        self.defaults = defaults
        let history = history ?? (defaults === UserDefaults.standard ? .local : nil)
        self.history = history
        let places = places ?? (defaults === UserDefaults.standard ? .local : nil)
        self.places = places
        do { saved = try places?.read() ?? [] }
        catch {
            saved = []
            savedProblem = Self.savedUnread
        }
        do { recent = try history?.read() ?? [] }
        catch {
            recent = []
            recentProblem = "Couldn’t read recent places. Unlock your iPhone and try again."
        }
        checks = TripCheckStore.all(in: defaults)
        promise = Self.read(TripPromise.self, "plan.promise", defaults)
        locator.finished = { [weak self] in self?.locationChanged() }
        nearby = defaults === UserDefaults.standard ? RegionPack.lastLocation : nil
        updateRegion()
    }

    var option: TripOption? { plan?.options.first { $0.id == selected } ?? plan?.options.first }
    /// Where live times come from, for trip guidance.
    var liveSource: any LiveSource { planner.live }
    /// The planner's clock, for trip guidance and departure times.
    var clock: @Sendable () -> Date { planner.now }
    /// The clock to read one way's departures by: now, or when that way sets off if that is later.
    func clock(for option: TripOption) -> @Sendable () -> Date {
        guard let plan, plan.when != .now, let start = option.start else { return planner.now }
        return { [now = planner.now] in max(now(), start) }
    }
    /// The moment the option's live times are read at, as the plan timed them.
    func seen(for option: TripOption) -> @Sendable () -> Date {
        guard let plan, plan.when != .now, let start = option.start else { return planner.now }
        return { [now = planner.now] in TripWhen.seen(max(now(), start), now: now()) }
    }

    /// Plans the same trip for another time. The old plan goes at once, so its times never sit under the new choice.
    func schedule(_ when: TripWhen) {
        guard when != self.when else { return }
        self.when = when
        if origin != nil, destination != nil { replace(origin, destination) }
    }
    /// Apple's transit arrival, under the Plan's own limits: at most once per 2 minutes for the same places, and nothing
    /// while Apple throttles. For a guided trip's pre-boarding comparison.
    var appleCheck: AppleTransitCheck { planner.appleCheck }

    /// Loads the timetable, and a newer one when it is due or was activated elsewhere (`ScheduleStatus.updates`).
    /// A plan already showing is made again on the new timetable.
    func load() async {
        guard let region else { return }
        var changed = data != nil && dataUpdates != TimetableStore.activations
        await loadData(region, replacing: changed)
        guard !Task.isCancelled, region.id == self.region?.id else { return }
        if await planner.timetables(region) {
            guard !Task.isCancelled, region.id == self.region?.id else { return }
            await loadData(region, replacing: true)
            changed = true
        }
        if changed, plan != nil, phase == .ready, region.id == self.region?.id { replan(rider) }
    }

    private func loadData(_ pack: RegionPack, replacing: Bool = false) async {
        guard data == nil || replacing || dataUpdates != TimetableStore.activations else { return }
        while region?.id == pack.id, !Task.isCancelled {
            let generation = TimetableStore.activations
            if loading?.generation != generation {
                loading = (generation, Task { [planner] in await planner.loadPack(pack) })
            }
            guard let request = loading else { return }
            let result = await request.task.value
            guard region?.id == pack.id, !Task.isCancelled else { return }
            guard request.generation == TimetableStore.activations else {
                if data != nil, dataUpdates == TimetableStore.activations { return }
                continue
            }
            if loading?.task == request.task { loading = nil }
            data = result
            dataUpdates = request.generation
            return
        }
    }

    /// Looks up a search result, then plans to or from it. `done` gets nil when a place was found, otherwise
    /// what went wrong. Cancelling the search drops the answer, so nothing locates or plans afterwards.
    func choose(asStart: Bool, find: @escaping @MainActor () async throws -> PlanPlace?, done: @escaping @MainActor (String?) -> Void) {
        cancelSearch()
        resolving = true
        lookup = Task {
            let place: PlanPlace?, problem: String?
            do {
                place = try await find()
                problem = place == nil ? "No results." : nil
            } catch {
                place = nil
                problem = (error as? MKError)?.code == .placemarkNotFound ? "No results." : PlanFailure(error).message
            }
            guard !Task.isCancelled else { return }
            lookup = nil
            resolving = false
            done(problem)
            guard let place else { return }
            pick(place, asStart: asStart)
        }
    }

    /// Only places the rider chose. Never keep a GPS fix in history.
    func pick(_ place: PlanPlace, asStart: Bool) {
        if !place.isHere {
            do {
                if recentProblem != nil, let history { recent = try history.read() }
                recent = [place] + recent.filter { $0.spot != place.spot }.prefix(7)
                try history?.save(recent)
                recentProblem = nil
            } catch { recentProblem = "Couldn’t save recent places on this iPhone." }
        }
        if asStart { start(from: place) } else { go(to: place) }
    }

    func clearRecent() {
        do {
            try history?.clear()
            recent = []
            recentProblem = nil
            updateRegion()
        } catch { recentProblem = "Couldn’t clear recent places. Try again." }
    }

    private static let savedUnread = "Couldn’t read saved places. Unlock your iPhone and try again."

    /// Plans to or from a saved place. It has its own list, so it doesn't fill the recent one.
    func use(_ place: SavedPlace, asStart: Bool) {
        if asStart { start(from: place.place) } else { go(to: place.place) }
    }

    /// A trip already on screen follows a place that moved or was renamed, so "Home" never leads to the old address.
    func save(_ place: SavedPlace) throws {
        let old = saved.first { $0.id == place.id }?.place
        try changeSaved { $0.saving(place) }
        // While the planned ride records, the plan holds still. It has the place as it was at the start.
        guard let old, old != place.place, !riding, origin == old || destination == old else { return }
        // Still without a start, the trip looks for one again.
        if origin == nil { return go(to: place.place) }
        replace(origin == old ? place.place : origin, destination == old ? place.place : destination)
    }

    func removeSaved(_ id: SavedPlace.ID) throws { try changeSaved { places in places.filter { $0.id != id } } }

    func importSaved(_ imported: [SavedPlace]) throws { try changeSaved { $0.adding(imported) } }

    /// Every change starts from the file, so one that couldn't be read at launch is never written over.
    private func changeSaved(_ change: ([SavedPlace]) -> [SavedPlace]) throws {
        let next = change(try places?.read() ?? saved)
        try places?.save(next)
        saved = next
        savedProblem = nil
        updateRegion()
    }

    func clearSaved() {
        do {
            try places?.clear()
            saved = []
            savedProblem = nil
            updateRegion()
        } catch { savedProblem = "Couldn’t delete saved places. Try again." }
    }

    func cancelSearch() {
        lookup?.cancel()
        lookup = nil
        resolving = false
    }

    func go(to place: PlanPlace) {
        let needsLocation = origin == nil && !place.isHere && (locationAllowed || (phase == .locating && locatingStart))
        replace(origin, place)
        if needsLocation { useMyLocation() }
    }

    func start(from place: PlanPlace) {
        let needsLocation = phase == .locating && !locatingStart && !place.isHere
        #if DEBUG
        // The earlier-location screenshot supplies its initial fix without Core Location.
        if place.isHere, ProcessInfo.processInfo.arguments.contains("-plan-earlier") { lastFix = planner.now() }
        #endif
        replace(place, destination)
        if needsLocation { useMyLocation(asStart: false) }
    }

    func swap() {
        if phase == .locating {
            let wasStart = locatingStart
            let earlier = earlierHere ?? (wasStart ? origin : destination)
            replace(wasStart ? destination : nil, wasStart ? nil : origin)
            earlierHere = earlier
            locatingStart = !wasStart
            locate()
        } else { replace(destination, origin) }
    }

    private func replace(_ from: PlanPlace?, _ to: PlanPlace?, newFix: Bool = false) {
        if !newFix { cancelSearch() }
        stopWork()
        interrupted = nil
        usingEarlierLocation = false
        let fresh = newFix || isRecent
        let renewStart = from?.isHere == true && !fresh
        let renewEnd = to?.isHere == true && !fresh
        earlierHere = renewStart ? from : renewEnd ? to : nil
        origin = renewStart ? nil : from
        destination = renewEnd ? nil : to
        updateRegion()
        plan = nil
        selected = nil
        preview = nil
        if renewStart || renewEnd {
            locatingStart = renewStart
            locate()
        } else if from != nil && to != nil { planEndpoints() } else { phase = .empty }
    }

    func useMyLocation(asStart: Bool = true) {
        if (asStart ? origin : destination)?.isHere != true {
            let other = asStart ? destination : origin
            let fixed = other?.isHere == true ? nil : other
            replace(asStart ? nil : fixed, asStart ? fixed : nil)
        } else {
            cancelSearch()
            stopWork()
            interrupted = nil
        }
        locatingStart = asStart
        locate()
    }

    /// The view plans when the phase becomes `.planning`, so when it already is, plan here.
    private func planEndpoints() {
        if phase == .planning { replan(rider) } else { phase = .planning }
    }

    /// Drops a plan or location fix in progress, so an older answer can't land under new endpoints.
    private func stopWork() {
        task?.cancel()
        task = nil
        pendingHere = nil
        locator.stop()
    }

    func clear() {
        when = .now
        replace(nil, nil)
    }

    func close() {
        cancelSearch()
        if phase == .locating || phase == .planning {
            interrupted = pendingHere == nil ? phase : .locating
            phase = plan == nil ? .empty : .ready
        }
        stopWork()
    }

    private func locate() {
        phase = .locating
        locator.find()
    }

    private var fixTime: Date {
        planner.now().addingTimeInterval(min(0, locator.fixDate?.timeIntervalSinceNow ?? 0))
    }

    private func locationChanged() {
        // An authorized map-centering request is optional and never interrupts editing.
        if phase == .empty, case .found(let spot) = locator.state {
            nearby = spot
            updateRegion()
            return
        }
        guard phase == .locating else { return }
        switch locator.state {
        case .found(let spot):
            nearby = spot
            locationAllowed = locator.allowed
            canChooseLocation = locator.canChoose
            let here = PlanPlace(name: "My location", spot: spot, isHere: true)
            let other = locatingStart ? destination : origin
            let fixed = other?.isHere == true ? nil : other
            if plan != nil, (locatingStart ? origin : destination)?.isHere == true {
                pendingHere = here
                phase = .planning
            } else {
                lastFix = fixTime
                replace(locatingStart ? here : fixed, locatingStart ? fixed : here, newFix: true)
            }
        case .denied, .approximate, .failed:
            locationAllowed = locator.allowed
            canChooseLocation = locator.canChoose
            if plan != nil {
                usingEarlierLocation = true
                lastFix = nil
                phase = .ready
            } else if let earlierHere {
                replace(locatingStart ? earlierHere : origin, locatingStart ? destination : earlierHere, newFix: true)
                usingEarlierLocation = true
            } else {
                phase = .needsStart(locator.state == .approximate
                    ? "Precise Location is off. Turn it on in Settings or choose a place."
                    : "Can’t find your location. Try again or choose a place.")
            }
        case .idle, .finding: break
        }
    }

    func replan(_ rider: PlanRider) {
        adopt(rider)
        guard let oldStart = self.origin, let oldEnd = self.destination, phase == .planning || phase == .ready else { return }
        let origin = locatingStart ? pendingHere ?? oldStart : oldStart
        let destination = locatingStart ? oldEnd : pendingHere ?? oldEnd
        guard origin.spot.miles(to: destination.spot) > 0.05 else { routeFailed("You’re already there."); return }
        task?.cancel()
        if plan == nil { phase = .planning }
        task = Task { [planner] in
            let next = RegionPack.covering(origin.spot, to: destination.spot)
            let resources: PlanData
            if let next, next.id != region?.id {
                resources = await planner.loadPack(next)
            } else if let next {
                await loadData(next)
                resources = data ?? .outside
            } else { resources = .outside }
            guard !Task.isCancelled, isCurrent(oldStart, oldEnd) else { return }
            do {
                var result = try await planner.plan(from: origin.spot, to: destination.spot, rider: rider, mode: preview, data: resources,
                                                    at: planner.now(), when: when)
                guard !Task.isCancelled, isCurrent(oldStart, oldEnd) else { return }
                if pendingHere != nil {
                    let lostSkate = result.skating?.allowed != false && plan?.options.contains { $0.kind == .skate } == true
                        && !result.options.contains { $0.kind == .skate } && result.skateFailure != .noRoute
                    guard !lostSkate, result.options.contains(where: { $0.kind != .apple && $0.running }) else {
                        routeFailed(PlanFailure.noRoute.message)
                        return
                    }
                    self.origin = origin
                    self.destination = destination
                    lastFix = fixTime
                    pendingHere = nil
                    usingEarlierLocation = false
                    updateRegion()
                    if next != nil { data = resources }
                }
                // Apple's last time stays until a new one arrives, for the same places and only within its life, so an
                // old or moved answer is never shown or compared.
                if let plan, plan.when == result.when, plan.apple.minutes != nil, plan.applePlaces == [origin.spot, destination.spot], let asked = plan.appleAsked,
                   planner.now().timeIntervalSince(asked) < Self.planLife {
                    (result.apple, result.appleAsked, result.applePlaces, result.appleAgainst) = (plan.apple, asked, plan.applePlaces, plan.appleAgainst)
                }
                // The battery or preview may have changed while routes loaded.
                result.update(self.rider, mode: preview, live: result.live, at: planner.now())
                show(result)
                phase = .ready
                checkApple()
            } catch {
                guard !Task.isCancelled, isCurrent(oldStart, oldEnd) else { return }
                routeFailed(PlanFailure(error).message)
            }
        }
    }

    private func routeFailed(_ message: String) {
        if plan != nil {
            if pendingHere != nil {
                pendingHere = nil
                lastFix = nil
                usingEarlierLocation = true
            }
            phase = .ready
        } else { phase = .failed(message) }
    }

    /// A plan is published only for the endpoints it was started with.
    private func isCurrent(_ origin: PlanPlace, _ destination: PlanPlace) -> Bool {
        self.origin == origin && self.destination == destination
    }

    private func show(_ new: TripPlan) {
        if riding, let id = promise?.option, new.options.contains(where: { $0.id == id }) {
            plan = new
            selected = id
            return
        }
        // Follow the best option until the rider picks one.
        let following = selected == nil || selected == plan?.best
        // A picked skate route stays on the same streets when a new plan, perhaps from a few steps on, swaps which
        // one Coastal prefers.
        let picked = following ? nil : option.flatMap { $0.kind == .skate ? $0.followRoutes[0] : nil }
        plan = new
        if let picked, let same = FrozenRoute.closest(to: picked, among: new.options.filter { $0.kind == .skate }, by: { $0.followRoutes[0] }) {
            selected = same.id
        } else if following || !new.options.contains(where: { $0.id == selected }) { selected = new.best ?? new.options.first?.id }
    }

    /// New battery level, reserve or mode.
    func update(_ rider: PlanRider) {
        guard rider != self.rider else { return }
        let changed = rider.undated != self.rider.undated
        adopt(rider)
        if changed { recalculate() }
    }

    private func adopt(_ rider: PlanRider) {
        self.rider = rider
        // A board with fewer modes than the one being compared, or a board now in the compared mode.
        if let preview, rider.modes?.contains(preview) == false || rider.mode == preview { self.preview = nil }
    }

    func preview(_ mode: Int) {
        preview = mode == rider.mode ? nil : mode
        recalculate()
    }

    private func recalculate() {
        guard var next = plan else { return }
        next.update(rider, mode: preview, live: next.live, at: planner.now())
        show(next)
        checkApple()
    }

    /// The app came to the front or Plan appeared again: live times now, whatever the refresh timer says (S23), and
    /// Apple's time when its 2 minutes are up.
    func reappeared() async {
        if recentProblem != nil, let history {
            do {
                recent = try history.read()
                recentProblem = nil
                updateRegion()
            } catch { recentProblem = "Couldn’t read recent places. Unlock your iPhone and try again." }
        }
        if savedProblem != nil, let places {
            do {
                saved = try places.read()
                savedProblem = nil
                updateRegion()
            } catch { savedProblem = Self.savedUnread }
        }
        if defaults === UserDefaults.standard {
            nearby = RegionPack.lastLocation
            updateRegion()
        }
        let wasAllowed = locationAllowed
        locationAllowed = locator.allowed
        canChooseLocation = locator.canChoose
        let granted = !wasAllowed && locationAllowed
        let resume = interrupted
        interrupted = nil
        if resume == .locating { locate(); return }
        if resume == .planning { phase = .planning; return }
        if granted {
            if case .needsStart = phase { retry(); return }
            if usingEarlierLocation { retry(); return }
            if phase == .empty, origin == nil, destination?.isHere == false { useMyLocation(); return }
        }
        if phase == .empty, nearby == nil, origin == nil, destination == nil, locationAllowed {
            locator.find()
        }
        // A plan with rides asks Apple after its times refresh. One without asks now.
        if plan?.rides.isEmpty == false { await refreshTimes() } else { checkApple() }
    }

    /// Asks Apple for its transit time from the plan's leave time, for the pair beside Coastal's transit. Called after
    /// each plan and re-time, at Start and on returning to the app. Never awaited: the plan shows first, and an answer
    /// for other places is dropped. Skipped within 2 minutes of the last ask for the same places, and while Apple
    /// throttles.
    func checkApple() {
        guard let plan, plan.options.contains(where: { $0.kind == .apple }), let origin, let destination else { return }
        let leaving = plan.updated, check = planner.appleCheck, now = planner.now()
        appleAsking += 1
        Task {
            let answer = await check.arrival(from: origin.spot, to: destination.spot, leaving: leaving, now: now)
            appleAsking -= 1
            guard isCurrent(origin, destination), var next = self.plan else {
                // Dropped for places no longer shown. With nothing else out, the row shown stops checking.
                if appleAsking == 0, var shown = self.plan, shown.apple == .checking {
                    shown.apple = .failed
                    shown.update(rider, mode: preview, live: shown.live, at: shown.timed)
                    show(shown)
                }
                return
            }
            switch answer {
            case .arrives(let arrival):
                next.apple = .known(minutes: max(0, arrival.timeIntervalSince(leaving) / 60))
                next.appleAsked = leaving
                next.applePlaces = [origin.spot, destination.spot]
                // The Coastal way and runs on screen now are what this answer is compared with.
                next.appleAgainst = next.pair.flatMap { pair in next.options.first { $0.id == pair.coast } }.map(TransitPair.Against.init)
            // A failure keeps a time already shown for these places. With none, the row is Maps without minutes.
            case .failed where next.apple == .checking: next.apple = .failed
            // Nothing will answer: the 2 minutes aren't up from another plan's ask, or Apple is throttling.
            case .skipped where next.apple == .checking && appleAsking == 0: next.apple = .failed
            case .failed, .skipped: return
            }
            next.update(rider, mode: preview, live: next.live, at: next.timed)
            show(next)
        }
    }

    /// How long a plan stands before it is planned again, Apple's time with it.
    nonisolated static let planLife: TimeInterval = 600

    /// Failed live refreshes in a row, for backoff.
    private(set) var refreshFailures = 0
    /// The source sets the cadence. Failures double the wait up to five minutes.
    var refreshDelay: Double { planner.live.refreshDelay(failures: refreshFailures) }

    /// Called while a plan is on screen, every `refreshDelay` seconds. A plan with no train or bus fetches nothing.
    func refreshTimes() async {
        guard phase == .ready, let current = plan else { return }
        if planner.now().timeIntervalSince(current.created) > Self.planLife, !riding, !usingEarlierLocation, !resolving { refresh(); return }
        guard !current.rides.isEmpty else { return }
        // Nothing live says anything about a trip that far off.
        guard current.isNear(at: planner.now()) else {
            if current.apple.minutes == nil { checkApple() }
            return
        }
        let live = await planner.live.update(current.live, for: current.rides, at: planner.now())
        guard !Task.isCancelled, phase == .ready, var next = plan, next.created == current.created else { return }
        refreshFailures = live.isNewer(than: current.live) ? 0 : refreshFailures + 1
        next.update(rider, mode: preview, live: live, at: planner.now())
        show(next)
        checkApple()
    }

    /// Plans again, from the rider's new position when the trip starts there. Keeps the old plan on screen meanwhile.
    func refresh() {
        guard destination != nil, phase == .ready else { return }
        if origin?.isHere == true || destination?.isHere == true {
            useMyLocation(asStart: origin?.isHere == true)
        } else { phase = .planning }
    }

    // MARK: Promises and results

    /// The Plan tab's record button. Only a ride that starts soon after it gets a promise, so a Dashboard or
    /// Watch start while a plan is open isn't mistaken for this trip.
    func expectRide() { expected = .now }

    /// `PromiseKeeper` calls this at launch and whenever the rides or the guided trip change. `board` is nil for the
    /// demo, whose rides never become checks. `guiding` holds a guided trip's promise while the guide is open or the
    /// trip waits to resume. Settling comes first, and a new ride never replaces a promise still pending.
    func follow(_ active: Ride?, rides: [Ride], board: String?, guiding: Bool) {
        recording = active?.id
        settle(active: active, rides: rides, guiding: guiding)
        if let active, active.tripID == nil, promise == nil, let expected, Date.now.timeIntervalSince(expected) < 30 {
            self.expected = nil
            began(active, board: board)
        }
    }

    /// The board a ride's checks are kept for. Nil for the demo.
    static func checkBoard(_ session: BoardSession) -> String? { session.demo ? nil : session.savedID?.uuidString }

    private func began(_ ride: Ride, board: String?) {
        guard let option, option.kind == .skate, let battery = option.battery, option.skateMiles > 0.3, battery.mode == ride.mode
        else { keep(nil); return }
        var promise = TripPromise(start: ride.start, miles: option.skateMiles, mode: battery.mode, usage: battery.usage,
                                  minutes: option.skateMinutes)
        promise.option = option.id
        promise.ride = ride.id
        promise.board = board
        promise.legs = option.predictions(scale: rider.pace.scale, setup: rider.setup)
        keep(promise)
    }

    /// The planned weather of the ride this plan promised, so the saved ride teaches the range model its cold. The
    /// session keeps the first temperature only.
    func temperature(of ride: Ride) -> Double? {
        guard let promise, promise.ride == ride.id else { return nil }
        return plan?.options.first { $0.id == promise.option }?.conditions.celsius
    }

    /// Call when a guided trip starts. Its skate legs are compared together once it arrives. `started` is the option
    /// as it was at Start, when a new plan may have moved the selection since.
    func guided(_ trip: UUID, board: String?, started: TripOption? = nil) {
        // An arrived trip is compared once its ride saves. A second Start never drops that comparison: the new trip
        // goes without one.
        if let pending = promise, pending.arrived, let other = pending.trip, other != trip { return }
        guard let option = started ?? option, let battery = option.battery, option.skateMiles > 0.3 else { keep(nil); return }
        var promise = TripPromise(start: planner.now(), miles: option.skateMiles, mode: battery.mode, usage: battery.usage,
                                  minutes: option.skateMinutes)
        promise.option = option.id
        promise.trip = trip
        promise.board = board
        promise.legs = option.predictions(scale: rider.pace.scale, setup: rider.setup)
        keep(promise)
    }

    /// Call when a guided trip's ride starts on skate leg `leg` of `option`, counting skate legs from 0. That ride
    /// alone is compared with that leg's time. A ride on another way than the promised one means the rider switched,
    /// so no leg's time applies any more.
    func bind(ride: UUID, option: String, leg: Int, baseline: TripPromise.Baseline) {
        guard var promise, promise.trip != nil, promise.legs != nil else { return }
        if promise.option == option {
            promise.bind(ride: ride, leg: leg, baseline: baseline)
        } else {
            forget(&promise)
        }
        keep(promise)
    }

    /// The rider took another way mid-trip. Its miles and battery aren't the ride's any more, so the trip is compared
    /// with nothing: no battery check and no leg times.
    func switched(trip: UUID) {
        guard var promise, promise.trip == trip else { return }
        forget(&promise)
        keep(promise)
    }

    private func forget(_ promise: inout TripPromise) {
        promise.legs = nil
        promise.rebase = nil
        promise.bound = nil
        promise.board = nil
    }

    /// Call when the guide closes. An ended trip may be partial, so it isn't compared.
    func guideClosed(arrived: Bool) {
        guard var promise, promise.trip != nil else { return }
        guard arrived else { keep(nil); return }
        promise.arrived = true
        keep(promise)
    }

    /// Compares the promise with its saved rides once nothing of it is still recording, then drops it. A promise
    /// whose ride never saved, from an older build, or for a trip that never arrived is dropped unchecked.
    private func settle(active: Ride?, rides: [Ride], guiding: Bool) {
        guard let promise else { return }
        let finished: [Ride]
        if let id = promise.ride {
            guard active?.id != id else { return }
            finished = rides.filter { $0.id == id }
        } else if let trip = promise.trip {
            guard !guiding, active?.tripID != trip else { return }
            // A stretch cut short when Coastal was killed says nothing true about the plan: the rest is still compared.
            finished = promise.arrived ? rides.filter { $0.tripID == trip && !$0.interrupted } : []
        } else { finished = [] }
        if let board = promise.board, let check = promise.check(finished) {
            checks = TripCheckStore.add(check, board: board, in: defaults)
        }
        if let board = promise.board {
            let legs = promise.timing(finished)
            if !legs.isEmpty { write(Array((timing(for: board) + legs).suffix(Self.keptTiming)), Self.timingKey(board)) }
        }
        keep(nil)
    }

    private func keep(_ promise: TripPromise?) {
        self.promise = promise
        if let promise { write(promise, "plan.promise") } else { defaults.removeObject(forKey: "plan.promise") }
    }

    /// The arrival while riding the planned ride, or a guided trip's skate leg, from the charge it has used so far.
    /// Nil for any other ride, and once a mode change or gap means the plan's rate no longer applies.
    func progress(_ ride: Ride) -> Arrival? {
        guard let promise, promise.ride == ride.id || promise.bound?[ride.id] != nil else { return nil }
        return promise.arrival(ride, reserve: rider.reserve)
    }

    /// The one arrival every card shows. While a ride records, only the planned option has one, and it is the
    /// riding figure, never the whole trip charged again from the current level.
    func arrival(_ option: TripOption, riding ride: Ride?) -> Arrival? {
        guard let ride else { return option.battery?.oneWay }
        return promise?.option == option.id ? progress(ride) : nil
    }

    /// This board's checks, oldest first. The demo and checks saved before boards were kept have none.
    func checks(for board: String?) -> [TripCheck] { TripCheckStore.checks(for: board, among: checks) }

    /// This board's timed skate legs, oldest first. The demo has none.
    func timing(for board: String?) -> [TimingCheck] {
        board.flatMap { Self.read([TimingCheck].self, Self.timingKey($0), defaults) } ?? []
    }
    static let keptTiming = 30
    private static func timingKey(_ board: String) -> String { "plan.timing." + board }

    private static func read<T: Decodable>(_ type: T.Type, _ key: String, _ defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    private func write<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    func retry() {
        if usingEarlierLocation {
            stopWork()
            earlierHere = locatingStart ? origin : destination
            locate()
        } else if case .needsStart = phase {
            stopWork()
            locate()
        }
        else if origin != nil, destination != nil { phase = .planning }
    }

    // The last battery reading, kept so a plan works before the board connects.
    func savedCharge(_ board: String?) -> ChargeReading? {
        guard let board, let data = defaults.data(forKey: "plan.charge." + board) else { return nil }
        return try? JSONDecoder().decode(ChargeReading.self, from: data)
    }
    func save(_ charge: ChargeReading, board: String?) {
        guard let board, let data = try? JSONEncoder().encode(charge) else { return }
        defaults.set(data, forKey: "plan.charge." + board)
    }
}

extension BoardSession {
    /// Forget board also removes what Plan learned about the board, and a board that moves to a new controller takes it
    /// along. CoastalApp wires both to the plan it shows.
    func forgetsPlanLearning(in plan: PlanModel) {
        onForget = { [weak plan] board in plan?.forget(board: board) }
        onTransfer = { [weak plan] old, new in plan?.moveLearning(from: old, to: new) }
    }
}

extension PlanModel {
    /// The same board under another address: its pace, checks and open promise follow, and nothing stays under the old
    /// one. `TripCheckStore` has moved the checks already. The charge goes, as the new controller reports its own.
    func moveLearning(from old: String, to new: String) {
        guard old != new else { return }
        checks = TripCheckStore.all(in: defaults)
        let legs = timing(for: old) + timing(for: new)
        if !legs.isEmpty { write(Array(legs.suffix(Self.keptTiming)), Self.timingKey(new)) }
        defaults.removeObject(forKey: Self.timingKey(old))
        defaults.removeObject(forKey: "plan.charge." + old)
        if var promise, promise.board == old {
            promise.board = new
            keep(promise)
        }
    }

    /// Forget board in Garage: everything Plan learned about the board goes, from memory and storage. Its trip checks (the range band), its timed skate legs (the pace) and its saved charge. A planned trip
    /// still open for it can no longer teach it. Other boards keep theirs.
    func forget(board: String) {
        checks = TripCheckStore.forget(board, in: defaults)
        defaults.removeObject(forKey: Self.timingKey(board))
        defaults.removeObject(forKey: "plan.charge." + board)
        if var promise, promise.board == board {
            forget(&promise)
            keep(promise)
        }
    }
}

extension PlanRider {
    /// Reads the session’s public state. Nothing here changes the board.
    @MainActor
    init(_ session: BoardSession, saved: ChargeReading?, timing: [TimingCheck] = []) {
        let board = session.board
        let live = board.byte(.battery).flatMap { percent in board.dates[.battery].map { ChargeReading(percent: percent, date: $0) } }
        let ridden = session.lastRide.map { ChargeReading(percent: $0.remaining, date: $0.end) }
        // The dashboard's offline figure. Kept by the session, so it's current even if Plan never opened.
        let stored = session.demo ? nil : session.lastReading.flatMap { reading in
            reading.board == session.savedID ? ChargeReading(percent: reading.battery, date: reading.date) : nil
        }
        charge = ChargeReading.latest([live, saved, stored, ridden], at: .now)
        reserve = session.prefs.reserve
        mode = session.lastMode
        modes = session.modeSlots
        // Carries this board's trip checks as misses, so Plan and Board show one band.
        energy = session.rangeModel
        setup = session.prefs.setup
        pace = SkatePace(history: session.prefs.rides, source: session.rangeSource, setup: session.prefs.setup, timing: timing)
    }
}

/// The trip session tells the plan about its guided trip, whichever tab is showing.
extension PlanModel: TripPromising {
    func bind(ride: UUID, option: String, leg: Int, trip: UUID, baseline: TripPromise.Baseline) {
        guard promise?.trip == trip else { return }
        bind(ride: ride, option: option, leg: leg, baseline: baseline)
    }

    func closed(trip: UUID, arrived: Bool) {
        guard promise?.trip == trip else { return }
        guideClosed(arrived: arrived)
    }

    /// Coastal took a new route mid-trip (S22). The check stays, noted, and a skate leg is compared with its new way.
    func rerouted(trip: UUID, skating: (leg: Int, way: LegReroute)?) {
        guard var promise, promise.trip == trip else { return }
        promise.rerouted = true
        if let skating { promise.reroute(leg: skating.leg, skating.way) }
        keep(promise)
    }

    func rebased(trip: UUID, _ rebase: TripPromise.Rebase) {
        guard var promise, promise.trip == trip, promise.legs != nil else { return }
        promise.rebase = rebase
        keep(promise)
    }

    func arrival(riding ride: Ride) -> Arrival? { progress(ride) }
}
