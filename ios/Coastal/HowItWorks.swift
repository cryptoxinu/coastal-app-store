import SwiftUI

/// What Coastal's numbers are made of. Each topic is one drawing and the few things that move the number.
enum HowTopic: String, CaseIterable, Identifiable {
    case range, health, streets, best, speed

    struct Factor: Equatable {
        let icon, title, text: String
    }

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .range: "battery.75percent"
        case .health: "heart.text.square"
        case .streets: "road.lanes"
        case .best: "arrow.triangle.branch"
        case .speed: "gauge.with.dots.needle.50percent"
        }
    }

    var title: String {
        switch self {
        case .range: "Miles left"
        case .health: "Battery health"
        case .streets: "Pavement score"
        case .best: "Recommended way"
        case .speed: "Speed and distance"
        }
    }

    /// The whole answer in a sentence or two, above the drawing.
    var answer: String {
        switch self {
        case .range: "It starts from Boosted’s figure for your board and learns from every ride."
        case .health: "How far your battery takes you, compared with a new one."
        case .streets: "How good the streets on a route are to skate, from 0 to 100."
        case .best: "The least time, after adding minutes for trouble on the way."
        case .speed: "Your board counts motor turns. Your wheel and pulley sizes turn them into miles."
        }
    }

    var factors: [Factor] {
        switch self {
        case .range:
            [Factor(icon: "chart.line.uptrend.xyaxis", title: "Your rides", text: "Each one shows how much battery a mile takes you. Until the first, you see the careful end of the estimate."),
             Factor(icon: "speedometer", title: "Ride mode", text: "Faster modes use more."),
             Factor(icon: "circle.circle", title: "Wheels and pulley", text: "Each setup gets its own adjustment."),
             Factor(icon: "snowflake", title: "Cold", text: "A cold battery gives less."),
             Factor(icon: "flag.checkered", title: "Reserve", text: "The count stops at your reserve, not at empty."),
             Factor(icon: "mountain.2.fill", title: "Hills, wind and traffic", text: "Added when you plan a trip, where the route is known.")]
        case .health:
            [Factor(icon: "point.bottomleft.forward.to.point.topright.scurvepath", title: "Which rides count", text: "Rides that use 10% or more. Shorter ones are added together. Newer rides count more."),
             Factor(icon: "slider.horizontal.3", title: "Already allowed for", text: "Ride mode, wheels and cold, so they don’t look like wear."),
             Factor(icon: "arrow.left.and.right", title: "Why it isn’t exact", text: "Extra weight, hills and stops look like wear. Adding your weight narrows it."),
             Factor(icon: "exclamationmark.shield", title: "What it can’t say", text: "Whether a battery is safe. Stop using one that is hot, swollen or damaged.")]
        case .streets:
            [Factor(icon: "building.columns", title: "Where it comes from", text: "New York City’s open data. City inspectors rate pavement out of 10, and below 4 counts as poor here."),
             Factor(icon: "exclamationmark.triangle", title: "Bad stretches", text: "More than a tenth of a mile of poor or unpaved street costs extra points."),
             Factor(icon: "questionmark", title: "No street data", text: "That part of the bar stays dark. With too much of it, there is no score."),
             Factor(icon: "map", title: "Other cities", text: "No score yet. Coastal has pavement data for New York City only.")]
        case .best:
            [Factor(icon: "xmark.octagon", title: "Ruled out", text: "Skating on ice, or arriving below your reserve."),
             Factor(icon: "cloud.rain.fill", title: "Rain and wet streets", text: "The longer you skate, the more they add."),
             Factor(icon: "car.fill", title: "Busy roads", text: "They add more without a bike lane, and more in the dark."),
             Factor(icon: "tram.fill", title: "Train changes and long walks", text: "Each change adds minutes. So does walking past the first ten."),
             Factor(icon: "eye.slash", title: "What it can’t see", text: "Crashes, roadwork, or whether you may ride there. You decide.")]
        case .speed:
            [Factor(icon: "circle.circle", title: "Your sizes", text: "Set your wheel and pulley sizes in Garage. A wrong size makes every mile wrong."),
             Factor(icon: "location.fill", title: "GPS check", text: "With GPS speed on, Coastal compares the two and offers a small correction."),
             Factor(icon: "arrow.down.right", title: "Worn wheels", text: "Wheels shrink as they wear, so the same turns cover less ground.")]
        }
    }
}

