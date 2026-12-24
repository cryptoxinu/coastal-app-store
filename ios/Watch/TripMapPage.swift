import MapKit
import SwiftUI

/// The way ahead on the whole screen, one turn of the Digital Crown below the next turn. The way ahead is up, the
/// rider sits low, and the next turn stays in the corner. Without a position, or dimmed, it is the turn page.
struct TripMapPage: View {
    let nav: WatchNav
    let accent: Color
    let dimmed: Bool

    var body: some View {
        TimelineView(.explicit(nav.redraws(from: .now))) { context in
            if !dimmed, nav.isFresh(at: context.date), let course = nav.course {
                map(course, turn: nav.nextTurn(at: context.date))
            } else {
                NavigationFace(face: nav.face(at: context.date), accent: accent, dimmed: dimmed)
            }
        }
    }

    /// The street-level view, in meters from the camera to the ground.
    private static let height: CLLocationDistance = 760
    /// The rider sits this far below the middle, so most of the screen is the way ahead.
    private static let lookAhead: CLLocationDistance = 90
    /// Orange on a white accent, so the route never looks like a street.
    private var route: Color { accent == .white ? WatchAccent.orange.color : accent }

    private func map(_ course: WatchNav.Course, turn: WatchNav.Turn?) -> some View {
        let here = course.ahead.first.map(Self.coordinate) ?? CLLocationCoordinate2D()
        let camera = MapCamera(centerCoordinate: Self.move(here, meters: Self.lookAhead, degrees: course.heading),
                               distance: Self.height, heading: course.heading)
        return GeometryReader { geometry in
            let scale = geometry.size.width / 162
            Map(position: .constant(.camera(camera)), interactionModes: []) {
                MapPolyline(coordinates: course.passed.map(Self.coordinate)).stroke(.gray, lineWidth: 6)
                MapPolyline(coordinates: course.ahead.map(Self.coordinate)).stroke(.black, lineWidth: 13)
                MapPolyline(coordinates: course.ahead.map(Self.coordinate)).stroke(route, lineWidth: 9)
                Annotation("", coordinate: here, anchor: .center) {
                    // The map turns with the way, so the arrow always points up.
                    Image(systemName: "location.north.fill").font(.system(size: 26 * scale, weight: .bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black, radius: 1).shadow(color: .black, radius: 3)
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            .overlay(alignment: .topLeading) {
                if let turn {
                    TurnCorner(turn: turn, scale: scale * 1.15, color: turn.near ? .black : .white)
                        .padding(.horizontal, 8 * scale).padding(.vertical, 5 * scale)
                        .background(turn.near ? route : Color.black.opacity(0.75), in: Capsule())
                        // Level with the clock, clear of the way ahead.
                        .frame(maxWidth: 106 * scale, alignment: .leading)
                        .padding(.leading, 8 * scale).padding(.top, 7 * scale)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Map")
        .accessibilityValue(turn?.spoken ?? "")
        .accessibilityIdentifier("navMap")
    }

    private static func coordinate(_ point: WatchNav.Point) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon)
    }

    private static func move(_ from: CLLocationCoordinate2D, meters: Double, degrees: Double) -> CLLocationCoordinate2D {
        let angle = degrees * .pi / 180
        return CLLocationCoordinate2D(latitude: from.latitude + meters * cos(angle) / 110_540,
                                      longitude: from.longitude + meters * sin(angle) / (111_320 * cos(from.latitude * .pi / 180)))
    }
}
