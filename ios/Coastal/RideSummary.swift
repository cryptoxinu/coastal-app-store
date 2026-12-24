import Charts
import MapKit
import SwiftUI

/// Every ride together: recent routes on one map, then the totals.
struct RideSummary: View {
    let session: BoardSession
    @State private var routes: [[CLLocationCoordinate2D]]?
    @State private var trend = Trend.distance
    @ScaledMetric(relativeTo: .largeTitle) private var leadSize: CGFloat = 62
    @ScaledMetric(relativeTo: .body) private var chartHeight: CGFloat = 130
    private var p: Preferences { session.prefs }
    static let recentRoutes = 20

    private enum Trend: String, CaseIterable, Identifiable {
        case distance = "Distance", efficiency = "Efficiency"
        var id: String { rawValue }
    }

    private struct Totals {
        var miles = 0.0, seconds = 0.0, energy = 0.0, energyMiles = 0.0
        var efficiency: Double? { energyMiles >= 0.5 ? energy / energyMiles : nil }
    }

    private var totals: Totals {
        p.rides.reduce(into: Totals()) { totals, ride in
            totals.miles += ride.miles
            totals.seconds += ride.duration
            guard let energy = ride.energyWh, ride.miles >= 0.1 else { return }
            totals.energy += energy
            totals.energyMiles += ride.miles
        }
    }

    var body: some View {
        let t = totals
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                overview
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(p.number(t.miles)).font(.system(size: leadSize, weight: .bold, design: .rounded)).monospacedDigit()
                        Text(p.unit).font(.title3.weight(.medium)).foregroundStyle(Color.quiet)
                    }
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Distance").accessibilityValue("\(p.number(t.miles)) \(p.unit)")
                    charts
                    VStack(spacing: 0) {
                        RideRow(title: "Rides", value: String(p.rides.count))
                        RideRow(title: "Time", value: Duration.seconds(t.seconds)
                            .formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                        if let top = p.rides.map(\.peak).max(), top > 0 {
                            RideRow(title: "Top speed", value: "\(p.number(top)) \(p.speedUnit)")
                        }
                        if t.energyMiles > 0 {
                            RideRow(title: "Energy", value: "\(t.energy.formatted(.number.precision(.fractionLength(0)))) Wh", estimate: true)
                        }
                        if let efficiency = t.efficiency {
                            RideRow(title: "Efficiency", value: "\(p.efficiency(efficiency)) \(p.efficiencyUnit)", estimate: true)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 24)
        }
        .background(Color.road)
        .navigationTitle("All rides").navigationBarTitleDisplayMode(.inline)
        // Again after a route or ride is deleted anywhere.
        .task(id: RideAnalysisCache.generation) { await loadRoutes() }
    }

    @ViewBuilder private var overview: some View {
        if routes?.isEmpty != true {
            Group {
                if let routes {
                    Map {
                        ForEach(routes.indices, id: \.self) { index in
                            // Overlapping routes add up to a brighter line.
                            MapPolyline(coordinates: routes[index])
                                .stroke(Color.ember.opacity(0.4), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        }
                    }
                    .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                    .accessibilityLabel("Map of \(routes.count) recent routes")
                } else {
                    Color.surface.overlay { ProgressView() }
                }
            }
            .containerRelativeFrame(.vertical) { height, _ in max(260, height * 0.5) }
            if p.rides.count > Self.recentRoutes {
                Text("The map shows your last \(Self.recentRoutes) rides.")
                    .font(.footnote).foregroundStyle(Color.quiet).padding(.horizontal, 20)
            }
        }
    }

    /// One chart at a time. Efficiency needs two rides long enough to measure.
    private var charts: some View {
        let measured = Array(p.rides.filter { $0.energyWh != nil && $0.miles >= 0.5 }.prefix(20))
        return VStack(alignment: .leading, spacing: 12) {
            if measured.count >= 2 {
                Picker("Chart", selection: $trend) { ForEach(Trend.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
            }
            Group {
                if trend == .efficiency, measured.count >= 2 {
                    Text("\(p.efficiencyUnit), estimated").font(.footnote).foregroundStyle(Color.quiet)
                    Chart(measured) { ride in
                        if let wh = ride.energyWh {
                            PointMark(x: .value("Date", ride.start), y: .value(p.efficiencyUnit, wh / ride.miles / p.conversion))
                                .foregroundStyle(Color.ember)
                                .accessibilityLabel(ride.start.formatted(date: .abbreviated, time: .shortened))
                                .accessibilityValue("\(p.efficiency(wh / ride.miles)) \(p.efficiencyUnit)")
                        }
                    }
                    .frame(height: chartHeight)
                } else {
                    Text(p.unit).font(.footnote).foregroundStyle(Color.quiet)
                    Chart(p.rides.prefix(14)) { ride in
                        BarMark(x: .value("Day", ride.start, unit: .day), y: .value(p.unit, ride.miles * p.conversion))
                            .foregroundStyle(Color.ember).cornerRadius(4)
                            .accessibilityLabel(ride.start.formatted(date: .abbreviated, time: .shortened))
                            .accessibilityValue("\(p.number(ride.miles, digits: 2)) \(p.unit)")
                    }
                    .frame(height: chartHeight)
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.month().day()) } }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
        }
    }

    private func loadRoutes() async {
        let rides = Array(p.rides.prefix(Self.recentRoutes))
        let demo = session.demo
        routes = await Task.detached(priority: .utility) {
            rides.compactMap { ride -> [CLLocationCoordinate2D]? in
                let route = demo && ride.source == "demo" ? DemoRoute.make(for: ride) : (try? RouteStore.shared.load(ride.id)) ?? nil
                guard let points = route?.points, points.count >= 2 else { return nil }
                return RouteGeometry.decimate(points.map(\.coordinate), limit: 150)
            }
        }.value
    }
}