/// Every topic, one tap from Garage.
struct HowItWorksView: View {
    let session: BoardSession
    @State private var touring = false

    var body: some View {
        List {
            Section {
                Button { touring = true } label: {
                    Label { Text("Take the tour").foregroundStyle(Color.ink) } icon: { Image(systemName: "sparkles.rectangle.stack") }
                }.accessibilityIdentifier("takeTour")
            }
            Section("What the numbers mean") {
                ForEach(HowTopic.allCases) { topic in
                    NavigationLink { HowTopicPage(topic: topic, prefs: session.prefs) } label: { Label(topic.title, systemImage: topic.icon) }
                        .accessibilityIdentifier("how-\(topic.rawValue)")
                }
            }
        }
        .scrollContentBackground(.hidden).background(Color.road)
        .navigationTitle("How Coastal works").navigationBarTitleDisplayMode(.inline).solidTitle()
        .sheet(isPresented: $touring) { TourView(done: "Done") { touring = false }.sessionAlerts(session) }
    }
}

struct HowTopicPage: View {
    let topic: HowTopic
    let prefs: Preferences
    @ScaledMetric(relativeTo: .headline) private var iconSpace: CGFloat = 40

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(topic.answer).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                drawing.frame(maxWidth: .infinity).panel()
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(topic.factors, id: \.title) { factor in row(factor) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .background(Color.road.ignoresSafeArea())
        .navigationTitle(topic.title).navigationBarTitleDisplayMode(.inline).solidTitle()
        .accessibilityIdentifier("howPage")
    }

    @ViewBuilder private var drawing: some View {
        switch topic {
        case .range: RangeDrawing(prefs: prefs)
        case .health: HealthDrawing()
        case .streets: StreetScoreDrawing()
        case .best: BestWayDrawing()
        case .speed: SpeedDrawing(setup: prefs.setup, color: prefs.activeSetup?.color ?? .charcoal)
        }
    }

    private func row(_ factor: HowTopic.Factor) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: factor.icon).font(.body.weight(.semibold)).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(width: min(iconSpace, 56), height: min(iconSpace, 56)).background(Color.raised, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(factor.title).font(.headline)
                Text(factor.text).foregroundStyle(Color.quiet)
            }.fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}

// MARK: - Drawings

/// A name and a figure over one bar. The faint part is what this step took.
private struct DrawnBar: View {
    let name, value: String
    let share: Double
    var before: Double?
    var color = Color.quiet

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { words }
                VStack(alignment: .leading, spacing: 0) { words }
            }
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.line).frame(width: space.size.width * (before ?? 1))
                    Capsule().fill(color).frame(width: max(8, space.size.width * share))
                }
            }.frame(height: 10)
        }.accessibilityElement(children: .combine)
    }

    @ViewBuilder private var words: some View {
        Text(name).font(.subheadline)
        Spacer(minLength: 8)
        Text(value).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
    }
}

private struct ExampleLabel: View {
    var body: some View { Text("Example").font(.caption).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, alignment: .leading) }
}

private struct RangeDrawing: View {
    let prefs: Preferences
    private static let steps: [(name: String, miles: Double)] = [("New battery, full", 14), ("The way you ride", 11.5), ("Cold day", 10), ("Charged to 80%", 8), ("Miles left to your reserve", 6.5)]

