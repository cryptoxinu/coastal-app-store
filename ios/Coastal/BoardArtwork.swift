import SwiftUI

extension BoardModel {
    /// The stem of this model's pictures, `Board-<stem>-top` and `Board-<stem>-under`.
    /// The Dual shares the Dual+ pictures: the two look the same from outside.
    var artwork: String {
        switch self {
        case .dual, .dualPlus: "dual-plus"
        case .plus: "plus"
        case .stealth: "stealth"
        case .miniS: "mini-s"
        case .miniX: "mini-x"
        }
    }
}

/// Installation points are in the two illustrations' 700-unit coordinate system.
/// Each wheel is drawn in axle-local coordinates so the tread and sidewall resize together.
private struct Axle {
    let x, y, angle, radius, depth, width: CGFloat
    let drive: Bool
    let inner: Bool
    init(_ x: CGFloat, _ y: CGFloat, _ angle: CGFloat, _ radius: CGFloat,
         _ depth: CGFloat, _ width: CGFloat, drive: Bool = false, inner: Bool = false) {
        self.x = x; self.y = y; self.angle = angle; self.radius = radius
        self.depth = depth; self.width = width; self.drive = drive; self.inner = inner
    }

    static let camoTop = [
        Axle(218, 399, -43, 72, 47, 50, drive: true),
        Axle(644, 211, -51, 53, 29, 44)
    ]
    static let camoBottom = [
        Axle(519, 63, -59, 44, 24, 39, inner: true),
        Axle(662, 141, -59, 49, 24, 44),
        Axle(108, 274, -52, 53, 33, 46, drive: true, inner: true),
        Axle(275, 399, -50, 61, 32, 53, drive: true)
    ]

    var transform: CGAffineTransform {
        CGAffineTransform(translationX: x, y: y).rotated(by: angle * .pi / 180)
    }

    var cutout: Path {
        let margin: CGFloat = 4
        var hull = Path()
        hull.addRoundedRect(in: CGRect(x: -radius - margin, y: -depth - width - margin,
                                       width: 2 * (radius + margin), height: 2 * (depth + margin) + width),
                            cornerSize: CGSize(width: radius + margin, height: depth + margin))
        return hull.applying(transform)
    }

    func draw(on canvas: GraphicsContext, setup: Setup, tint: Color) {
        var c = canvas
        c.concatenate(transform)
        let scale = min(1.08, max(0.63, CGFloat(setup.diameter) / 105))
        let r = radius * scale
        let d = depth * scale
        let w = width * (0.6 + scale * 0.4)
        func face(_ size: CGFloat, y: CGFloat = 0) -> Path {
            Path(ellipseIn: CGRect(x: -r*size, y: y-d*size, width: r*2*size, height: d*2*size))
        }
        func pulley(at offset: CGFloat) {
            let f = 0.62 * CGFloat(setup.teeth) / 68 / scale
            c.fill(face(f, y: offset), with: .color(Color.pulley(setup.teeth)))
            c.stroke(face(f * 0.97, y: offset), with: .color(.shadowInk.opacity(0.7)),
                     style: StrokeStyle(lineWidth: 3, dash: [1, 2]))
            c.fill(face(f * 0.80, y: offset+1), with: .color(.hub))
        }
        if drive && !inner {
            var backing = c
            let position = -w - 10
            let size = 0.64 * CGFloat(setup.teeth) / (68 * scale)
            backing.fill(face(size, y: position), with: .color(Color.pulley(setup.teeth)))
            backing.stroke(face(size, y: position), with: .color(.shadowInk), style: StrokeStyle(lineWidth: 2, dash: [1, 2]))
        }
        do {
            var tread = Path()
            tread.addRoundedRect(in: CGRect(x: -r, y: -w-d, width: 2*r, height: w+2*d),
                                 cornerSize: CGSize(width: r, height: d))
            c.fill(tread, with: .linearGradient(Gradient(colors: [tint.opacity(0.6), tint, tint, tint]),
                                               startPoint: CGPoint(x: -r, y: 0), endPoint: CGPoint(x: r, y: 0)))
            c.fill(tread, with: .linearGradient(Gradient(colors: [.shadowInk.opacity(0.65), .clear, .ink.opacity(0.24),
                                                                 .clear, .shadowInk.opacity(0.58)]),
                                               startPoint: CGPoint(x: -r, y: 0), endPoint: CGPoint(x: r, y: 0)))
            c.fill(face(1), with: .color(tint))
            c.fill(face(1), with: .linearGradient(Gradient(colors: [.shadowInk.opacity(0.6), .clear, .shadowInk.opacity(0.35)]),
                                                  startPoint: CGPoint(x: 0, y: -d), endPoint: CGPoint(x: 0, y: d)))
            c.stroke(face(0.97), with: .color(.ink.opacity(0.33)), lineWidth: 1.4)
            c.fill(face(0.61), with: .color(.hub))
            c.stroke(face(0.58), with: .color(.ink.opacity(0.3)), lineWidth: 2)
            c.stroke(face(0.76), with: .color(.ink.opacity(0.7)), style: StrokeStyle(lineWidth: 2, dash: [13, 6, 4, 5]))
            c.fill(face(0.34), with: .color(.bearing))
            c.fill(face(0.24), with: .color(.raised))
        }
        if inner {
            if drive { pulley(at: 5) }
            let length: CGFloat = drive ? 36 : 78
            let bar = CGRect(x: -8, y: -2, width: 16, height: length)
            c.fill(Path(roundedRect: bar, cornerRadius: 7),
                   with: .linearGradient(Gradient(colors: [.shadowInk, .axle, .shadowInk]),
                                         startPoint: CGPoint(x: -8, y: 0), endPoint: CGPoint(x: 8, y: 0)))
        }
    }
}

