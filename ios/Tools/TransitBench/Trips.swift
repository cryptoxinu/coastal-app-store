import Foundation

/// A trip a rider might really ask for, and what someone who knows the system would expect to be offered.
struct BenchTrip: Sendable {
    enum City: Sendable { case newYork, sanFrancisco }
    let name: String
    let from: Spot
    let to: Spot
    /// yyyymmdd and hours from that service day's start: 26.5 is 2:30 the next morning.
    let day: Int32
    var hour: Double
    /// At least one of these must be among the ways shown, as lines joined by "+". A line alone also matches a longer
    /// way that uses it. Empty: nothing is asked beyond the general rules.
    var wants: [String] = []
    /// Nothing runs, so showing no way is right.
    var closed = false
    var city = City.newYork
    /// Also planned with the first train of its best way running 25 minutes late.
    var late = false

    var calendar: Calendar { city == .newYork ? RegionPack.bundled.calendar : RegionPack.sanFrancisco.calendar }
    var date: Date { ServiceDay(value: day).origin(in: calendar) + hour * 3600 }
    /// The same trip, setting off at `start`.
    func leaving(_ start: Date) -> BenchTrip {
        var trip = self
        trip.hour += start.timeIntervalSince(date) / 3600
        return trip
    }
}

private let friday: Int32 = 20261218, saturday: Int32 = 20261219, sunday: Int32 = 20261220
private func at(_ lat: Double, _ lon: Double) -> Spot { Spot(lat: lat, lon: lon) }

private let bedford = at(40.7177, -73.9571), unionSquare = at(40.7359, -73.9911), bryantPark = at(40.7536, -73.9832)
private let parkSlope = at(40.6710, -73.9814), museum = at(40.7813, -73.9740), astoria = at(40.7750, -73.9120)
private let flushing = at(40.7596, -73.8303), jamaica = at(40.7020, -73.8010), fordham = at(40.8610, -73.8900)
private let harlem = at(40.8116, -73.9465), coney = at(40.5772, -73.9812), bayRidge = at(40.6340, -74.0270)
private let canarsie = at(40.6466, -73.9019), kingsPlaza = at(40.6095, -73.9206), redHook = at(40.6760, -74.0115)
private let utica = at(40.6680, -73.9320), longIsland = at(40.7447, -73.9485), greenpoint = at(40.7323, -73.9580)
private let barclays = at(40.6840, -73.9775), grandCentral = at(40.7520, -73.9770), worldTrade = at(40.7118, -74.0100)

