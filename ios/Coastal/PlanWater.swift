import Foundation

/// Rivers and inlets a straight line on the map can cross and a rider can't, with the bridges people can walk or ride.
/// The trip search measures street legs as a straight line plus 30%, so without this it offers a station across the East
/// River as if it were around the corner. Only a guess at the distance: the leg's streets still come from Apple Maps.
struct WaterMap: Sendable {
    struct Bridge: Sendable {
        let a: Spot
        let b: Spot
    }
    private struct Segment: Sendable {
        let a: Spot
        let b: Spot
        let south: Double, north: Double, west: Double, east: Double

        init(_ a: Spot, _ b: Spot) {
            (self.a, self.b) = (a, b)
            (south, north) = (min(a.lat, b.lat), max(a.lat, b.lat))
            (west, east) = (min(a.lon, b.lon), max(a.lon, b.lon))
        }

        func crosses(_ p: Spot, _ q: Spot) -> Bool {
            guard min(p.lat, q.lat) <= north, max(p.lat, q.lat) >= south, min(p.lon, q.lon) <= east, max(p.lon, q.lon) >= west else { return false }
            func side(_ a: Spot, _ b: Spot, _ c: Spot) -> Bool { (b.lat - a.lat) * (c.lon - a.lon) - (b.lon - a.lon) * (c.lat - a.lat) > 0 }
            return side(a, b, p) != side(a, b, q) && side(p, q, a) != side(p, q, b)
        }
    }

    private let segments: [Segment]
    private let bridges: [Bridge]
    /// Streets add about this much to the straight line.
    static let streets = 1.3

    init(lines: [[Spot]], bridges: [Bridge]) {
        segments = lines.flatMap { line in zip(line, line.dropFirst()).map { Segment($0, $1) } }
        self.bridges = bridges
    }

    func crosses(_ from: Spot, _ to: Spot) -> Bool { segments.contains { $0.crosses(from, to) } }

    /// Street miles between two places, over the bridge that makes the shortest way when water lies between them. Nil when
    /// no single bridge joins the two banks.
    func miles(from: Spot, to: Spot) -> Double? {
        guard crosses(from, to) else { return from.miles(to: to) * Self.streets }
        var best: Double?
        for bridge in bridges {
            for (near, far) in [(bridge.a, bridge.b), (bridge.b, bridge.a)] {
                let total = (from.miles(to: near) + far.miles(to: to)) * Self.streets + near.miles(to: far)
                if total < best ?? .infinity, !crosses(from, near), !crosses(far, to) { best = total }
            }
        }
        return best
    }

