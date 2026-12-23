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

/// A neutral deck and two trucks, independent of the model artwork.
struct BoardSilhouette: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 300, y: size.height / 200)
            context.translateBy(x: 150, y: 100)
            context.rotate(by: .degrees(-24))
            for x in [-80, 80] {
                for y in [-39, 27] {
                    let wheel = CGRect(x: x - 14, y: y, width: 28, height: 12)
                    context.fill(Path(roundedRect: wheel, cornerRadius: 4), with: .color(.bearing))
                }
            }
            let deck = Path(roundedRect: CGRect(x: -133, y: -32, width: 266, height: 64), cornerRadius: 32)
            context.fill(deck, with: .color(.raised))
            context.stroke(deck, with: .color(.quiet), lineWidth: 1.5)
            for x in [-88, -72, 72, 88] {
                for y in [-10, 10] {
                    context.fill(Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)), with: .color(.bearing))
                }
            }
        }.aspectRatio(1.5, contentMode: .fit)
    }
}
