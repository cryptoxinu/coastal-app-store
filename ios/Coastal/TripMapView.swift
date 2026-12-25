import MapKit
import SwiftUI

/// Where the trip map looks: straight down, heading up, the rider low on the screen with the way ahead above them,
/// closer as a turn nears. Not tilted: MapKit then stands its buildings up in front of the route, and nothing turns
/// them off.
enum FollowCamera {
    /// A round button's row, with room to spare.
    static let controlsHeight: CGFloat = 68
    private static let near = 60.0, far = 300.0
    private static let close = 400.0, wide = 900.0
    /// Far enough along the route that a wobble in the line doesn't turn the map, short enough to turn at the corner.
    private static let aheadMeters = 25.0

    /// Map kept clear above the rider. They sit low, just over what covers the bottom, so the banner doesn't cover them
    /// and the way ahead shows between the two. With the largest text on a small phone the words come first.
    static func covered(height: CGFloat, banner: CGFloat, bottom: CGFloat) -> CGFloat {
        let open = height - bottom
        return max(0, min(max(banner, open - 120), open - 40))
    }

    /// Meters from the camera to the rider: close at a turn, wide on a long street.
    static func distance(toNext: Double?) -> Double {
        guard let toNext else { return wide }
        let part = min(1, max(0, (toNext - near) / (far - near)))
        return close + (wide - close) * part
    }

    /// The street's direction where the rider is, from the route they are on.
    static func heading(_ follower: RouteFollower) -> Double {
        let from = min(follower.along, max(0, follower.index.length - 1))
        return follower.index.spot(at: from).bearing(to: follower.index.spot(at: from + aheadMeters))
    }

    /// Which way the rider's arrow points: along the route while matched to it, else the way they are moving. Nil when
    /// neither is known, and then no direction is drawn.
    static func direction(_ follower: RouteFollower?, fix: TripFix?) -> Double? {
        if let follower, follower.phase == .following { return heading(follower) }
        guard let course = fix?.course, course >= 0 else { return nil }
        return course
    }
}

/// The trip on the map while Coastal follows a street leg. The map fills the screen, the turn is at the top and the
/// trip's bar at the bottom. It draws the trip's own fixes: no second location feed.
struct FollowPanel<Notes: View, Tools: View, Bar: View>: View {
    let trips: TripSession
    let metric: Bool
    @ViewBuilder let notes: Notes
    @ViewBuilder let tools: Tools
    @ViewBuilder let bar: Bar
    @State private var camera = MapCameraPosition.automatic
    /// Where the arrow is drawn. It moves with the camera, so the two glide together between fixes.
    @State private var rider: Spot?
    @State private var compass = MapHeading()
    @State private var height: CGFloat = 0
    /// The map reaches the screen's edges, so what it keeps clear starts from there: the status bar and the home bar.
    @State private var edges = EdgeInsets()
    @State private var top: CGFloat = 0
    @State private var bottom: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var follower: RouteFollower? { trips.follower }
    private var here: Spot? { trips.guide?.fix?.spot }
    /// On the line while matched to it, as the done part of the line is.
    private var place: Spot? {
        guard let follower, follower.phase == .following else { return here }
        return follower.index.spot(at: follower.along)
    }
    private var covered: CGFloat { FollowCamera.covered(height: height, banner: top, bottom: bottom + FollowCamera.controlsHeight) }

