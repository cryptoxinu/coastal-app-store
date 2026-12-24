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
                    detail("Full charge ≈\(prefs.number(estimate.full)) \(prefs.unit) · " + BatteryView.calibration(estimate))
                } else { detail("Full range unavailable") }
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
            } else { detail("Choose a route in Plan to see its forecast.") }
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
        let line = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        NavigationLink { MileageView(session: session) } label: {
            line {
                ForEach(cards, id: \.self) { card in
                    let miles = card == .trip ? mileage?.shownTrip(on: p.setup)?.miles : mileage?.total
                    Text("\(card == .trip ? "Trip" : "Odometer")  \(p.number(miles)) \(p.unit)")
                        .accessibilityLabel("\(card.title), " + (miles == nil ? "unavailable" : "\(p.number(miles)) \(p.unit)"))
                }
                Image(systemName: "chevron.right").accessibilityHidden(true)
            }
            .font(.system(.footnote, design: .rounded, weight: .medium)).monospacedDigit()
            .foregroundStyle(Color.quiet).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("openMileage")
    }
}
