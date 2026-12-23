import SwiftUI

enum WheelColor: String, Codable, CaseIterable, Sendable {
    case charcoal, orange, ivory, crimson, blue, teal, violet, yellow
}

extension Color {
    private static func rgb(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }

    static let road = rgb(0x0C0D0F)
    static let surface = rgb(0x1B1C1E)
    static let raised = rgb(0x26282B)
    static let ink = rgb(0xFFFFFF)
    static let line = ink.opacity(0.08)
    static let quiet = rgb(0xB3B3B3)
    static let ember = rgb(0xFF671D)
    static let onEmber = rgb(0)
    static let charge = rgb(0x00C7BE)
    static let caution = rgb(0xFFD60A)
    static let stop = rgb(0xFF453A)

    static let shadowInk = rgb(0)
    static let elevation = rgb(0x8CB3FF)
    static let flare = rgb(0xFF9E40)
    static let axle = rgb(0x474747)
    static let hub = rgb(0x1F1F1F)
    static let bearing = rgb(0x8C8C8C)
    static let brass = rgb(0xD69E4F)
    static let steel = rgb(0x4A4A4A)
    static let redPulley = rgb(0xD10E1C)

    static func wheel(_ color: WheelColor) -> Color {
        switch color {
        case .charcoal: rgb(0x3B3B3B)
        case .orange: .ember
        case .ivory: rgb(0xF5ECDD)
        case .crimson: rgb(0xDF2747)
        case .blue: rgb(0x3E90EA)
        case .teal: .charge
        case .violet: rgb(0x9166E6)
        case .yellow: .caution
        }
    }

    static func pulley(_ teeth: Int) -> Color {
        switch teeth {
        case 56: .steel
        case 68: .redPulley
        default: .brass
        }
    }
}

/// Drawn in deck coordinates so the same outline works on iPhone, in widgets and in Coastal Check.
struct BoardSilhouette: View {
    var model: String?
    var underside = false
    var camo = false
    var wheel: WheelColor?
    var diameter = 80
    var teeth = 56

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 300, y: size.height / 200)
            context.translateBy(x: 150, y: 100)
            context.rotate(by: .degrees(-24))
            let mini = model?.hasPrefix("mini") == true
            let half: CGFloat = mini ? 115 : 130
            let width: CGFloat = mini ? 38 : 30
            let truck = half - (mini ? 34 : 20)
            let deck = Path(roundedRect: CGRect(x: -half, y: -width, width: half * 2, height: width * 2),
                            cornerRadius: mini ? 28 : 19)
            let stock: WheelColor = ["mini-s", "plus", "dual-plus"].contains(model ?? "") ? .orange : .charcoal
            let tint = Color.wheel(wheel ?? stock)
            let radius = min(21, max(13, CGFloat(diameter) / 6))
            func trucks() {
                for x in [-truck, truck] {
                    context.fill(Path(roundedRect: CGRect(x: x-4, y: -40, width: 8, height: 80), cornerRadius: 4), with: .color(.bearing))
                    for y in [-(width+3), width+3] {
                        let tire = Path(roundedRect: CGRect(x: x-radius, y: y-9, width: 2*radius, height: 18), cornerRadius: 5)
                        context.fill(tire, with: .linearGradient(Gradient(colors: [.hub, tint, tint, .shadowInk]),
                            startPoint: CGPoint(x: x-radius, y: y), endPoint: CGPoint(x: x+radius, y: y)))
                        context.stroke(tire, with: .color(.quiet.opacity(0.6)), lineWidth: 1)
                        if underside && x < 0 {
                            let pulley = CGFloat(teeth) / 3
                            context.fill(Path(CGRect(x: x-pulley/2, y: y < 0 ? y+9 : y-13, width: pulley, height: 4)),
                                         with: .color(.pulley(teeth)))
                        }
                    }
                }
            }
            if !underside { trucks() }
            let wood = underside && (model == "plus" || model == "dual-plus")
            context.fill(deck, with: .linearGradient(Gradient(colors: [wood ? .brass : .steel, .raised, .hub]),
                startPoint: CGPoint(x: -half, y: -width), endPoint: CGPoint(x: half, y: width)))
            if camo {
                var pattern = context
                pattern.clip(to: deck)
                for x in stride(from: -140, through: 120, by: 36) {
                    let y = CGFloat(x.isMultiple(of: 8) ? 16 : -16)
                    pattern.fill(Path(roundedRect: CGRect(x: CGFloat(x), y: y-27, width: 46, height: 35), cornerRadius: 12),
                                 with: .color(y > 0 ? .ember : .bearing))
                }
            }
            context.stroke(deck, with: .color(.quiet), lineWidth: 1.5)
            if underside {
                for rect in [CGRect(x: -truck+12, y: -21, width: 41, height: 42),
                             CGRect(x: -8, y: -22, width: truck-6, height: 44)] {
                    let enclosure = Path(roundedRect: rect, cornerRadius: 9)
                    context.fill(enclosure, with: .color(.road))
                    context.stroke(enclosure, with: .color(.bearing), lineWidth: 1)
                }
                context.fill(Path(ellipseIn: CGRect(x: truck-28, y: -3, width: 6, height: 6)), with: .color(.ember))
                trucks()
            } else {
                for x in [-truck-6, -truck+6, truck-6, truck+6] {
                    for y: CGFloat in [-10, 10] {
                        context.fill(Path(ellipseIn: CGRect(x: x-2, y: y-2, width: 4, height: 4)), with: .color(.bearing))
                    }
                }
                if model != nil {
                    context.fill(Path(CGRect(x: truck-24, y: -width, width: 4, height: 2*width)), with: .color(.ember))
                }
            }
        }.aspectRatio(1.5, contentMode: .fit)
    }
}
