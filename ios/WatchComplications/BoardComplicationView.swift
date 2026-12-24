import SwiftUI
import WidgetKit

struct BoardEntry: TimelineEntry {
    let date: Date
    let summary: WatchComplication?
    let relevance: TimelineEntryRelevance?

    var stale: Bool { summary?.isStale(at: date) ?? true }
}

extension WatchComplication {
    static let sample = WatchComplication(battery: 82, range: "6.8", odometer: "327.4", unit: "mi", asOf: .now,
                                          riding: false, accent: .orange, focus: .battery)

    var focusIcon: String {
        switch focus {
        case .battery: "battery.75percent"
        case .range: "location.north.fill"
        case .odometer: "gauge.with.dots.needle.67percent"
        }
    }
}

struct BoardComplicationView: View {
    let entry: BoardEntry
    /// Set only when drawn outside a watch face, for a picture.
    var drawn: WidgetFamily?
    @Environment(\.widgetFamily) private var current
    @Environment(\.dynamicTypeSize) private var textSize
    private var family: WidgetFamily { drawn ?? current }

    private var tint: Color {
        guard let summary = entry.summary, !entry.stale else { return .gray }
        if summary.isLow { return .red }
        return summary.accent.color
    }

    /// Color alone doesn't survive tinted faces, so stale values also carry their age.
    private var age: String? {
        guard entry.stale, let summary = entry.summary else { return nil }
        return summary.shortAge(at: entry.date)
    }

    private func spoken(_ value: String) -> String {
        value.replacingOccurrences(of: "≈", with: "about ") + (age == nil ? "" : ", last known")
    }

    var body: some View {
        content
            .privacySensitive()
            .widgetAccentable()
            .containerBackground(for: .widget) { Color.black }
    }

    @ViewBuilder
    private var content: some View {
        let summary = entry.summary
        switch family {
        case .accessoryCircular:
            if summary?.focus ?? .battery == .battery {
                Gauge(value: Double(summary?.battery ?? 0), in: 0...100) {
                    if let age { Text(age) } else { Image(systemName: "skateboard") }
                } currentValueLabel: {
                    Text(summary?.battery.map(String.init) ?? WatchComplication.unknown)
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .tint(tint)
                .accessibilityLabel("Board battery")
                .accessibilityValue(summary?.battery.map { spoken("\($0) percent") } ?? "Unavailable")
            } else {
                VStack(spacing: 0) {
                    // The circle doesn't grow with text size, so neither do these. The number leads.
                    Image(systemName: summary?.focusIcon ?? "skateboard").font(.system(size: 10))
                    Text(summary?.focusValue ?? WatchComplication.unknown).font(.system(size: 17, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text(age ?? summary?.focusUnit ?? "").font(.system(size: 10, weight: .medium))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary?.focus.title ?? "Coastal")
                .accessibilityValue(summary?.focusText.map(spoken) ?? "Unavailable")
            }
        case .accessoryCorner:
            Image(systemName: summary?.focusIcon ?? "skateboard")
                .font(.title3)
                .widgetLabel {
                    if summary?.focus ?? .battery == .battery {
                        Gauge(value: Double(summary?.battery ?? 0), in: 0...100) {
                            Text("Battery")
                        } currentValueLabel: {
                            Text([summary?.focusText ?? WatchComplication.unknown, age].compactMap { $0 }.joined(separator: " · "))
                        }
                        .tint(tint)
                    } else {
                        Text(summary.map { [$0.focusText ?? $0.focus.title, age].compactMap { $0 }.joined(separator: " · ") } ?? "Coastal")
                    }
                }
                .accessibilityLabel(summary?.focus.title ?? "Coastal")
                .accessibilityValue(summary?.focusText.map(spoken) ?? "Unavailable")
        case .accessoryInline:
            if let summary {
                Label(summary.inlineText(at: entry.date), systemImage: "skateboard").accessibilityLabel(spoken(summary.spokenText))
            } else {
                Label("Coastal", systemImage: "skateboard")
            }
        default:
            rectangular(summary)
        }
    }

    /// The charge leads, large, with its bar under it. Everything else is one small size. Three lines fit the 40 mm
    /// rectangle; at large text sizes the odometer gives way, never the charge or its age.
    private func rectangular(_ summary: WatchComplication?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if let summary {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "skateboard").font(.footnote.weight(.semibold)).foregroundStyle(tint).accessibilityHidden(true)
                    Text(summary.battery.map { "\($0)%" } ?? WatchComplication.unknown)
                        .font(.system(.title3, design: .rounded).weight(.bold)).monospacedDigit()
                        .foregroundStyle(summary.isLow && !entry.stale ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                        .layoutPriority(1)
                    Spacer(minLength: 4)
                    if let range = summary.range {
                        Text("≈\(range) \(summary.unit)").font(.footnote.weight(.semibold)).monospacedDigit()
                            .minimumScaleFactor(0.55)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary.spokenText)
                // An old charge at large text sizes has room for its age or its bar, and the age matters more.
                if let battery = summary.battery, !(entry.stale && textSize >= .xxxLarge) { ChargeBar(percent: battery, tint: tint) }
                if entry.stale || textSize < .xxxLarge {
                    Text(entry.stale ? summary.lastRead(at: entry.date) : summary.odometer.map { "Stock odometer \($0) \(summary.unit)" } ?? "Odometer not read yet")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Label("Open Coastal", systemImage: "skateboard").font(.body.weight(.semibold))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A thin bar under the charge. The system's own is as thick as the number is tall.
private struct ChargeBar: View {
    let percent: Int
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(tint.opacity(0.3))
                Capsule().fill(tint).frame(width: max(geometry.size.height, geometry.size.width * CGFloat(min(100, max(0, percent))) / 100))
            }
        }
        .frame(height: 5)
        .padding(.vertical, 2)
        .accessibilityHidden(true)
    }
}
