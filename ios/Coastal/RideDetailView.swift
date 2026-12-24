import Accessibility
import Charts
import SwiftUI

struct RideDetail: View {
    let session: BoardSession
    let ride: Ride
    @State private var loaded: LoadedRide?
    @State private var metric = RouteMetric.speed
    @State private var selection: Double?
    @State private var confirmDelete = false
    @State private var routeLeft = false
    @State private var showEvents = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var leadSize: CGFloat = 62
    private var p: Preferences { session.prefs }
    private var demo: Bool { session.demo && ride.source == "demo" }
    private static let mapAnchor = "map"

    var body: some View {
        ScrollViewReader { page in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    map
                    VStack(alignment: .leading, spacing: 20) {
                        header
                        if let loaded {
                            if let layer = layer(loaded.analysis) { along(loaded.analysis, layer: layer) }
                            numbers(loaded.analysis) { event in
                                selection = loaded.analysis.miles(at: event.start).map { $0 * p.conversion }
                                withAnimation { page.scrollTo(Self.mapAnchor, anchor: .top) }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 24)
            }
        }
        .background(Color.road)
        .navigationTitle("Ride").navigationBarTitleDisplayMode(.inline)
        .toolbar { if let loaded, exportable(loaded) != nil || deletable(loaded) { ToolbarItem(placement: .primaryAction) { options(loaded) } } }
        .task(id: "\(ride.id)\(p.metric)\(RideAnalysisCache.generation)\(ride.heartSummary?.count ?? 0)") { await load() }
        .confirmationDialog("Delete this route?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete route", role: .destructive) {
                let deleted = RouteStore.shared.deleteRoute(ride.id)
                RideAnalysisCache.invalidate(ride.id)
                selection = nil
                Task {
                    await load()
                    routeLeft = !deleted
                }
            }
        } message: { Text("Ride stats stay. This can’t be undone.") }
        .alert("Couldn’t delete the whole route", isPresented: $routeLeft) {
            Button("OK", role: .cancel) {}
        } message: { Text("Unlock your iPhone and try again.") }
    }

    private func load() async {
        let result = await RideAnalysisCache.load(ride, demo: demo, metric: p.metric)
        // A newer load replaced this one, for example after a delete.
        guard !Task.isCancelled else { return }
        loaded = result
    }

    // MARK: Sections

    /// The route, edge to edge.
    @ViewBuilder private var map: some View {
        if loaded == nil || loaded?.analysis.hasRoute == true {
            Group {
                if let analysis = loaded?.analysis {
                    RouteMap(analysis: analysis, metric: layer(analysis), highlight: highlighted(analysis)?.coordinate,
                             showEvents: showEvents, prefs: p)
                } else {
                    Color.surface.overlay { ProgressView() }
                }
            }
            .containerRelativeFrame(.vertical) { height, _ in max(260, height * 0.5) }
            .id(Self.mapAnchor)
        } else {
            Text(loaded?.corrupt == true ? "Route couldn’t be read." : "No route saved.")
                .font(.subheadline).foregroundStyle(Color.quiet)
                .padding(.horizontal, 20).padding(.top, 12)
                .accessibilityIdentifier("noRoute")
        }
    }

