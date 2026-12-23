import MapKit

/// Local resources travel together. Both ends must be covered to use a pack for directions.
struct RegionPack: Sendable, Identifiable {
    struct Skating: Sendable {
        let allowed: Bool
        let notice: String
        /// The notice in a few words, for text so large that the whole of it would fill the screen.
        let headline: String
    }
    let skating: Skating
    let id: String
    let name: String
    let latitude: ClosedRange<Double>
    let longitude: ClosedRange<Double>
    let timeZone: TimeZone
    let transitParts: [TransitPart: String]
    let streets: String?
    let elevation: String?
    let bridges: [StreetBridge]
    let live: (any LiveSource)?
    let legend: String
    let agency: String
    let liveCredit: String?
    let updates: URL?
    let cache: String
    var store: TimetableStore { Self.stores[id]! }

    private static let stores = Dictionary(uniqueKeysWithValues: all.map { pack in
        var environment = TimetableStore.Environment.live
        environment.directory = URL.applicationSupportDirectory.appending(path: pack.cache, directoryHint: .isDirectory)
        environment.bundled = {
            pack.transitParts.compactMapValues { name in
                Bundle.main.url(forResource: name, withExtension: "ctt.z", subdirectory: "Timetable")
                    ?? Bundle.main.url(forResource: name, withExtension: "ctt.z")
            }
        }
        return (pack.id, TimetableStore(environment: environment, calendar: pack.calendar, parts: Array(pack.transitParts.keys)))
    })

    var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = timeZone
        return result
    }

    func searchRegion(near spot: Spot) -> MKCoordinateRegion {
        MKCoordinateRegion(center: spot.coordinate, span: .init(latitudeDelta: latitude.upperBound - latitude.lowerBound,
                                                               longitudeDelta: longitude.upperBound - longitude.lowerBound))
    }

    private func contains(_ spot: Spot) -> Bool { latitude.contains(spot.lat) && longitude.contains(spot.lon) }

    static func covering(_ spot: Spot, to end: Spot? = nil) -> RegionPack? {
        all.first { pack in pack.contains(spot) && (end.map(pack.contains) ?? true) }
    }

    /// The zone transit and plan times are told in at `spot`. Outside every pack, the phone's own.
    static func zone(at spot: Spot) -> TimeZone { covering(spot)?.timeZone ?? .current }

    /// A resumed guide may now be far from the phone's last search or location.
    static func transit(for rides: [TransitRide]) -> RegionPack? {
        for ride in rides {
            if let pack = covering(ride.from.spot) ?? covering(ride.to.spot) { return pack }
        }
        return nil
    }

    static let all = [bundled, sanFrancisco]
    private static let sanFrancisco: RegionPack = {
        let surface = Bundle.main.url(forResource: "sf-bus", withExtension: "ctt.z") != nil
        return RegionPack(
            skating: Skating(allowed: true, notice: "California restricts electric skateboards. We can't check your board or this route.",
                             headline: "California restricts electric skateboards. You decide."),
            id: "sf", name: "San Francisco", latitude: 37.33...38.04, longitude: -122.56 ... -121.74,
            timeZone: TimeZone(identifier: "America/Los_Angeles")!,
            transitParts: surface ? [.subway: "sf-subway", .bus: "sf-bus"] : [.subway: "sf-subway"],
            streets: nil, elevation: nil, bridges: [],
            live: RelayTransit.configured.map { BARTTransit(relay: RelayTransit(base: $0)) },
            legend: surface ? "Schedules from BART and Muni." : "Transit covers BART only. Schedules from Bay Area Rapid Transit.",
            agency: surface ? "BART and Muni" : "BART", liveCredit: "Live times from BART, via Coastal. May lag.",
            updates: TimetableStore.configured?.appending(path: "sf"), cache: "Timetable-sf")
    }()

    static let bundled = RegionPack(
        skating: Skating(allowed: true, notice: "Skating directions are for information only. New York City says electric skateboards aren't legal to ride here. Whether you ride is your decision.",
                         headline: "Not legal to ride here, says New York City. You decide."),
        id: "nyc", name: "New York", latitude: 40.49...40.92, longitude: -74.26 ... -73.69,
        timeZone: TimeZone(identifier: "America/New_York")!, transitParts: [.bus: "bus", .subway: "subway"],
        streets: "PlanStreets", elevation: "PlanElevation", bridges: riverCrossings,
        live: RelayTransit.configured.map { RelayTransit(base: $0) },
        legend: "Street data from NYC DOT and USGS. Subway and bus times from the MTA.",
        agency: "MTA",
        liveCredit: "Subway and bus times from the MTA, via Coastal. May lag.",
        updates: TimetableStore.configured, cache: "Timetable")

    /// Deck height is the published clearance. Ground data shows the water under the East River and Newtown Creek
    /// spans, and reach is half the total length: Brooklyn, Manhattan, Williamsburg, Queensboro, Pulaski, Kosciuszko.
    /// The George Washington's deck runs level from bluff to bluff along `level`, its ends 1 km either side of
    /// midspan. Only the stretch of route that stays on that line is on the deck: the Hudson River Greenway
    /// passes under it at the water's edge. The line is the centre of the bridge's roadways in the bundled NYC data
    /// (PlanStreets.json `busy`, NYC DOT truck routes): a least-squares fit through the twelve span pieces between
    /// the Manhattan approach and the state line, which sit 7–10 m either side of it, bearing 284.7°. The NYC data
    /// stops at the state line, so the New Jersey half is the same line continued. The bike path in the same data
    /// runs 16 m north of it.
    private static let riverCrossings: [StreetBridge] = [
        (Spot(lat: 40.7064, lon: -73.9971), 39, 917, nil), (Spot(lat: 40.7037, lon: -73.9881), 41, 1045, nil),
        (Spot(lat: 40.7148, lon: -73.9759), 41, 1114, nil), (Spot(lat: 40.7557, lon: -73.9515), 40, 1135, nil),
        (Spot(lat: 40.7392, lon: -73.9525), 12, 430, nil), (Spot(lat: 40.7277, lon: -73.9291), 27, 918, nil),
        (Spot(lat: 40.8517, lon: -73.9527), 65, 1000, (Spot(lat: 40.84940, lon: -73.94121), Spot(lat: 40.85395, lon: -73.96419)))
    ]

    @MainActor static var lastLocation: Spot? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-plan-local") || args.contains("-schedule-late") { return Spot(lat: 40.73, lon: -73.95) }
        if args.contains("-plan") { return nil }
        #endif
        return StartWeather.spot(StartWeather.lastKnownFix(), at: .now)
    }
}

/// Use only the relay configured for the same region as the timetable.
struct RegionalTransit: LiveSource {
    var resolve: @Sendable ([TransitRide]) -> (any LiveSource)? = { RegionPack.transit(for: $0)?.live }
    var pollInterval: TimeInterval { RelayTransit.interval }

    func update(_ live: LiveTransit, for rides: [TransitRide], at now: Date) async -> LiveTransit {
        guard let source = resolve(rides) else { return live.scheduledOnly(at: now) }
        return await source.update(live, for: rides, at: now)
    }
}
