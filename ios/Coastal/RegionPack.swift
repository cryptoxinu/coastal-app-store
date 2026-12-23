import MapKit

/// Local resources travel together. Both ends must be covered to use a pack for directions.
struct RegionPack: Sendable, Identifiable {
    let id: String
    let name: String
    let latitude: ClosedRange<Double>
    let longitude: ClosedRange<Double>
    let timeZone: TimeZone
    let transitParts: [TransitPart: String]
    let streets: String
    let elevation: String
    let legend: String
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
        return (pack.id, TimetableStore(environment: environment, calendar: pack.calendar))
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

    static let all = [bundled]
    static let bundled = RegionPack(
        id: "nyc", name: "New York", latitude: 40.49...40.92, longitude: -74.26 ... -73.69,
        timeZone: TimeZone(identifier: "America/New_York")!, transitParts: [.bus: "bus", .subway: "subway"],
        streets: "PlanStreets", elevation: "PlanElevation",
        legend: "Street data from NYC DOT and USGS. Subway and bus times from the MTA.",
        liveCredit: "Subway and bus times from the MTA, via Coastal. May lag.",
        updates: TimetableStore.configured, cache: "Timetable")

    @MainActor static var lastLocation: Spot? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-plan-local") || args.contains("-schedule-late") { return Spot(lat: 40.73, lon: -73.95) }
        if args.contains("-plan") { return nil }
        #endif
        return StartWeather.spot(StartWeather.lastKnownFix(), at: .now)
    }
}