    /// Distance leads. Time and top speed sit beside it, or under it when they don't fit.
    private var header: some View {
        let time = figure("Time", Self.clock(ride.duration))
        let top = (loaded?.analysis.maxMPH ?? (ride.peak > 0 ? ride.peak : nil)).map { figure("Top speed", "\(p.number($0)) \(p.speedUnit)") }
        return VStack(alignment: .leading, spacing: 4) {
            Text(ride.startText()).font(.subheadline).foregroundStyle(Color.quiet)
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) { distance; time; top }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .lastTextBaseline, spacing: 20) { distance; Spacer(minLength: 0); time; top }
                    VStack(alignment: .leading, spacing: 8) { distance; HStack(spacing: 24) { time; top } }
                }
            }
            if ride.interrupted || loaded?.analysis.partialRoute == true {
                Text(ride.interrupted ? "Partial ride" : "Partial route").font(.subheadline).foregroundStyle(Color.caution)
            }
        }
    }

    private var distance: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(p.rideDistance(ride.miles)).font(.system(size: leadSize, weight: .bold, design: .rounded)).monospacedDigit()
            Text(p.unit).font(.title3.weight(.medium)).foregroundStyle(Color.quiet)
        }
        .lineLimit(1).minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Distance").accessibilityValue("\(p.rideDistance(ride.miles)) \(p.unit)")
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(Color.quiet)
            Text(value).font(.system(.title3, design: .rounded).weight(.semibold)).monospacedDigit()
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title).accessibilityValue(value)
    }

    /// The layer colors the map above and draws the one chart below.
    @ViewBuilder private func along(_ a: RideAnalysis, layer: RouteMetric) -> some View {
        let layers = RouteMetric.layers(a)
        VStack(alignment: .leading, spacing: 12) {
            if layers.count > 1 {
                let picker = Picker("Along the route", selection: $metric) { ForEach(layers) { Text($0.rawValue).tag($0) } }
                    .accessibilityIdentifier("routeMetric")
                // Segments keep one text size, so the largest sizes get a menu.
                if typeSize.isAccessibilitySize { picker.pickerStyle(.menu).tint(Color.ink) } else { picker.pickerStyle(.segmented) }
            }
            if layer == .heartRate {
                if let heart = a.heart {
                    HeartRateChart(heart: heart, prefs: p, scale: heart.mapped ? RouteScale(layer, analysis: a) : nil)
                }
            } else {
                ChartHeader(title: layer == .energy ? "Battery, %" : nil, readout: highlighted(a).map(readout),
                            scale: RouteScale(layer, analysis: a), prefs: p)
                chart(a, layer: layer)
            }
            if layer == .energy && a.hasBoardGap {
                Text("Gray: no board data").font(.footnote).foregroundStyle(Color.quiet)
            }
            if layer == .heartRate && a.hasRoute && a.segments.contains(where: { $0.heartRate == nil }) {
                Text("Gray: no heart rate").font(.footnote).foregroundStyle(Color.quiet)
            }
            if layer == .energy, let hardest = a.hardestSegment, a.segments.count > 2 {
                Button {
                    selection = (hardest.startMeters + hardest.meters / 2) / RideAnalysis.metersPerMile * p.conversion
                } label: {
                    // No rate here: the map marks longer stretches, so its numbers differ.
                    let start = hardest.startMeters / RideAnalysis.metersPerMile
                    Text(start < 0.05 ? "Most energy used at the start" : "Most energy used at \(p.number(start)) \(p.unit)")
                        .font(.subheadline).underline().tapArea()
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows it on the map")
            }
        }
    }

    @ViewBuilder private func chart(_ a: RideAnalysis, layer: RouteMetric) -> some View {
        switch layer {
        case .energy:
            TraceChart(title: "Battery", unit: "%", color: .charge, step: true, area: false,
                       values: a.trace.compactMap { t in t.battery.map { (t.miles * p.conversion, Double($0)) } },
                       distanceUnit: p.unit, selection: $selection)
                .accessibilityIdentifier("batteryChart")
        case .elevation:
            TraceChart(title: "Elevation", unit: p.metric ? "m" : "ft", color: .elevation, step: false, area: true,
                       values: a.trace.compactMap { t in t.altitude.map { (t.miles * p.conversion, p.metric ? $0 : $0 * 3.28084) } },
                       distanceUnit: p.unit, selection: $selection)
                .accessibilityIdentifier("elevationChart")
        case .speed, .heartRate:
            TraceChart(title: "Speed", unit: p.speedUnit, color: .ember, step: false, area: false,
                       values: a.trace.compactMap { t in t.mph.map { (t.miles * p.conversion, $0 * p.conversion) } },
                       distanceUnit: p.unit, selection: $selection)
                .accessibilityIdentifier("speedChart")
        }
    }

    /// Only what this ride has, most useful first. The technical numbers wait under More.
    private func numbers(_ a: RideAnalysis, select: @escaping (RideEvent) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if a.boardMiles >= RouteMetric.shortRide, let average = a.averageMPH {
                RideRow(title: "Average speed", value: "\(p.number(average)) \(p.speedUnit)")
            }
            // The board counts in whole percents, so no change isn't the same as none used.
            if let used = a.batteryUsed { RideRow(title: "Battery used", value: used == 0 ? "Under 1%" : "\(used)%") }
            if let gain = a.elevationGain { RideRow(title: "Climb", value: p.elevation(gain)) }
            if let heart = a.heart {
                RideRow(title: "Average heart rate", value: "\(heart.average) bpm")
                RideRow(title: "Highest heart rate", value: "\(heart.maximum) bpm")
            }
            RideRow(title: "Setup", value: ride.setupTitle)
            if let behavior = a.behavior {
                RideEvents(behavior: behavior, prefs: p, mapped: a.hasRoute, onMap: $showEvents, select: select)
                SpeedBands(behavior: behavior, prefs: p)
            }
            RideDisclosure(title: "More", identifier: "moreStats") {
                RideMoreRows(session: session, ride: ride, analysis: a)
            }
        }
    }

    private func exportable(_ loaded: LoadedRide) -> RideRoute? { loaded.analysis.hasRoute ? loaded.route : nil }
    private func deletable(_ loaded: LoadedRide) -> Bool { !demo && (loaded.route != nil || loaded.corrupt) }

    private func options(_ loaded: LoadedRide) -> some View {
        Menu {
            if let route = exportable(loaded) {
                ShareLink(item: GPXFile(route: route, name: gpxName),
                          preview: SharePreview(gpxName, image: Image(systemName: "map"))) {
                    Label("Export GPX", systemImage: "square.and.arrow.up")
                }
            }
            if deletable(loaded) {
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete route", systemImage: "trash") }
            }
        } label: {
            Label("Route options", systemImage: "ellipsis")
        }
        .accessibilityIdentifier("routeOptions")
    }

    // MARK: Helpers

    /// The chosen layer, or the first this ride has.
    private func layer(_ a: RideAnalysis) -> RouteMetric? {
        let layers = RouteMetric.layers(a)
        return layers.contains(metric) ? metric : layers.first
    }

    private var gpxName: String {
        "Coastal ride " + ride.start.localDay()
    }

    static func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    private func highlighted(_ a: RideAnalysis) -> TracePoint? {
        guard let selection, !a.trace.isEmpty else { return nil }
        let miles = selection / p.conversion
        return a.trace.min { abs($0.miles - miles) < abs($1.miles - miles) }
    }

    private func readout(_ point: TracePoint) -> String {
        var parts = ["\(p.number(point.miles, digits: 2)) \(p.unit)"]
        if let mph = point.mph { parts.append("\(p.number(mph)) \(p.speedUnit)") }
        if let battery = point.battery { parts.append("\(battery)%") }
        if let altitude = point.altitude { parts.append(p.elevation(altitude)) }
        return parts.joined(separator: " · ")
    }
}

