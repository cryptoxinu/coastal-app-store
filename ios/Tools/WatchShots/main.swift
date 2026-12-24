import SwiftUI
import WidgetKit

// Every complication in the states a rider meets, at the sizes watchOS gives them on the smallest and largest Watch.
let now = Date.now
let folder = URL(fileURLWithPath: CommandLine.arguments[1])

func summary(_ change: (inout WatchComplication) -> Void = { _ in }) -> WatchComplication {
    var copy = WatchComplication(battery: 82, range: "6.8", odometer: "327.4", unit: "mi", asOf: now, riding: false, accent: .orange, focus: .battery)
    change(&copy)
    return copy
}

let states: [(String, WatchComplication?)] = [
    ("Now", summary()),
    ("Riding, range", summary { $0.riding = true; $0.focus = .range; $0.accent = .mint }),
    ("Low", summary { $0.battery = 9; $0.range = "0.4" }),
    ("9 h old", summary { $0.asOf = now.addingTimeInterval(-9 * 3600) }),
    ("3 d old, odometer", summary { $0.asOf = now.addingTimeInterval(-3 * 86400); $0.focus = .odometer }),
    ("No range yet", summary { $0.range = nil }),
    ("No range, range chosen", summary { $0.range = nil; $0.focus = .range }),
    ("Long, metric", summary { $0.battery = 100; $0.range = "22.4"; $0.odometer = "12,345.6"; $0.unit = "km"; $0.focus = .odometer }),
    ("Never read", nil),
]

@MainActor func row(_ name: String, _ value: WatchComplication?, _ circle: CGFloat, _ wide: CGSize) -> some View {
    let entry = BoardEntry(date: now, summary: value, relevance: nil)
    return HStack(spacing: 12) {
        Text(name).font(.system(size: 11)).foregroundStyle(.gray).frame(width: 90, alignment: .leading)
        BoardComplicationView(entry: entry, drawn: .accessoryCircular).frame(width: circle, height: circle).background(.black)
        BoardComplicationView(entry: entry, drawn: .accessoryRectangular).frame(width: wide.width, height: wide.height)
            .background(.black, in: RoundedRectangle(cornerRadius: 8))
        BoardComplicationView(entry: entry, drawn: .accessoryInline).font(.system(size: 14)).frame(width: 170, alignment: .leading)
    }
}

@MainActor func save(_ name: String, _ circle: CGFloat, _ wide: CGSize, text: DynamicTypeSize = .large) {
    let sheet = VStack(alignment: .leading, spacing: 8) {
        ForEach(states, id: \.0) { row($0.0, $0.1, circle, wide) }
    }
    .foregroundStyle(.white).padding(16).background(Color(white: 0.2))
    .environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, text)
    let renderer = ImageRenderer(content: sheet)
    renderer.scale = 2
    guard let data = renderer.uiImage?.pngData() else { fatalError("No image for \(name)") }
    try! data.write(to: folder.appending(path: name + ".png"))
}

/// Every arrow of the turn page, large and as small as "then" and the corner of the other pages.
@MainActor func saveArrows() {
    let shapes = WatchNav.Maneuver.Shape.allCases
    let sheet = VStack(spacing: 12) {
        ForEach([false, true], id: \.self) { left in
            HStack(spacing: 12) {
                ForEach(shapes, id: \.self) { shape in
                    TurnArrow(maneuver: .init(shape, left: left)).frame(width: 80, height: 80)
                }
            }
        }
        HStack(spacing: 12) {
            ForEach(shapes.prefix(4), id: \.self) { shape in
                TurnArrow(maneuver: .init(shape, left: true, roundabout: true)).frame(width: 80, height: 80)
            }
            ForEach(shapes.prefix(5), id: \.self) { TurnArrow(maneuver: .init($0)).frame(width: 17, height: 17) }
        }
    }
    .foregroundStyle(.white).padding(16).background(.black)
    let renderer = ImageRenderer(content: sheet)
    renderer.scale = 2
    guard let data = renderer.uiImage?.pngData() else { fatalError("No image for the arrows") }
    try! data.write(to: folder.appending(path: "arrows.png"))
}

MainActor.assumeIsolated {
    saveArrows()
    save("complications-40mm", 42, CGSize(width: 150, height: 47))
    save("complications-49mm", 50, CGSize(width: 183, height: 58))
    save("complications-40mm-large-text", 42, CGSize(width: 150, height: 47), text: .accessibility1)
}
