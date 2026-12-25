import SwiftUI

struct DashboardDetail: View {
    let session: BoardSession
    let model: PlanModel
    let card: BoardCard
    private var prefs: Preferences { session.prefs }

    @ViewBuilder var body: some View {
        switch card {
        case .setup:
            NavigationLink { WheelSettings(session: session) } label: { detail(prefs.setupTitle) }
        case .speed:
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                let speed = session.correctedSpeed(at: max(clock.date, Date.now))
                detail(speed == nil ? "Unavailable" : prefs.number(speed) + " " + prefs.speedUnit)
            }
        case .batteryDetails:
            NavigationLink { BatteryView(session: session) } label: {
                if let estimate = session.shownRange?.estimate {
                    detail(BatteryView.full(estimate, prefs: prefs) + " on a full charge")
                } else { detail("Range unavailable") }
            }
        case .lastRide:
            if let ride = prefs.rides.first {
                NavigationLink { RideDetail(session: session, ride: ride) } label: {
                    detail(ride.start.formatted(date: .abbreviated, time: .shortened) + " · \(prefs.number(ride.miles)) \(prefs.unit)")
                }
            } else { detail("No rides yet") }
        case .weather:
            if let plan = model.plan, let option = model.option, let weather = plan.context(for: option).weather {
                detail(forecast(weather, at: plan.updated) + "\nPlan · " + plan.updated.formatted(date: .abbreviated, time: .shortened)
                       + (plan.credit.map { " · " + $0.name } ?? ""))
            } else { detail("No route in Plan") }
        default: EmptyView()
        }
    }

    private func forecast(_ weather: RideWeather, at date: Date) -> String {
        let road = switch weather.road {
        case .dry: "Dry"
        case .wet: "Wet streets"
        case .ice: "Ice risk"
        case .rain(let time): (weather.snow ? "Snow " : "Rain ") + RideWeather.when(time, now: date)
        }
        guard let celsius = weather.celsius else { return road }
        return Measurement(value: celsius, unit: UnitTemperature.celsius).formatted(.measurement(width: .abbreviated)) + " · " + road
    }

    private func detail(_ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card.title).font(.subheadline).foregroundStyle(Color.quiet)
            Text(value).font(.headline).monospacedDigit().accessibilityLabel(value.spokenFigure)
        }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).panel()
    }
}

struct DashboardMileage: View {
    let session: BoardSession
    let cards: [BoardCard]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let p = session.prefs
        let mileage = session.currentMileage ?? (session.connected ? nil : session.lastMileage)
        let trip = mileage?.shownTrip(on: p.setup)?.miles
        let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 16))
        NavigationLink { MileageView(session: session) } label: {
            QuietLink {
                line {
                    // Without a trip the odometer stands alone.
                    ForEach(cards.filter { $0 != .trip || trip != nil || !cards.contains(.odometer) }, id: \.self) { card in
                        let miles = card == .trip ? trip : mileage?.total
                        let value = miles == nil ? "—" : "\(p.number(miles)) \(p.unit)"
                        Text("\(card == .trip ? "Trip" : "Odometer") \(Text(value).foregroundStyle(Color.ink))")
                            .accessibilityLabel("\(card.title), " + (miles == nil ? "unavailable" : value))
                    }
                }
            }
        }.accessibilityIdentifier("openMileage")
    }
}

/// A line that opens a screen without asking for attention.
struct QuietLink<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 8) {
            content
            Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
        }
        .font(.system(.subheadline, design: .rounded, weight: .medium)).monospacedDigit()
        .foregroundStyle(Color.quiet).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
    }
}

/// The one number that leads a screen of rows. It sits on the background, not in a card.
struct LeadFigure: View {
    let title: String
    let amount: String
    let unit: String
    var note: String?
    /// The note matters as much as the figure, so it is as plain to see.
    var plain = false
    var identifier = "leadFigure"
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 62

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(Color.quiet)
            Text("\(Text(amount).font(.system(size: size, weight: .bold, design: .rounded))) \(Text(unit).font(.system(.title2, design: .rounded, weight: .semibold)).foregroundStyle(Color.quiet))")
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                .accessibilityLabel("\(amount) \(unit)".spokenFigure)
                .accessibilityIdentifier(identifier)
            if let note { Text(note).fontWeight(plain ? .semibold : .regular).foregroundStyle(plain ? Color.ink : Color.quiet) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        .listRowSeparator(.hidden)
    }
}
