import MapKit
import SwiftUI

enum RouteMetric: String, CaseIterable, Identifiable {
    case speed = "Speed", energy = "Energy", elevation = "Elevation", heartRate = "Heart rate"
    var id: String { rawValue }

    /// Heart rate is offered only for rides that have it on the route.
    static func available(_ analysis: RideAnalysis) -> [RouteMetric] {
        allCases.filter { $0 != .heartRate || analysis.heart?.mapped == true }
    }

    /// Shorter than this, a ride has nothing to compare along its route.
    static let shortRide = 0.05

    /// The layers a rider can pick: only those with data. Heart rate keeps its chart without a route to color.
    static func layers(_ analysis: RideAnalysis) -> [RouteMetric] {
        guard max(analysis.boardMiles, analysis.gpsMiles ?? 0) >= shortRide else { return [] }
        return allCases.filter { metric in
            switch metric {
            case .speed, .energy: analysis.hasRoute
            case .elevation: analysis.hasRoute && analysis.elevationGain != nil
            case .heartRate: analysis.heart != nil
            }
        }
    }

    func value(_ segment: RouteSegment) -> Double? {
        switch self {
        case .energy: segment.meters >= 20 && !segment.boardGap ? segment.intensity : nil
        case .speed: segment.mph
        case .elevation: segment.altitude
        case .heartRate: segment.heartRate
        }
    }
}

/// Maps a metric onto a cool-to-hot ramp. Energy, speed and elevation trim the top and bottom 5%
/// so one GPS spike doesn't flatten the colors. Heart rate uses the ride's true lowest and highest
/// reading instead, so every peak marker's bpm lies inside the range the legend prints.
struct RouteScale {
    static let stops: [(Double, Double, Double)] = [
        (0.30, 0.62, 1.00), (0.33, 0.86, 0.72), (1.00, 0.84, 0.30), (1.00, 0.34, 0.14),
    ]
    static let gradient = Gradient(colors: stops.map { Color(red: $0.0, green: $0.1, blue: $0.2) })

    let low: Double
    let high: Double
    let metric: RouteMetric

    init(_ metric: RouteMetric, analysis: RideAnalysis) {
        if metric == .heartRate, let heart = analysis.heart {
            self.init(metric, low: Double(heart.minimum), high: Double(heart.maximum))
        } else {
            self.init(metric, segments: analysis.segments)
        }
    }

    private init(_ metric: RouteMetric, low: Double, high: Double) {
        self.metric = metric
        self.low = low
        self.high = high
    }

    init(_ metric: RouteMetric, segments: [RouteSegment]) {
        self.metric = metric
        let values = segments.compactMap(metric.value).sorted()
        guard !values.isEmpty else { low = 0; high = 0; return }
        low = values[Int(Double(values.count - 1) * 0.05)]
        high = values[Int(Double(values.count - 1) * 0.95)]
    }

    func fraction(_ value: Double) -> Double {
        guard high > low else { return 0.5 }
        return min(1, max(0, (value - low) / (high - low)))
    }

    func color(_ segment: RouteSegment) -> Color {
        guard let value = metric.value(segment) else { return .gray }
        return Self.color(at: fraction(value))
    }

    func color(_ value: Double) -> Color { Self.color(at: fraction(value)) }

    static func color(at fraction: Double) -> Color {
        let position = fraction * Double(stops.count - 1)
        let index = min(stops.count - 2, Int(position))
        let t = position - Double(index)
        let a = stops[index], b = stops[index + 1]
        return Color(red: a.0 + (b.0 - a.0) * t, green: a.1 + (b.1 - a.1) * t, blue: a.2 + (b.2 - a.2) * t)
    }
}

struct RouteMap: View {
    let analysis: RideAnalysis
    /// Nil draws the plain route.
    let metric: RouteMetric?
    var highlight: CLLocationCoordinate2D?
    var showEvents = false
    var prefs = Preferences()
    @State private var position: MapCameraPosition = .automatic