    var body: some View {
        VStack(spacing: 14) {
            ForEach(Self.steps.indices, id: \.self) { index in
                let step = Self.steps[index], most = Self.steps[0].miles
                DrawnBar(name: step.name, value: "\(prefs.number(step.miles, digits: 1)) \(prefs.unit)", share: step.miles / most,
                         before: index == 0 ? 1 : Self.steps[index - 1].miles / most,
                         color: index == Self.steps.count - 1 ? .charge : .quiet)
            }
            ExampleLabel()
        }
    }
}

private struct HealthDrawing: View {
    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("≈76%").font(.system(.largeTitle, design: .rounded, weight: .bold))
                Text("of new").foregroundStyle(Color.quiet)
            }
            GeometryReader { space in
                let width = space.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.line)
                    Capsule().fill(Color.charge.opacity(0.35)).frame(width: width * 0.47).offset(x: width * 0.53)
                    Capsule().fill(Color.charge).frame(width: 6).offset(x: width * 0.76 - 3)
                }
            }.frame(height: 16)
            HStack { Text("0%"); Spacer(); Text("New") }.font(.caption).foregroundStyle(Color.quiet)
            Text("Likely 53 to 100%").font(.subheadline.weight(.medium))
            ExampleLabel()
        }.accessibilityElement(children: .combine)
    }
}

/// The points each kind of street earns, in the map's own colors, then what a score is called.
private struct StreetScoreDrawing: View {
    var body: some View {
        VStack(spacing: 14) {
            ForEach(RouteQuality.order, id: \.self) { kind in
                let points = RoadScore.values[kind] ?? 0
                DrawnBar(name: kind == .avoid ? "Unpaved or sidewalk" : kind.title, value: "\(Int(points))", share: points / 100, color: Color(kind.uiColor))
            }
            Rectangle().fill(Color.line).frame(height: 1)
            WrappingRow(spacing: 8) {
                ForEach(Self.grades, id: \.0) { grade, from in
                    Text("\(grade.rawValue) \(from)").font(.caption.weight(.bold)).foregroundStyle(grade.color)
                        .padding(.horizontal, 10).padding(.vertical, 5).background(grade.color.opacity(0.14), in: Capsule())
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static let grades: [(RoadScore.Grade, String)] = [(.great, "85+"), (.good, "70+"), (.fair, "50+"), (.rough, "under 50")]
}

private struct BestWayDrawing: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            way("Skate", icon: "figure.skateboarding", minutes: 22, added: 9, reason: "busy roads, rain", best: false)
            way("Train", icon: "tram.fill", minutes: 26, added: 2, reason: "the chance of a missed train", best: true)
            ExampleLabel()
        }
    }

    private func way(_ name: String, icon: String, minutes: Int, added: Int, reason: String, best: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { heading(name, icon: icon, best: best) }
                VStack(alignment: .leading, spacing: 2) { heading(name, icon: icon, best: best) }
            }
            GeometryReader { space in
                HStack(spacing: 2) {
                    Capsule().fill(best ? Color.charge : Color.quiet).frame(width: space.size.width * Double(minutes) / 32)
                    Capsule().fill(Color.caution).frame(width: space.size.width * Double(added) / 32)
                }
            }.frame(height: 10)
            Text("\(minutes) min + \(added) for \(reason)").font(.subheadline).foregroundStyle(Color.quiet).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }

    @ViewBuilder private func heading(_ name: String, icon: String, best: Bool) -> some View {
        Label(name, systemImage: icon).font(.headline)
        if best { Text("Recommended").font(.caption.weight(.bold)).foregroundStyle(Color.charge).lineLimit(1).minimumScaleFactor(0.7) }
    }
}

private struct SpeedDrawing: View {
    let setup: Setup
    let color: WheelColor

    var body: some View {
        VStack(spacing: 12) {
            HubDetail(setup: setup, color: color).frame(width: 120, height: 120)
            Text("Your wheel: \(setup.diameter) mm · pulley: \(setup.teeth) teeth").font(.subheadline.weight(.medium)).monospacedDigit()
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }
}
