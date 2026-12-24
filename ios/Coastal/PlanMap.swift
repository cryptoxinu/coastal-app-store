import MapKit
import SwiftUI

extension StreetKind {
    var uiColor: UIColor {
        switch self {
        case .greenway: UIColor(red: 0.20, green: 0.80, blue: 0.40, alpha: 1)
        case .protected: UIColor(red: 0.25, green: 0.85, blue: 0.80, alpha: 1)
        case .painted: UIColor(red: 0.35, green: 0.60, blue: 1, alpha: 1)
        case .shared: UIColor(white: 0.65, alpha: 1)
        case .avoid: UIColor(red: 1, green: 0.30, blue: 0.35, alpha: 1)
        case .poor: UIColor(red: 1, green: 0.80, blue: 0.20, alpha: 1)
        }
    }
    /// Line weight and dashes carry the meaning too, so color isn’t the only cue.
    var width: CGFloat { self == .greenway || self == .protected ? 3 : self == .painted ? 2 : 1.5 }
    var dash: [NSNumber]? {
        switch self {
        case .shared: [2, 4]
        case .avoid: [6, 4]
        case .poor: [1, 5]
        default: nil
        }
    }
}

enum LineColor {
    static let transit = UIColor(Color.ink)
    static let walk = UIColor(Color.quiet)
    /// Under every line, so it stands off the map's own streets.
    static let edge = UIColor(white: 0.04, alpha: 0.9)
}

/// MKMapView draws each street type as one MKMultiPolyline, which SwiftUI’s Map can’t do.
struct PlanMap: UIViewRepresentable {
    let region: MKCoordinateRegion
    let streets: StreetMap?
    let showStreets: Bool
    let option: TripOption?
    /// Other street routes to the same place, drawn quietly. A tap on one chooses it.
    var others: [TripOption] = []
    var choose: (String) -> Void = { _ in }
    let origin: PlanPlace?
    let destination: PlanPlace?
    /// Space covered by the place rows and the results panel.
    let top: CGFloat
    let bottom: CGFloat
    /// Changes when the rider asks to see the whole route again.
    let recenter: Int

    final class StreetOverlay: MKMultiPolyline { var kind = StreetKind.shared }
    final class RouteLine: MKPolyline { var casing = false; var style = TripPath.Style.skate; var approximate = false }
    final class OtherLine: MKPolyline { var id = "" }
    final class Pin: MKPointAnnotation { var isDestination = false; var isStop = false; var rank = 0 }
    /// Names a ride drawn straight through its stops, at the middle of the line.
    final class Approximate: MKPointAnnotation {}

    /// A station or stop on the way: a white dot with its name beside it, as on a transit map.
    final class StopView: MKAnnotationView {
        private let name = UILabel()

        override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
            super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
            image = PlanMap.dot(UIColor(Color.ink), size: 16)
            zPriority = .max
            name.font = .systemFont(ofSize: 13, weight: .bold)
            name.textColor = UIColor(Color.ink)
            name.layer.shadowColor = UIColor.black.cgColor
            name.layer.shadowOpacity = 1
            name.layer.shadowRadius = 2
            name.layer.shadowOffset = .zero
            name.isAccessibilityElement = false
            addSubview(name)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Made in code only") }

        enum Side { case trailing, leading }

        func show(_ title: String?) {
            name.text = title
            name.sizeToFit()
            place(.trailing)
        }

        /// Nil hides the name and keeps the dot.
        func place(_ side: Side?) {
            name.isHidden = side == nil
            if let side { name.frame = frame(on: side) }
        }

        /// Where the name would be, from the dot's own corner.
        func frame(on side: Side) -> CGRect {
            let size = name.bounds.size
            return CGRect(origin: CGPoint(x: side == .trailing ? bounds.maxX + 5 : bounds.minX - 5 - size.width, y: bounds.midY - size.height / 2), size: size)
        }
    }