    private var markers: [(RideEvent, CLLocationCoordinate2D)] {
        guard showEvents, let events = analysis.behavior?.events else { return [] }
        return events.filter { $0.kind != .stop }.compactMap { event in analysis.coordinate(at: event.start).map { (event, $0) } }
    }

    var body: some View {
        let scale = metric.map { RouteScale($0, analysis: analysis) }
        Map(position: $position) {
            ForEach(analysis.segments) { segment in
                MapPolyline(coordinates: segment.coordinates)
                    .stroke(scale?.color(segment) ?? Color.ember, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if let start = analysis.segments.first?.coordinates.first {
                Annotation("Start", coordinate: start) {
                    Circle().fill(.green).frame(width: 14, height: 14).overlay(Circle().stroke(.white, lineWidth: 2))
                }
            }
            if let finish = analysis.segments.last?.coordinates.last {
                Annotation("Finish", coordinate: finish) {
                    Image(systemName: "flag.checkered").font(.caption.bold()).padding(5)
                        .background(.black, in: Circle()).overlay(Circle().stroke(.white, lineWidth: 1.5))
                        .accessibilityLabel("Finish")
                        // Larger markers would cover the route.
                        .dynamicTypeSize(...DynamicTypeSize.large)
                }
            }
            if metric == .energy {
                ForEach(analysis.stretches) { stretch in
                    Annotation(stretch.kind.rawValue, coordinate: stretch.coordinate, anchor: .bottom) {
                        Text(callout(stretch)).font(.caption2.bold()).padding(.horizontal, 7).padding(.vertical, 4)
                            .foregroundStyle(.black)
                            .background(stretch.kind == .highDrain ? RouteScale.color(at: 1) : RouteScale.color(at: 0),
                                        in: Capsule())
                            // Larger labels would cover the route they describe.
                            .dynamicTypeSize(...DynamicTypeSize.large)
                    }
                    .annotationTitles(.hidden)
                }
            }
            if metric == .heartRate, let heart = analysis.heart {
                ForEach(Array(heart.peaks.enumerated()), id: \.offset) { _, peak in
                    if let coordinate = peak.coordinate {
                        Annotation("Heart rate peak, \(peak.bpm) bpm", coordinate: coordinate, anchor: .bottom) {
                            Label("\(peak.bpm)", systemImage: "heart.fill")
                                .font(.caption2.bold()).monospacedDigit()
                                .padding(.horizontal, 7).padding(.vertical, 4)
                                .foregroundStyle(.black)
                                .background(RouteScale(.heartRate, analysis: analysis).color(Double(peak.bpm)), in: Capsule())
                                .overlay(Capsule().stroke(.white, lineWidth: 1))
                                .dynamicTypeSize(...DynamicTypeSize.large)
                        }
                        .annotationTitles(.hidden)
                    }
                }
            }
            ForEach(markers, id: \.0.id) { event, coordinate in
                Annotation(event.kind.label, coordinate: coordinate) {
                    Image(systemName: event.kind.symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 20, height: 20).background(event.kind.tint, in: Circle())
                        .overlay(Circle().stroke(.black.opacity(0.5), lineWidth: 1))
                }
                .annotationTitles(.hidden)
            }
            if let highlight {
                Annotation("Selected point", coordinate: highlight) {
                    Circle().fill(.white).frame(width: 16, height: 16).overlay(Circle().stroke(Color.ember, lineWidth: 4))
                }
                .annotationTitles(.hidden)
            }
        }
        .onAppear { if !position.positionedByUser { position = framing } }
        .onChange(of: metric) { if !position.positionedByUser { position = framing } }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControls { MapCompass(); MapScaleView() }
        .accessibilityLabel("Route map")
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier("rideMap")
    }
}

extension RouteMap {
    /// The energy labels are wide, so the map leaves room beside a route whose edge has one. A ride of a few steps
    /// still shows the streets around it.
    private var framing: MapCameraPosition {
        let area = analysis.segments.flatMap(\.coordinates).reduce(MKMapRect.null) {
            $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 1, height: 1)))
        }
        guard !area.isNull else { return .automatic }
        let labels = metric == .energy && !analysis.stretches.isEmpty
        let least = 300 * MKMapPointsPerMeterAtLatitude(MKMapPoint(x: area.midX, y: area.midY).coordinate.latitude)
        let framed = area.insetBy(dx: -area.width * (labels ? 0.35 : 0.15) - 200, dy: -area.height * 0.2 - 200)
        return .rect(framed.insetBy(dx: min(0, (framed.width - least) / 2), dy: min(0, (framed.height - least) / 2)))
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        if metric == .heartRate, let heart = analysis.heart, heart.mapped {
            parts.append("Colored by heart rate, \(heart.minimum) to \(heart.maximum) bpm")
            if let peak = heart.peaks.first { parts.append("Peak of \(peak.bpm) bpm marked") }
        }
        if !markers.isEmpty { parts.append("\(markers.count) events marked") }
        return parts.joined(separator: ". ")
    }

    private func callout(_ stretch: RideAnalysis.Stretch) -> String {
        guard let whPerMile = stretch.whPerMile else { return stretch.kind.rawValue }
        return "\(stretch.kind.rawValue) ≈\(prefs.efficiency(whPerMile)) \(prefs.efficiencyUnit)"
    }
}