    /// New York's waters, drawn by hand down the middle and checked against the bank every MTA bus stop near them is on.
    /// Bridge ends are where the path meets the streets, to about a block. Everywhere else has no lines, so nothing changes.
    static let bundled: WaterMap = {
        func line(_ points: (Double, Double)...) -> [Spot] { points.map { Spot(lat: $0.0, lon: $0.1) } }
        func bridge(_ a: (Double, Double), _ b: (Double, Double)) -> Bridge { Bridge(a: Spot(lat: a.0, lon: a.1), b: Spot(lat: b.0, lon: b.1)) }
        return WaterMap(lines: [
            // East River to Roosevelt Island, then both channels beside it.
            line((40.6890, -74.0230), (40.6975, -74.0085), (40.7035, -73.9990), (40.7062, -73.9955), (40.7075, -73.9870), (40.7060, -73.9780),
                 (40.7090, -73.9715), (40.7150, -73.9705), (40.7225, -73.9680), (40.7300, -73.9665), (40.7380, -73.9655), (40.7450, -73.9640),
                 (40.7490, -73.9625)),
            line((40.7490, -73.9625), (40.7560, -73.9585), (40.7625, -73.9535), (40.7685, -73.9478), (40.7740, -73.9415)),
            line((40.7490, -73.9625), (40.7560, -73.9520), (40.7620, -73.9468), (40.7690, -73.9400), (40.7740, -73.9415)),
            // Harlem River to the Hudson.
            line((40.7740, -73.9415), (40.7790, -73.9395), (40.7850, -73.9375), (40.7920, -73.9325), (40.7975, -73.9285), (40.8020, -73.9280),
                 (40.8080, -73.9328), (40.8135, -73.9338), (40.8210, -73.9340), (40.8290, -73.9340), (40.8370, -73.9315), (40.8450, -73.9280),
                 (40.8540, -73.9210), (40.8625, -73.9150), (40.8700, -73.9105), (40.8735, -73.9110), (40.8745, -73.9170), (40.8785, -73.9260)),
            // East River between Queens and the Bronx.
            line((40.7740, -73.9415), (40.7790, -73.9370), (40.7790, -73.9300), (40.7830, -73.9220), (40.7920, -73.9110), (40.7985, -73.9000),
                 (40.7960, -73.8750), (40.7970, -73.8450), (40.8010, -73.8100), (40.8050, -73.7900), (40.8080, -73.7600)),
            // Newtown Creek.
            line((40.7365, -73.9655), (40.7380, -73.9560), (40.7392, -73.9525), (40.7380, -73.9455), (40.7345, -73.9415), (40.7300, -73.9335),
                 (40.7277, -73.9291), (40.7240, -73.9255), (40.7185, -73.9240), (40.7155, -73.9240)),
            // The Narrows, which only buses and cars cross, and Rockaway Inlet.
            line((40.5600, -74.0250), (40.6065, -74.0450), (40.6400, -74.0520), (40.6600, -74.0400), (40.6890, -74.0230)),
            line((40.5650, -73.9500), (40.5720, -73.9000), (40.5815, -73.8650), (40.5900, -73.8350), (40.5950, -73.8150), (40.5965, -73.8000)),
        ], bridges: [
            bridge((40.7125, -74.0045), (40.6990, -73.9895)), // Brooklyn
            bridge((40.7155, -73.9955), (40.6995, -73.9870)), // Manhattan
            bridge((40.7170, -73.9855), (40.7105, -73.9620)), // Williamsburg
            bridge((40.7605, -73.9640), (40.7505, -73.9405)), // Queensboro
            bridge((40.7622, -73.9495), (40.7615, -73.9430)), // Roosevelt Island
            bridge((40.7365, -73.9527), (40.7425, -73.9517)), // Pulaski
            bridge((40.7325, -73.9455), (40.7372, -73.9385)), // Greenpoint Av
            bridge((40.7250, -73.9345), (40.7320, -73.9240)), // Kosciuszko
            bridge((40.7155, -73.9275), (40.7180, -73.9205)), // Grand St
            bridge((40.7725, -73.9210), (40.8045, -73.9245)), // Triborough, Queens to the Bronx
            bridge((40.7868, -73.9395), (40.7860, -73.9330)), // Wards Island
            bridge((40.8025, -73.9335), (40.8065, -73.9260)), // Willis Av
            bridge((40.8055, -73.9360), (40.8085, -73.9300)), // Third Av
            bridge((40.8142, -73.9365), (40.8135, -73.9305)), // Madison Av
            bridge((40.8205, -73.9365), (40.8185, -73.9300)), // 145 St
            bridge((40.8288, -73.9378), (40.8275, -73.9300)), // Macombs Dam
            bridge((40.8425, -73.9335), (40.8420, -73.9265)), // High Bridge
            bridge((40.8480, -73.9318), (40.8445, -73.9235)), // Washington
            bridge((40.8645, -73.9190), (40.8620, -73.9115)), // University Heights
            bridge((40.8715, -73.9130), (40.8760, -73.9090)), // Broadway
            bridge((40.5790, -73.8960), (40.5695, -73.8850)), // Marine Parkway
            bridge((40.6000, -73.8195), (40.5880, -73.8150)), // Cross Bay
        ])
    }()
}
