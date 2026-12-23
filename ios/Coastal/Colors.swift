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

/// A neutral fallback until the board reports a model.
struct BoardSilhouette: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 300, y: size.height / 200)
            context.translateBy(x: 150, y: 100)
            context.rotate(by: .degrees(-24))
            for x: CGFloat in [-110, 110] {
                context.fill(Path(roundedRect: CGRect(x: x - 4, y: -40, width: 8, height: 80), cornerRadius: 4), with: .color(.bearing))
                for y: CGFloat in [-33, 33] {
                    let tire = Path(roundedRect: CGRect(x: x - 14, y: y - 9, width: 28, height: 18), cornerRadius: 5)
                    context.fill(tire, with: .linearGradient(Gradient(colors: [.hub, .bearing, .shadowInk]),
                        startPoint: CGPoint(x: x - 14, y: y), endPoint: CGPoint(x: x + 14, y: y)))
                    context.stroke(tire, with: .color(.quiet.opacity(0.6)), lineWidth: 1)
                }
            }
            let deck = Path(roundedRect: CGRect(x: -130, y: -30, width: 260, height: 60), cornerRadius: 19)
            context.fill(deck, with: .linearGradient(Gradient(colors: [.steel, .raised, .hub]),
                startPoint: CGPoint(x: -130, y: -30), endPoint: CGPoint(x: 130, y: 30)))
            context.stroke(deck, with: .color(.quiet), lineWidth: 1.5)
            for x: CGFloat in [-116, -104, 104, 116] {
                for y: CGFloat in [-10, 10] {
                    context.fill(Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)), with: .color(.bearing))
                }
            }
        }.aspectRatio(1.5, contentMode: .fit)
    }
}