struct RouteLegend: View {
    let scale: RouteScale
    let prefs: Preferences

    var body: some View {
        HStack(spacing: 8) {
            Text(label(scale.low, low: true)).monospacedDigit()
            Capsule().fill(LinearGradient(gradient: RouteScale.gradient, startPoint: .leading, endPoint: .trailing))
                .frame(height: 6).frame(maxWidth: 140)
            Text(label(scale.high, low: false)).monospacedDigit()
        }
        .font(.footnote).foregroundStyle(Color.quiet)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Color scale")
        .accessibilityValue("\(label(scale.low, low: true)) to \(label(scale.high, low: false))")
    }

    private func label(_ value: Double, low: Bool) -> String {
        switch scale.metric {
        case .energy: low ? "Less" : "More"
        case .speed: "\(prefs.number(value, digits: 0)) \(prefs.speedUnit)"
        case .elevation: prefs.elevation(value)
        case .heartRate: "\(Int(value.rounded())) bpm"
        }
    }
}

extension Preferences {
    func elevation(_ meters: Double?) -> String {
        guard let meters else { return "—" }
        let value = metric ? meters : meters * 3.28084
        return value.formatted(.number.precision(.fractionLength(0))) + (metric ? " m" : " ft")
    }

    func efficiency(_ whPerMile: Double?) -> String {
        guard let whPerMile else { return "—" }
        return (whPerMile / conversion).formatted(.number.precision(.fractionLength(0)))
    }

    var efficiencyUnit: String { metric ? "Wh/km" : "Wh/mi" }
}

/// A route picture for the ride list. The small one is generated once, then read from Caches. The wide one is for
/// the latest ride only and stays in memory.
struct RouteThumbnail: View {
    let ride: Ride
    let demo: Bool
    var wide = false
    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale
    static let side: CGFloat = 56
    static let wideSize = CGSize(width: 380, height: 180)

    var body: some View {
        // The frame belongs to the empty color, so a wide picture never pushes the row wider than the screen.
        Color.raised
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if !wide {
                    Image(systemName: "map").foregroundStyle(Color.quiet)
                }
            }
            .frame(width: wide ? nil : Self.side, height: wide ? Self.wideSize.height : Self.side)
            .clipShape(RoundedRectangle(cornerRadius: wide ? 0 : 12, style: .continuous))
            .accessibilityHidden(true)
            // Again after a route is deleted anywhere.
            .task(id: "\(ride.id)\(RideAnalysisCache.generation)") {
                let drawn = wide ? await RouteThumbnails.wideImage(for: ride, demo: demo, scale: displayScale)
                    : await RouteThumbnails.image(for: ride, demo: demo, side: Self.side, scale: displayScale)
                if !Task.isCancelled { image = drawn }
            }
    }
}

