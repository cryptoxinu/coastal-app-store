import Accessibility
import Charts
import SwiftUI

/// Heart rate over the ride. Dragging reads any moment, with the speed at that moment, so a spike can be
/// read against what the board was doing. Shown only for rides with Watch heart rate.
struct HeartRateChart: View {
    let heart: RideHeartRate
    let prefs: Preferences
    /// The map's colors. Nil without a route to color.
    let scale: RouteScale?
    @State private var selection: Double?
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 130

    private static let heartColor = Color(red: 1, green: 0.33, blue: 0.38)

    private var domain: ClosedRange<Double> {
        let minutes = heart.points.map(\.minutes)
        let low = minutes.min() ?? 0
        return low...max(low + 1, minutes.max() ?? 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChartHeader(title: scale == nil ? "Heart rate, bpm" : nil, readout: selected.map(readout), scale: scale, prefs: prefs)
            Chart {
                ForEach(heart.points) { point in
                    LineMark(x: .value("Minutes", point.minutes), y: .value("Heart rate", point.bpm))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Self.heartColor)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                RuleMark(y: .value("Average", heart.average))
                    .foregroundStyle(Color.ink.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Avg \(heart.average)").font(.caption2).foregroundStyle(Color.quiet)
                    }
                ForEach(Array(heart.peaks.enumerated()), id: \.offset) { _, peak in
                    PointMark(x: .value("Minutes", peak.minutes), y: .value("Heart rate", peak.bpm))
                        .symbol(.diamond)
                        .foregroundStyle(Color.ink)
                        .annotation(position: .top) {
                            Text("\(peak.bpm)").font(.caption2.bold()).monospacedDigit()
                        }
                }
                if let selection { RuleMark(x: .value("Minutes", selection)).foregroundStyle(Color.ink.opacity(0.6)) }
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: max(0, heart.minimum - 8)...(heart.maximum + 12))
            .chartXSelection(value: $selection)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisValueLabel { if let minutes = value.as(Double.self) { Text("\(Int(minutes)) min").fixedSize() } }
                }
            }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
            .frame(height: height)
            .accessibilityChartDescriptor(HeartRateDescriptor(heart: heart, prefs: prefs))
            .accessibilityIdentifier("heartRateChart")
            Text(heart.insight(prefs)).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("heartRateInsight")
        }
    }

    private var selected: RideHeartRate.Point? {
        guard let selection else { return nil }
        return heart.points.min { abs($0.minutes - selection) < abs($1.minutes - selection) }
    }

    private func readout(_ point: RideHeartRate.Point) -> String {
        var parts = ["\(Int(point.minutes)) min", "\(point.bpm) bpm"]
        if let mph = point.mph { parts.append("\(prefs.number(mph)) \(prefs.speedUnit)") }
        return parts.joined(separator: " · ")
    }
}

/// Audio graph and VoiceOver summary for heart rate against time.
struct HeartRateDescriptor: AXChartDescriptorRepresentable {
    let heart: RideHeartRate
    let prefs: Preferences

    func makeChartDescriptor() -> AXChartDescriptor {
        let minutes = heart.points.map(\.minutes)
        let low = minutes.min() ?? 0
        let x = AXNumericDataAxisDescriptor(title: "Minutes", range: low...max(low + 1, minutes.max() ?? 1),
                                            gridlinePositions: []) { "\(Int($0)) min" }
        let y = AXNumericDataAxisDescriptor(title: "Heart rate (bpm)",
                                            range: Double(heart.minimum)...Double(max(heart.minimum + 1, heart.maximum)),
                                            gridlinePositions: [Double(heart.average)]) { "\(Int($0)) bpm" }
        let series = AXDataSeriesDescriptor(name: "Heart rate", isContinuous: true,
                                            dataPoints: heart.points.map { AXDataPoint(x: $0.minutes, y: Double($0.bpm)) })
        return AXChartDescriptor(title: "Heart rate over the ride", summary: heart.summary(prefs), xAxis: x, yAxis: y,
                                 additionalAxes: [], series: [series])
    }
}
