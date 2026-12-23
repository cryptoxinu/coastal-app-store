import SwiftUI

extension BoardModel {
    /// Model key shared with the widget.
    /// The Dual shares the Dual+ outline: the two look the same from outside.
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

struct BoardArtwork: View {
    let setup: Setup
    let underside: Bool
    var look: BoardLook = .stock
    var color: WheelColor = .charcoal

    var body: some View {
        Group {
            if case let .photo(id) = look, !underside, let image = BoardPhoto.image(id) {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                BoardSilhouette(model: setup.model?.artwork, underside: underside,
                                camo: look == .finish(.orangeCamo) && setup.model?.shape == .mini,
                                wheel: setup.stock ? nil : color, diameter: setup.diameter, teeth: setup.teeth)
            }
        }
        .aspectRatio(1.5, contentMode: .fit)
        .accessibilityHidden(true)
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