    static func dot(_ color: UIColor, size: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
            LineColor.edge.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: size, height: size))
            color.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 2, y: 2, width: size - 4, height: size - 4))
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var initialCenter: Spot?
        var hasStreets = false
        var paths: [TripPath] = []
        var places: [PlanPlace?] = []
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var recenter = 0
        var others: [TripOption] = []
        var choose: (String) -> Void = { _ in }
        var area = MKMapRect.null
        /// Fingertip distance from a line, in points.
        private static let reach: CGFloat = 22
        private var drawing: Task<Void, Never>?

        func mapView(_ map: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            if let street = overlay as? StreetOverlay {
                let renderer = MKMultiPolylineRenderer(multiPolyline: street)
                renderer.strokeColor = street.kind.uiColor.withAlphaComponent(0.75)
                renderer.lineWidth = street.kind.width
                renderer.lineDashPattern = street.kind.dash
                renderer.alpha = alpha(street.kind, on: map)
                return renderer
            }
            if let other = overlay as? OtherLine {
                let renderer = MKPolylineRenderer(polyline: other)
                renderer.strokeColor = UIColor(white: 0.62, alpha: 1)
                renderer.lineWidth = 5
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            guard let line = overlay as? RouteLine else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            let color: UIColor = switch line.style {
            case .skate: UIColor(Color.ember)
            case .walk: LineColor.walk
            case .ride: LineColor.transit
            }
            renderer.strokeColor = line.casing ? LineColor.edge : color
            // Thinner for a walk, and for a leg whose real track isn't known, which also has its own label. No dashes:
            // MapKit keeps drawing those at the size of an earlier zoom, so they turn into wide blocks.
            let thin = line.style == .walk || line.approximate
            renderer.lineWidth = (thin ? 4 : 7) + (line.casing ? 4 : 0)
            renderer.lineCap = .round
            renderer.lineJoin = .round
            renderer.strokeEnd = UIAccessibility.isReduceMotionEnabled ? 1 : 0
            return renderer
        }

        /// Street colors help choose where to ride before there is a route. With one, they would only bury it. Zoomed
        /// out, only lanes show: the rest turns into noise.
        func alpha(_ kind: StreetKind, on map: MKMapView) -> CGFloat {
            guard paths.isEmpty else { return 0 }
            let lane = kind == .greenway || kind == .protected || kind == .painted
            return lane || map.region.span.latitudeDelta < 0.05 ? 1 : 0
        }

        func fadeStreets(on map: MKMapView) {
            for case let street as StreetOverlay in map.overlays {
                guard let renderer = map.renderer(for: street) else { continue }
                let wanted = alpha(street.kind, on: map)
                if renderer.alpha != wanted { renderer.alpha = wanted }
            }
        }

        func mapView(_ map: MKMapView, regionDidChangeAnimated animated: Bool) { fadeStreets(on: map) }
        func mapViewDidChangeVisibleRegion(_ map: MKMapView) { placeNames(on: map) }
        func mapView(_ map: MKMapView, didAdd views: [MKAnnotationView]) { placeNames(on: map) }

        /// Names that would cover each other or the destination move to the dot's other side, or wait for a closer look.
        /// The stop to board at and the last one come first.
        func placeNames(on map: MKMapView) {
            let pins = map.annotations.compactMap { $0 as? Pin }
            var taken = pins.filter(\.isDestination).map { pin in
                let point = map.convert(pin.coordinate, toPointTo: map)
                let width = ((pin.title ?? "") as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .caption1)]).width + 8
                return CGRect(x: point.x - 18, y: point.y - 40, width: 36, height: 40)
                    .union(CGRect(x: point.x - width / 2, y: point.y, width: width, height: 20))
            }
            for pin in pins.filter(\.isStop).sorted(by: { $0.rank < $1.rank }) {
                guard let view = map.view(for: pin) as? StopView else { continue }
                let point = map.convert(pin.coordinate, toPointTo: map), half = view.bounds.width / 2
                let spots = [StopView.Side.trailing, .leading].map { side in
                    (side, view.frame(on: side).offsetBy(dx: point.x - half, dy: point.y - half))
                }
                let free = spots.first { spot in map.bounds.contains(spot.1) && !taken.contains { $0.intersects(spot.1) } }
                view.place(free?.0)
                if let free { taken.append(free.1) }
            }
        }

        @objc func tapped(_ tap: UITapGestureRecognizer) {
            guard let map = tap.view as? MKMapView else { return }
            let point = tap.location(in: map)
            let lines = map.overlays.compactMap { $0 as? OtherLine }.map { ($0.id, distance(from: point, to: $0, on: map)) }
            if let nearest = lines.min(by: { $0.1 < $1.1 }), nearest.1 <= Self.reach { choose(nearest.0) }
        }

        /// The map keeps its own taps and pans.
        func gestureRecognizer(_ tap: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        private func distance(from point: CGPoint, to line: MKPolyline, on map: MKMapView) -> CGFloat {
            let corners = (0..<line.pointCount).map { map.convert(line.points()[$0].coordinate, toPointTo: map) }
            return zip(corners, corners.dropFirst()).map { a, b in
                let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
                let along = length > 0 ? min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length)) : 0
                return hypot(point.x - a.x - along * dx, point.y - a.y - along * dy)
            }.min() ?? .infinity
        }

        /// Draws the route from start to finish.
        func draw(_ map: MKMapView) {
            drawing?.cancel()
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            drawing = Task { [weak map] in
                let start = ContinuousClock.now
                while !Task.isCancelled {
                    guard let map else { return }
                    let t = min(1, (ContinuousClock.now - start) / .milliseconds(700))
                    for line in map.overlays where line is RouteLine {
                        guard let renderer = map.renderer(for: line) as? MKPolylineRenderer else { continue }
                        renderer.strokeEnd = 1 - pow(1 - t, 3)
                        renderer.setNeedsDisplay()
                    }
                    if t >= 1 { return }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }

        func mapView(_ map: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            if let note = annotation as? Approximate {
                let view = map.dequeueReusableAnnotationView(withIdentifier: "approximate") as? MKMarkerAnnotationView
                    ?? MKMarkerAnnotationView(annotation: note, reuseIdentifier: "approximate")
                view.annotation = note
                view.glyphImage = UIImage(systemName: "scribble")
                view.markerTintColor = UIColor(white: 0.3, alpha: 1)
                view.titleVisibility = .visible
                view.displayPriority = .defaultHigh
                return view
            }
            guard let pin = annotation as? Pin else { return nil }
            if pin.isDestination {
                let view = map.dequeueReusableAnnotationView(withIdentifier: "end") as? MKMarkerAnnotationView
                    ?? MKMarkerAnnotationView(annotation: pin, reuseIdentifier: "end")
                view.annotation = pin
                view.glyphImage = UIImage(systemName: "flag.fill")
                view.markerTintColor = UIColor(Color.ember)
                view.animatesWhenAdded = !UIAccessibility.isReduceMotionEnabled
                view.displayPriority = .required
                return view
            }
            if pin.isStop {
                let view = map.dequeueReusableAnnotationView(withIdentifier: "stop") as? StopView
                    ?? StopView(annotation: pin, reuseIdentifier: "stop")
                view.annotation = pin
                view.show(pin.title)
                return view
            }
            let view = map.dequeueReusableAnnotationView(withIdentifier: "dot") ?? MKAnnotationView(annotation: pin, reuseIdentifier: "dot")
            view.annotation = pin
            view.canShowCallout = true
            view.zPriority = .max
            view.image = PlanMap.dot(UIColor(Color.ink), size: 20)
            return view
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        style.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = style
        map.isPitchEnabled = false
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        map.showsCompass = false
        setRegion(map)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let state = context.coordinator
        state.choose = choose
        let center = Spot(lat: region.center.latitude, lon: region.center.longitude)
        if state.initialCenter != center, origin == nil, destination == nil {
            state.initialCenter = center
            setRegion(map)
        }
        let wanted = showStreets && streets != nil
        if wanted != state.hasStreets {
            state.hasStreets = wanted
            map.removeOverlays(map.overlays.filter { $0 is StreetOverlay })
            if wanted, let streets {
                for kind in StreetKind.allCases.reversed() {
                    let overlay = StreetOverlay((streets.lines[kind] ?? []).map { path in
                        MKPolyline(coordinates: path.map(\.coordinate), count: path.count)
                    })
                    overlay.kind = kind
                    map.insertOverlay(overlay, at: 0, level: .aboveRoads)
                }
            }
        }
        let resized = top != state.top || bottom != state.bottom
        state.top = top
        if bottom != state.bottom {
            state.bottom = bottom
            // Keeps Apple's logo and legal link above the panel.
            map.layoutMargins = UIEdgeInsets(top: 0, left: 0, bottom: bottom, right: 0)
        }
        // New train times alone shouldn't redraw or move the map.
        let paths = option?.paths ?? []
        guard paths != state.paths || [origin, destination] != state.places || others.map(\.paths) != state.others.map(\.paths) else {
            if resized || recenter != state.recenter { show(map, state) }
            return
        }
        state.paths = paths
        state.places = [origin, destination]
        state.others = others
        state.fadeStreets(on: map)
        map.removeOverlays(map.overlays.filter { $0 is RouteLine || $0 is OtherLine })
        map.removeAnnotations(map.annotations)
        for other in others {
            for path in other.paths where path.spots.count > 1 {
                let line = OtherLine(coordinates: path.spots.map(\.coordinate), count: path.spots.count)
                line.id = other.id
                map.addOverlay(line, level: .aboveRoads)
            }
        }
        for casing in [true, false] {
            for path in paths where path.spots.count > 1 {
                let line = RouteLine(coordinates: path.spots.map(\.coordinate), count: path.spots.count)
                line.casing = casing
                line.style = path.style
                line.approximate = path.approximate
                map.addOverlay(line, level: .aboveLabels)
            }
        }
        for path in paths where path.approximate && path.spots.count > 1 {
            let note = Approximate()
            note.title = PlanStep.approximate
            note.coordinate = path.spots[path.spots.count / 2].coordinate
            map.addAnnotation(note)
        }
        state.draw(map)
        func pin(_ name: String, _ spot: Spot, end: Bool = false, stop: Bool = false, rank: Int = 0) {
            let pin = Pin()
            pin.rank = rank
            pin.title = name
            pin.coordinate = spot.coordinate
            pin.isDestination = end
            pin.isStop = stop
            map.addAnnotation(pin)
        }
        if let origin { pin(origin.name, origin.spot) }
        // A change at one station has two platforms and one name.
        var named: Set<String> = []
        let stops = (option?.draft.rides ?? []).flatMap { [$0.from, $0.to] }
        for (index, stop) in stops.enumerated() where named.insert(stop.name).inserted {
            pin(stop.name, stop.spot, stop: true, rank: index == stops.count - 1 ? 1 : index * 2)
        }
        if let destination { pin(destination.name, destination.spot, end: true) }
        let spots = [origin?.spot, destination?.spot].compactMap { $0 } + paths.flatMap(\.spots)
        guard !spots.isEmpty else { state.area = .null; return }
        let area = spots.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: .init(width: 1, height: 1))) }
        let padded = area.insetBy(dx: min(0, area.width - 8000) / 2, dy: min(0, area.height - 8000) / 2)
        state.area = padded
        show(map, state)
    }

    /// With no place known yet the search region is the whole world, which would open on the ocean. The map's own start
    /// is the phone's country.
    private func setRegion(_ map: MKMapView) {
        guard region.span.longitudeDelta < 180 else { return }
        map.setRegion(region, animated: false)
    }

    private func show(_ map: MKMapView, _ state: Coordinator) {
        state.recenter = recenter
        guard !state.area.isNull else { return }
        map.setVisibleMapRect(state.area, edgePadding: .init(top: top + 24, left: 44, bottom: 24, right: 72),
                              animated: !UIAccessibility.isReduceMotionEnabled)
    }
}

extension Spot {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}