    var body: some View {
        ZStack {
            map.ignoresSafeArea()
            VStack(spacing: 0) {
                heads.layoutPriority(1)
                Spacer(minLength: 0)
                controls.padding(.horizontal, 12).padding(.bottom, 10)
                // Its words are never squeezed. What is above it scrolls instead.
                bar.fixedSize(horizontal: false, vertical: true).layoutPriority(2)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottom = $0 }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { edges = $0 }
        .onChange(of: covered) { follow(animated: false) }
        .onChange(of: trips.guide?.fix?.time) { follow() }
        .onChange(of: trips.followed) { follow(animated: false) }
        .onAppear { follow(animated: false) }
    }

    /// The banner and anything that needs the rider. It scrolls only when large text makes it taller than the room.
    private var heads: some View {
        ViewThatFits(in: .vertical) {
            words
            ScrollView { words }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            TurnBanner(trips: trips, metric: metric)
            notes
        }
        .padding(.horizontal, 12).padding(.top, 8)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { top = $0 }
    }

    // MARK: Map

    private var map: some View {
        Map(position: $camera) {
            ahead
            if let route = trips.followed { current(route) }
            if follower?.phase == .offRoute, trips.recovery.state != .loading, let here, let back = trips.rejoin {
                MapPolyline(coordinates: [here.coordinate, back.spot.coordinate])
                    .stroke(Color.caution, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [1, 10]))
            }
            ForEach(TripMark.marks(trips.guide)) { mark in
                Annotation(mark.name, coordinate: mark.spot.coordinate) { TripMarkView(symbol: mark.symbol) }
            }
            if let rider {
                Annotation("Your position", coordinate: rider.coordinate) {
                    RiderArrow(direction: FollowCamera.direction(follower, fix: trips.guide?.fix), compass: compass)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        // The turn banner covers the compass's corner, and Recenter already turns the map back.
        .mapControls {}
        .onMapCameraChange(frequency: .continuous) { compass.heading = $0.camera.heading }
        // MapKit moves its logo and Legal link above what covers the bottom (Screens M6).
        .safeAreaPadding(.bottom, edges.bottom + bottom + FollowCamera.controlsHeight)
        .safeAreaPadding(.top, edges.top + covered)
        .accessibilityLabel("Map of your route")
    }

    /// The legs after this one, thin and quiet.
    @MapContentBuilder private var ahead: some MapContent {
        if let guide = trips.guide {
            ForEach(guide.legs.dropFirst(guide.index + 1).filter { !path($0).isEmpty }, id: \.id) { leg in
                MapPolyline(coordinates: path(leg).map(\.coordinate))
                    .stroke(Color.quiet.opacity(0.55), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func path(_ leg: TripLeg) -> [Spot] {
        // A line the live feed swapped in has no track of its own.
        if let ride = leg.ride { return ride.swapped ? [] : ride.path }
        return trips.routes[leg.id]?.path ?? []
    }

    /// The accepted line: the part done faded, the part ahead thick with a dark edge, the next turn picked out in white.
    @MapContentBuilder private func current(_ route: FrozenRoute) -> some MapContent {
        let index = follower?.index ?? RouteIndex(route.path)
        let along = follower?.along ?? 0
        let left = index.slice(from: along, to: index.length).map(\.coordinate)
        if along > 0 {
            MapPolyline(coordinates: index.slice(from: 0, to: along).map(\.coordinate))
                .stroke(Color.quiet.opacity(0.35), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
        }
        MapPolyline(coordinates: left).stroke(Color.road, style: StrokeStyle(lineWidth: 15, lineCap: .round, lineJoin: .round))
        MapPolyline(coordinates: left)
            .stroke(Color.ember, style: StrokeStyle(lineWidth: route.walking ? 7 : 10, lineCap: .round, lineJoin: .round,
                                                    dash: route.walking ? [1, 11] : []))
        if trips.state.phase == .turn, let cue = follower?.next, cue.turn != .arrive, cue.turn != .straight {
            MapPolyline(coordinates: index.slice(from: max(along, cue.along - 18), to: min(index.length, cue.along + 22)).map(\.coordinate))
                .stroke(Color.ink, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
        }
    }

    /// Follows the rider until they move the map. Recenter returns to it.
    private func follow(animated: Bool = true) {
        let spot = place
        // One fix a second: the arrow and the map take that second to get there, so they never stop and start.
        let glide: Animation? = animated && !reduceMotion && rider != nil ? .linear(duration: 1) : nil
        withAnimation(glide) { rider = spot }
        guard !camera.positionedByUser, let center = spot ?? trips.followed?.path.first else { return }
        let next = MapCamera(centerCoordinate: center.coordinate, distance: FollowCamera.distance(toNext: follower?.toNext),
                             heading: follower.map(FollowCamera.heading) ?? 0, pitch: 0)
        withAnimation(glide) { camera = .camera(next) }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 10) {
            if camera.positionedByUser {
                Button {
                    camera = .automatic
                    follow(animated: false)
                } label: {
                    Label("Recenter", systemImage: "location.north.fill").font(.headline).foregroundStyle(Color.ink)
                        .padding(.horizontal, 16).frame(minHeight: 48).background(Color.surface, in: Capsule())
                }
                .buttonStyle(PressStyle())
            }
            Spacer(minLength: 0)
            Button { trips.setVoice(!trips.voice.on) } label: {
                MapButtonLabel(icon: trips.voice.on ? "speaker.wave.2.fill" : "speaker.slash.fill")
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(trips.voice.on ? "Mute turns" : "Unmute turns").accessibilityIdentifier("muteTurns")
            tools
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// A round button on the map, solid so it reads over any street.
struct MapButtonLabel: View {
    let icon: String

    var body: some View {
        Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(Color.ink)
            .frame(width: 48, height: 48).background(Color.surface, in: Circle()).contentShape(Circle())
    }
}

/// Which way up the map is. Its own object, so a moving map redraws the arrow and not every line.
@MainActor @Observable
final class MapHeading { var heading = 0.0 }

/// The rider: an arrow the way they are going, or a plain dot while no direction is known.
struct RiderArrow: View {
    let direction: Double?
    let compass: MapHeading

    var body: some View {
        ZStack {
            Circle().fill(Color.ink).frame(width: 38, height: 38).shadow(color: Color.shadowInk.opacity(0.6), radius: 4, y: 1)
            if let direction {
                Image(systemName: "location.north.fill").font(.system(size: 21, weight: .black)).foregroundStyle(Color.road)
                    .rotationEffect(.degrees(direction - compass.heading))
            } else {
                Circle().fill(Color.road).frame(width: 16, height: 16)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A stop or the end of the trip, named on the map.
struct TripMark: Identifiable, Equatable {
    let id: Int
    let name: String
    let spot: Spot
    let symbol: String

    /// Every stop still ahead, in order, then the destination.
    @MainActor static func marks(_ guide: TripGuide?) -> [TripMark] {
        guard let guide else { return [] }
        var marks: [TripMark] = []
        func add(_ name: String, _ spot: Spot, _ symbol: String) {
            // One name where a change keeps the rider in the same station.
            guard !name.isEmpty, marks.last?.name != name else { return }
            marks.append(TripMark(id: marks.count, name: name, spot: spot, symbol: symbol))
        }
        for leg in guide.legs[guide.index...] {
            guard let ride = leg.ride else { continue }
            add(ride.from.name, ride.from.spot, leg.symbol)
            add(ride.to.name, ride.to.spot, leg.symbol)
        }
        if let last = guide.legs.last, last.ride == nil { add(guide.destination, last.end, "flag.fill") }
        return marks
    }
}

private struct TripMarkView: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(Color.road)
            .frame(width: 28, height: 28).background(Color.ink, in: Circle())
            .overlay(Circle().stroke(Color.road, lineWidth: 2))
    }
}