/// What the chart's line and the map's colors mean. While the rider drags, the reading takes its place.
struct ChartHeader: View {
    let title: String?
    let readout: String?
    let scale: RouteScale?
    let prefs: Preferences

    var body: some View {
        if let readout {
            Text(readout).font(.footnote.monospacedDigit()).foregroundStyle(Color.ink)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack { label; Spacer(minLength: 0); legend }
                VStack(alignment: .leading, spacing: 4) { label; legend }
            }
        }
    }

    @ViewBuilder private var label: some View {
        if let title { Text(title).font(.footnote).foregroundStyle(Color.quiet) }
    }

    @ViewBuilder private var legend: some View {
        if let scale { RouteLegend(scale: scale, prefs: prefs) }
    }
}

/// A line chart against distance. Dragging selects a distance shared with the map.
struct TraceChart: View {
    let title: String
    let unit: String
    let color: Color
    let step: Bool
    let area: Bool
    let values: [(Double, Double)]
    let distanceUnit: String
    @Binding var selection: Double?
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 130
    private var xTitle: String { "Distance (\(distanceUnit))" }

    var body: some View {
        Group {
            if values.count < 2 {
                Text("No data").font(.subheadline).foregroundStyle(Color.quiet)
            } else {
                Chart {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        if area {
                            AreaMark(x: .value(xTitle, value.0), yStart: .value(title, lowest),
                                     yEnd: .value(title, value.1))
                                .foregroundStyle(color.opacity(0.18))
                        }
                        LineMark(x: .value(xTitle, value.0), y: .value(title, value.1))
                            .interpolationMethod(step ? .stepEnd : .monotone)
                            .foregroundStyle(color)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    if let selection {
                        RuleMark(x: .value(xTitle, selection)).foregroundStyle(Color.ink.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                    }
                }
                .chartXScale(domain: 0...max(0.01, values.last?.0 ?? 1))
                .chartYScale(domain: lowest...highest)
                .chartXSelection(value: $selection)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisValueLabel {
                            if let distance = value.as(Double.self) { Text("\(distance.formatted()) \(distanceUnit)").fixedSize() }
                        }
                    }
                }
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
                .frame(height: height)
                .accessibilityChartDescriptor(TraceDescriptor(title: title, unit: unit, xTitle: xTitle, values: values))
            }
        }
    }

    private var lowest: Double {
        let low = values.map(\.1).min() ?? 0
        return title == "Battery" ? max(0, low - 2) : (area ? low - 3 : min(0, low))
    }
    private var highest: Double {
        let high = values.map(\.1).max() ?? 1
        return max(lowest + 1, title == "Battery" ? min(100, high + 2) : high * 1.08)
    }
}

/// Audio graph and VoiceOver chart summary.
struct TraceDescriptor: AXChartDescriptorRepresentable {
    let title: String
    let unit: String
    let xTitle: String
    let values: [(Double, Double)]

    func makeChartDescriptor() -> AXChartDescriptor {
        let xs = values.map(\.0), ys = values.map(\.1)
        let xRange = (xs.min() ?? 0)...max((xs.min() ?? 0) + 0.01, xs.max() ?? 1)
        let yRange = (ys.min() ?? 0)...max((ys.min() ?? 0) + 1, ys.max() ?? 1)
        let x = AXNumericDataAxisDescriptor(title: xTitle, range: xRange, gridlinePositions: []) {
            $0.formatted(.number.precision(.fractionLength(2)))
        }
        let y = AXNumericDataAxisDescriptor(title: "\(title) (\(unit))", range: yRange, gridlinePositions: []) {
            "\($0.formatted(.number.precision(.fractionLength(0)))) \(unit)"
        }
        let series = AXDataSeriesDescriptor(name: title, isContinuous: true,
                                            dataPoints: values.map { AXDataPoint(x: $0.0, y: $0.1) })
        return AXChartDescriptor(title: "\(title) along the route", summary: nil, xAxis: x, yAxis: y,
                                 additionalAxes: [], series: [series])
    }
}