let benchTrips: [BenchTrip] = [
    // One seat.
    BenchTrip(name: "Williamsburg to Union Sq, rush", from: bedford, to: unionSquare, day: friday, hour: 8.25, wants: ["L"], late: true),
    BenchTrip(name: "Flushing to Grand Central, rush", from: flushing, to: grandCentral, day: friday, hour: 8.1, wants: ["7"], late: true),
    BenchTrip(name: "Jamaica to World Trade, rush", from: jamaica, to: worldTrade, day: friday, hour: 7.9, wants: ["E", "J", "Z"], late: true),
    BenchTrip(name: "Astoria to Bryant Park, midday", from: astoria, to: bryantPark, day: friday, hour: 12.3, wants: ["N", "W"], late: true),
    BenchTrip(name: "Coney Island to Barclays, midday", from: coney, to: barclays, day: friday, hour: 13, wants: ["Q", "D", "N"], late: true),
    BenchTrip(name: "Canarsie to Union Sq, evening", from: canarsie, to: unionSquare, day: friday, hour: 18.2, wants: ["L"], late: true),
    BenchTrip(name: "Harlem to Union Sq, evening", from: harlem, to: unionSquare, day: friday, hour: 17.5, wants: ["4", "5", "6", "2", "3"], late: true),
    BenchTrip(name: "Park Slope to Union Sq, rush", from: parkSlope, to: unionSquare, day: friday, hour: 8.6, wants: ["Q", "N", "R", "F", "D", "B"], late: true),
    BenchTrip(name: "Bay Ridge to Barclays, midday", from: bayRidge, to: barclays, day: friday, hour: 11.4, wants: ["R"], late: true),
    BenchTrip(name: "Tottenville to St George, midday", from: at(40.5127, -74.2510), to: at(40.6437, -74.0736), day: friday, hour: 12, wants: ["SIR"]),
    // Short, where skating nearly wins.
    BenchTrip(name: "Union Sq to Astor Pl, midday", from: unionSquare, to: at(40.7300, -73.9911), day: friday, hour: 12.5),
    BenchTrip(name: "Museum to Columbus Circle, midday", from: museum, to: at(40.7681, -73.9819), day: friday, hour: 12.2, wants: ["B", "C", "1", "M10"]),
    BenchTrip(name: "Fordham to Yankee Stadium, evening", from: fordham, to: at(40.8279, -73.9258), day: friday, hour: 18.4, wants: ["D", "4"]),
    // Changes.
    BenchTrip(name: "Williamsburg to Bryant Park, midday", from: bedford, to: bryantPark, day: friday, hour: 12, wants: ["L", "M"], late: true),
    BenchTrip(name: "Williamsburg to the Museum, midday", from: bedford, to: museum, day: friday, hour: 12.6, wants: ["L"], late: true),
    BenchTrip(name: "Park Slope to Astoria, evening", from: parkSlope, to: astoria, day: friday, hour: 18.7, wants: ["R", "N", "F", "Q"], late: true),
    BenchTrip(name: "Bushwick to Astoria, evening", from: at(40.7044, -73.9190), to: astoria, day: friday, hour: 19.1),
    BenchTrip(name: "Long Island City to Park Slope, evening", from: longIsland, to: parkSlope, day: friday, hour: 18.3, wants: ["G", "7"], late: true),
    BenchTrip(name: "Flushing to Fordham, midday", from: flushing, to: fordham, day: friday, hour: 13.2),
    // Long.
    BenchTrip(name: "Wakefield to Far Rockaway, midday", from: at(40.9030, -73.8500), to: at(40.6040, -73.7550), day: friday, hour: 11, wants: ["A"]),
    BenchTrip(name: "Riverdale to Coney Island, midday", from: at(40.8890, -73.8985), to: coney, day: friday, hour: 10.5, wants: ["D", "Q", "N", "F"]),
    // Buses only, and buses with trains.
    BenchTrip(name: "Kings Plaza to Utica Av, midday", from: kingsPlaza, to: utica, day: friday, hour: 12.1, wants: ["B46"]),
    BenchTrip(name: "Kings Plaza to Canarsie, late", from: kingsPlaza, to: canarsie, day: friday, hour: 23.7),
    BenchTrip(name: "Yorkville to Lincoln Center, midday", from: at(40.7757, -73.9475), to: at(40.7725, -73.9835), day: friday, hour: 12.4),
    BenchTrip(name: "Red Hook to Jay St, rush", from: redHook, to: at(40.6923, -73.9872), day: friday, hour: 8.4),
    BenchTrip(name: "Red Hook to Union Sq, evening", from: redHook, to: unionSquare, day: friday, hour: 19.4),
    BenchTrip(name: "Kings Plaza to Bryant Park, rush", from: kingsPlaza, to: bryantPark, day: friday, hour: 7.8),
    BenchTrip(name: "LaGuardia to Bryant Park, evening", from: at(40.7740, -73.8720), to: bryantPark, day: friday, hour: 20.2),
    BenchTrip(name: "Inwood to Fordham, midday", from: at(40.8650, -73.9270), to: fordham, day: friday, hour: 14.1, wants: ["Bx12", "BX12", "BX12+", "Bx12-SBS"]),
    // Night and weekend.
    BenchTrip(name: "Williamsburg to Jamaica, overnight", from: bedford, to: jamaica, day: friday, hour: 26.6),
    BenchTrip(name: "Astoria to Park Slope, overnight", from: astoria, to: parkSlope, day: friday, hour: 27.1, wants: ["N", "R"]),
    BenchTrip(name: "Union Sq to Canarsie, overnight", from: unionSquare, to: canarsie, day: saturday, hour: 25.4, wants: ["L"]),
    BenchTrip(name: "East Village to Greenpoint, Saturday night", from: at(40.7265, -73.9815), to: at(40.7245, -73.9510), day: saturday, hour: 23.6),
    BenchTrip(name: "Canarsie to Coney Island, Sunday", from: canarsie, to: coney, day: sunday, hour: 9.2),
    BenchTrip(name: "Harlem to Barclays, Sunday", from: harlem, to: barclays, day: sunday, hour: 14.6, wants: ["2", "3", "4", "5", "D"]),
    BenchTrip(name: "Flushing to Park Slope, Sunday night", from: flushing, to: parkSlope, day: sunday, hour: 23.2, wants: ["7"]),
    // Water between the ends.
    BenchTrip(name: "Greenpoint to Kips Bay, across the river", from: greenpoint, to: at(40.7420, -73.9745), day: friday, hour: 12.8),
    BenchTrip(name: "DUMBO to the Seaport, across the river", from: at(40.7033, -73.9890), to: at(40.7066, -74.0036), day: friday, hour: 13.5),
    BenchTrip(name: "Williamsburg waterfront to Stuyvesant Town", from: at(40.7215, -73.9620), to: at(40.7315, -73.9780), day: saturday, hour: 15, wants: ["L"]),
    BenchTrip(name: "Roosevelt Island to Long Island City", from: at(40.7600, -73.9510), to: at(40.7470, -73.9450), day: friday, hour: 9.3),
    BenchTrip(name: "Mott Haven to East Harlem, across the river", from: at(40.8090, -73.9230), to: at(40.7980, -73.9400), day: friday, hour: 16.2, wants: ["6", "4", "5"]),
    // San Francisco Bay Area: BART only.
    BenchTrip(name: "Embarcadero to the Mission", from: at(37.7929, -122.3971), to: at(37.7650, -122.4197), day: friday, hour: 12.2, city: .sanFrancisco),
    BenchTrip(name: "Berkeley to SFO, midday", from: at(37.8703, -122.2681), to: at(37.6160, -122.3920), day: friday, hour: 11.3, city: .sanFrancisco),
    BenchTrip(name: "Fremont to Berkeley, evening", from: at(37.5574, -121.9764), to: at(37.8703, -122.2681), day: friday, hour: 18, city: .sanFrancisco),
    BenchTrip(name: "Powell to Oakland, Sunday", from: at(37.7844, -122.4080), to: at(37.8030, -122.2715), day: sunday, hour: 13, city: .sanFrancisco),
    BenchTrip(name: "Mission to Oakland, 3 AM", from: at(37.7650, -122.4197), to: at(37.8030, -122.2715), day: friday, hour: 27, closed: true, city: .sanFrancisco),
]
