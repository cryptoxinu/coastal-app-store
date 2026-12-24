import SwiftUI

/// The Watch's own turn arrows: one stem, one head and one weight for every maneuver, heavy enough to read on a shaking
/// wrist. SF Symbols mixes thin chevrons with bent arrows, which look unlike each other at a glance.
struct TurnArrow: Shape {
    let maneuver: WatchNav.Maneuver

    // Shares of the side.
    private static let stem: CGFloat = 0.155
    private static let headHalf: CGFloat = 0.215
    private static let headLength: CGFloat = 0.27
    private static let headCorner: CGFloat = 0.05

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let drawn = maneuver.shape == .arrive ? Self.pin(side) : maneuver.roundabout ? roundabout(side) : arrow(side)
        // Drawn for the right. The left is its mirror.
        return drawn.applying(maneuver.left ? CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: side, ty: 0) : .identity)
            .applying(CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2))
    }

    private func arrow(_ side: CGFloat) -> Path {
        switch maneuver.shape {
        case .straight, .arrive: Self.arrow([(0.5, 0.97), (0.5, 0.31)], corner: 0.1, degrees: 0, side)
        case .slight: Self.arrow([(0.33, 0.97), (0.33, 0.62), (0.65, 0.30)], corner: 0.18, degrees: 45, side)
        case .turn: Self.arrow([(0.24, 0.97), (0.24, 0.37), (0.68, 0.37)], corner: 0.16, degrees: 90, side)
        case .sharp: Self.arrow([(0.26, 0.97), (0.26, 0.13), (0.67, 0.54)], corner: 0.07, degrees: 135, side)
        case .uTurn: Self.arrow([(0.75, 0.97), (0.75, 0.10), (0.27, 0.10), (0.27, 0.62)], corner: 0.235, degrees: 180, side)
        }
    }

    /// A ring with the way in at the bottom and the way out as the arrow.
    private func roundabout(_ side: CGFloat) -> Path {
        let (x, y, degrees): (CGFloat, CGFloat, Double) = switch maneuver.shape {
        case .slight: (0.42, 0.56, 45)
        case .turn: (0.36, 0.45, 90)
        case .sharp: (0.32, 0.33, 135)
        default: (0.5, 0.60, 0)
        }
        let radius: CGFloat = 0.17, half: CGFloat = 0.055
        // A way out that turns back needs room between its head and the way in.
        let length: CGFloat = maneuver.shape == .sharp ? 0.26 : 0.12
        let out = Self.direction(degrees)
        func ring(_ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: (x - radius) * side, y: (y - radius) * side, width: 2 * radius * side, height: 2 * radius * side))
        }
        let way = Self.arrow([(x + out.x * radius, y + out.y * radius), (x + out.x * (radius + length), y + out.y * (radius + length))],
                             corner: 0.05, degrees: degrees, side)
        let entry = Path(CGRect(x: (x - Self.stem / 2) * side, y: (y + radius) * side, width: Self.stem * side,
                                height: (0.97 - y - radius) * side))
        return ring(radius + half).union(way).union(entry).subtracting(ring(radius - half))
    }

    private static func direction(_ degrees: Double) -> CGPoint {
        CGPoint(x: sin(degrees * .pi / 180), y: -cos(degrees * .pi / 180))
    }

    /// The stem through `points`, its bends rounded, with the head past the last one.
    private static func arrow(_ points: [(CGFloat, CGFloat)], corner: CGFloat, degrees: Double, _ side: CGFloat) -> Path {
        let points = points.map { CGPoint(x: $0.0 * side, y: $0.1 * side) }
        guard let first = points.first, let end = points.last else { return Path() }
        var line = Path()
        line.move(to: first)
        for (bend, next) in zip(points.dropFirst(), points.dropFirst(2)) {
            line.addArc(tangent1End: bend, tangent2End: next, radius: corner * side)
        }
        line.addLine(to: end)

        let forward = direction(degrees), round = headCorner * side
        let half = headHalf * side - round, length = headLength * side - round
        var head = Path()
        head.move(to: CGPoint(x: end.x + forward.x * length, y: end.y + forward.y * length))
        head.addLine(to: CGPoint(x: end.x - forward.y * half, y: end.y + forward.x * half))
        head.addLine(to: CGPoint(x: end.x + forward.y * half, y: end.y - forward.x * half))
        head.closeSubpath()
        return line.strokedPath(StrokeStyle(lineWidth: stem * side, lineJoin: .round))
            .union(head)
            .union(head.strokedPath(StrokeStyle(lineWidth: 2 * round, lineJoin: .round)))
    }

    private static func pin(_ side: CGFloat) -> Path {
        let center = CGPoint(x: 0.5 * side, y: 0.36 * side), radius = 0.31 * side
        func circle(_ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        }
        // The point's sides leave the circle where they touch it.
        let tip = CGPoint(x: center.x, y: 0.97 * side)
        let touch = acos(radius / (tip.y - center.y))
        var point = Path()
        point.move(to: tip)
        point.addLine(to: CGPoint(x: center.x - radius * sin(touch), y: center.y + radius * cos(touch)))
        point.addLine(to: CGPoint(x: center.x + radius * sin(touch), y: center.y + radius * cos(touch)))
        point.closeSubpath()
        return circle(radius).union(point).subtracting(circle(0.12 * side))
    }
}