@MainActor
enum RouteThumbnails {
    private static var latest: (key: String, image: UIImage)?

    static func wideImage(for ride: Ride, demo: Bool, scale: CGFloat) async -> UIImage? {
        let key = "\(ride.id)\(RideAnalysisCache.generation)"
        if let latest, latest.key == key { return latest.image }
        latest = nil
        guard let image = await draw(ride, demo: demo, size: RouteThumbnail.wideSize, line: 4, scale: scale, store: .shared)
        else { return nil }
        // A delete during the drawing means this picture may show a removed route. Don't keep it.
        if key == "\(ride.id)\(RideAnalysisCache.generation)" { latest = (key, image) }
        return image
    }

    static func forgetLatest() { latest = nil }

    static func image(for ride: Ride, demo: Bool, side: CGFloat, scale: CGFloat,
                      store: RouteStore = .shared) async -> UIImage? {
        if !demo, let data = try? Data(contentsOf: store.thumbnailURL(for: ride.id)), let cached = UIImage(data: data) {
            return cached
        }
        guard let image = await draw(ride, demo: demo, size: CGSize(width: side, height: side), line: 2.5, scale: scale, store: store)
        else { return nil }
        // The route may have been deleted while the snapshot rendered.
        if !demo, store.exists(ride.id), let png = image.pngData() { try? store.saveThumbnail(png, for: ride.id) }
        return image
    }

    private static func draw(_ ride: Ride, demo: Bool, size: CGSize, line: CGFloat, scale: CGFloat,
                             store: RouteStore) async -> UIImage? {
        let id = ride.id
        let route: RideRoute?
        if demo { route = DemoRoute.make(for: ride) }
        else { route = await Task.detached { () -> RideRoute? in (try? store.load(id)) ?? nil }.value }
        guard let route, route.points.count >= 2, !Task.isCancelled else { return nil }
        let coordinates = RouteGeometry.decimate(route.points.map(\.coordinate), limit: 300)
        let options = MKMapSnapshotter.Options()
        options.region = RouteGeometry.region(coordinates)
        options.size = size
        options.scale = scale
        options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        options.pointOfInterestFilter = .excludingAll
        options.showsBuildings = false
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(size: options.size, format: format).image { context in
            snapshot.image.draw(at: .zero)
            let path = UIBezierPath()
            for (index, coordinate) in coordinates.enumerated() {
                let point = snapshot.point(for: coordinate)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.lineWidth = line
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            UIColor(Color.ember).setStroke()
            path.stroke()
        }
    }
}

enum RouteGeometry {
    static func decimate(_ coordinates: [CLLocationCoordinate2D], limit: Int) -> [CLLocationCoordinate2D] {
        guard coordinates.count > limit, limit > 1 else { return coordinates }
        let stride = Double(coordinates.count - 1) / Double(limit - 1)
        return (0..<limit).map { coordinates[min(coordinates.count - 1, Int((Double($0) * stride).rounded()))] }
    }

    static func region(_ coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        let lats = coordinates.map(\.latitude), lons = coordinates.map(\.longitude)
        let minLat = lats.min() ?? 0, maxLat = lats.max() ?? 0
        let minLon = lons.min() ?? 0, maxLon = lons.max() ?? 0
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.003, (maxLat - minLat) * 1.35),
                                    longitudeDelta: max(0.003, (maxLon - minLon) * 1.35))
        return MKCoordinateRegion(center: center, span: span)
    }
}