struct BoardArtwork: View {
    let setup: Setup
    let underside: Bool
    var look: BoardLook = .stock
    var color: WheelColor = .charcoal

    var body: some View {
        Group {
            if case let .photo(id) = look, !underside, let image = BoardPhoto.image(id) {
                Image(uiImage: image).resizable().scaledToFit()
            } else if look == .finish(.orangeCamo), setup.model?.shape == .mini {
                camo
            } else if let model = setup.model {
                Image("Board-\(model.artwork)-\(underside ? "under" : "top")").resizable().scaledToFit()
            } else {
                Image(systemName: "skateboard.fill").resizable().scaledToFit().foregroundStyle(Color.quiet).padding(20)
            }
        }
        .aspectRatio(1.5, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private var camo: some View {
        Canvas { context, size in
            let axles = underside ? Axle.camoBottom : Axle.camoTop
            context.scaleBy(x: size.width / 700, y: size.height / (700 * 2 / 3))
            let rect = CGRect(x: 0, y: 0, width: 700, height: 700 * 2 / 3)
            var deck = context
            for axle in axles { deck.clip(to: axle.cutout, options: .inverse) }
            deck.draw(Image(underside ? "Look-orange-camo-under" : "Look-orange-camo-top"), in: rect)
            for axle in axles { axle.draw(on: context, setup: setup, tint: .wheel(color)) }
        }
    }
}

/// Hub-side detail for the configurator. The rim shows the selected number of teeth.
struct HubDetail: View {
    let setup: Setup
    var color: WheelColor = .charcoal
    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: radius / 50, y: radius / 50)
            func ring(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: -r, y: -r, width: r*2, height: r*2)) }
            let edge = CGFloat(setup.teeth) / CGFloat(max(1, setup.diameter))
            let hub = min(44, 42 * edge)
            let paint = Color.wheel(color)
            context.fill(ring(49), with: .color(paint))
            context.fill(ring(49), with: .linearGradient(Gradient(colors: [.ink.opacity(0.35), .clear, .shadowInk.opacity(0.6)]),
                                                         startPoint: .init(x: -30,y: -50), endPoint: .init(x: 18,y: 50)))
            context.stroke(ring(45), with: .color(.ink.opacity(0.38)), lineWidth: 1.8)
            let metal = Color.pulley(setup.teeth)
            context.fill(ring(hub), with: .color(metal))
            var teeth = Path()
            for i in 0..<setup.teeth {
                let a = 2 * CGFloat.pi * CGFloat(i) / CGFloat(setup.teeth)
                teeth.move(to: CGPoint(x: cos(a)*hub, y: sin(a)*hub))
                teeth.addLine(to: CGPoint(x: cos(a)*(hub+3), y: sin(a)*(hub+3)))
            }
            context.stroke(teeth, with: .color(metal), lineWidth: 1.5)
            context.fill(ring(hub * 0.75), with: .color(.hub))
            context.stroke(ring(8), with: .color(.bearing), lineWidth: 4)
            context.fill(ring(6), with: .color(.shadowInk))
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}
