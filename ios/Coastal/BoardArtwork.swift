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

/// Where a wheel sits on the orange camo pictures, in their 700-unit coordinate system. `tools/art/render.py` prints
/// these numbers from the camera. Axle.kt holds the same ones.
private struct Axle {
    let x, y, scale: CGFloat
    let near: Bool
    /// The middle of the big pulley. Only the underside shows it.
    var pulley: CGPoint?

    static let camoTop = [
        Axle(x: 495.3, y: 84.1, scale: 0.967, near: false),
        Axle(x: 630.2, y: 227.5, scale: 0.965, near: true),
        Axle(x: 103.7, y: 229.7, scale: 1.0, near: false),
        Axle(x: 229.6, y: 383.4, scale: 1.0, near: true)
    ]
    static let camoBottom = [
        Axle(x: 511.9, y: 60.5, scale: 0.978, near: false),
        Axle(x: 625.9, y: 245.4, scale: 0.977, near: true),
        Axle(x: 104.7, y: 211.3, scale: 1.0, near: false, pulley: CGPoint(x: 120.9, y: 241.2)),
        Axle(x: 209.7, y: 404.8, scale: 1.0, near: true, pulley: CGPoint(x: 192.7, y: 373.5))
    ]

    /// The wheel is a white picture times its color, with the core and highlights on top.
    func drawWheel(on canvas: GraphicsContext, side: String, setup: Setup, tint: Color) {
        let size = min(1.08, max(0.63, CGFloat(setup.diameter) / 105))
        let name = "Look-wheel-\(side)-\(near ? "near" : "far")"
        let spot = place(CGPoint(x: x, y: y), 176 * scale * size)
        var tire = canvas
        tire.addFilter(.colorMultiply(tint))
        tire.draw(Image(name), in: spot)
        canvas.draw(Image(name + "-core"), in: spot)
    }

    func drawPulley(on canvas: GraphicsContext, teeth: Int) {
        guard let pulley else { return }
        var metal = canvas
        metal.addFilter(.colorMultiply(.pulley(teeth)))
        metal.draw(Image("Look-pulley"), in: place(pulley, 92 * scale * CGFloat(teeth) / 68))
    }

    private func place(_ center: CGPoint, _ side: CGFloat) -> CGRect {
        CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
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
                BoardPicture.image("Board-\(model.artwork)-\(underside ? "under" : "top")").resizable().scaledToFit()
            } else {
                BoardSilhouette()
            }
        }
        .aspectRatio(1.5, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// Drawn from the back to the front, so the deck and the trucks cover the right part of each wheel.
    private var camo: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 700, y: size.height / (700 * 2 / 3))
            let all = CGRect(x: 0, y: 0, width: 700, height: 700 * 2 / 3)
            let side = underside ? "under" : "top"
            let axles = underside ? Axle.camoBottom : Axle.camoTop
            let deck = Image("Look-orange-camo-\(side)")
            if underside { context.draw(deck, in: all) }
            for near in [false, true] {
                if near { context.draw(Image("Look-orange-camo-\(side)-trucks"), in: all) }
                for axle in axles where axle.near == near {
                    // The near pulley is behind its wheel. The far one is in front.
                    if near { axle.drawPulley(on: context, teeth: setup.teeth) }
                    axle.drawWheel(on: context, side: side, setup: setup, tint: .wheel(color))
                    if !near { axle.drawPulley(on: context, teeth: setup.teeth) }
                }
            }
            if !underside { context.draw(deck, in: all) }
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
