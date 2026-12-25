import Foundation

/// How much of a new pack's range this pack still gives, worked out from the rider's own rides.
/// docs/BATTERY.md gives the reasoning and the simulated riders behind each constant. Android's `BatteryHealth` is
/// the same arithmetic, and both read shared/vectors/health.json.
struct BatteryHealth: Equatable, Sendable {
    /// One measured stretch of riding: a ride that used 10 points or more, or shorter rides added together.
    struct Reading: Equatable, Sendable {
        /// log(points per mile seen ÷ points per mile a new pack gives in that mode on those wheels), cold removed.
        let level: Double
        /// Variance of `level`: ride-to-ride scatter, the 1% gauge and, for passive trips, charging nobody saw.
        let noise: Double
        /// When it ended, in days.
        let day: Double
        let spent: Int
    }

    /// Days. A year always stays in view, so a season can't read as wear.
    static let halfLife = 365.0
    /// Days. Older readings are dropped.
    static let oldest = 730.0
    static let most = 120
    /// A step this many standard errors high, and at least this large (log), restarts the estimate from the step.
    static let stepScore = 4.0
    static let stepSize = 0.18
    /// Readings needed on each side of a step.
    static let stepReadings = 3
    static let minimumReadings = 3
    static let minimumPoints = 40
    /// How much more per mile riders use than Boosted's figure (log), and how much they differ. Weight, stops and
    /// hills look exactly like wear, so this spread is most of the band.
    static let demand = 0.20
    static let demandSpread = 0.27
    /// The same two once the rider has given their weight, for a rider of `usualKilograms`. Clothes and a bag are
    /// inside them: they were fitted on body weight.
    static let weighedDemand = 0.19
    static let weighedSpread = 0.23
    /// How much of the energy follows the weight of rider and board (log per log).
    static let weightShare = 0.70
    static let usualKilograms = 82.0
    static let boardKilograms = 8.0
    /// Weights a rider can give. Anything else counts as not given.
    static let kilograms = 30.0...180.0
    /// What the method itself can be off by: the formula per mode, the gauge's shape, the odometer.
    static let methodDoubt = 0.05
    /// A pack nobody rode may have lost this much a year (log).
    static let drift = 0.03
    /// Eight packs in ten fall inside the band.
    static let z = 1.2816

    /// Share of a new pack's range, at most 1. Nil while there is too little to go on.
    let value: Double?
    let low: Double
    let high: Double
    /// Rides of 10% or more still needed, when `value` is nil.
    let needs: Int
    /// log(points per mile now ÷ a new pack's).
    let level: Double
    let readings: Int
    /// The day of a step the estimate restarted from.
    let changed: Double?

    /// The weight if it is one a rider can give, else nil.
    static func weight(_ kilograms: Double?) -> Double? {
        kilograms.flatMap { Self.kilograms.contains($0) ? $0 : nil }
    }

    /// How much more per mile than Boosted's figure this rider is expected to use (log), and how far riders like
    /// them differ. A heavier rider uses more, so less of the gap is the battery's.
    static func riderDemand(kilograms: Double?) -> (mean: Double, spread: Double) {
        guard let rider = weight(kilograms) else { return (demand, demandSpread) }
        return (weighedDemand + weightShare * log((rider + boardKilograms) / (usualKilograms + boardKilograms)), weighedSpread)
    }

    /// `readings` are oldest first. `doubt` is extra spread the caller knows of: an uncertain new-pack figure, rides
    /// with no temperature. `kilograms` is the rider's weight if they gave it.
    init(_ readings: [Reading], now: Double, doubt: Double = 0, kilograms: Double? = nil) {
        let recent = Array(readings.filter { (0...Self.oldest).contains(now - $0.day) && $0.noise > 0 }.suffix(Self.most))
        let start = Self.step(recent)
        let used = Array(recent[start...])
        let points = used.reduce(0) { $0 + $1.spent }
        self.readings = used.count
        changed = start > 0 ? recent[start].day : nil
        guard used.count >= Self.minimumReadings, points >= Self.minimumPoints else {
            value = nil
            low = 0
            high = 0
            level = 0
            needs = max(1, Self.minimumReadings - used.count, Int((Double(Self.minimumPoints - points) / 10).rounded(.up)))
            return
        }
        // The middle reading, newer and surer ones counting more. A median, so a wild ride moves it no further than
        // an ordinary one would.
        let weights = used.map { pow(0.5, max(0, now - $0.day) / Self.halfLife) / $0.noise }
        let total = weights.reduce(0, +)
        let age = zip(used, weights).reduce(0.0) { $0 + $1.1 * max(0, now - $1.0.day) } / total
        let middle = CalibrationAdvisor.weightedMedian(zip(used, weights).map { ($0.level, $1) })
        let rider = Self.riderDemand(kilograms: kilograms)
        let mean = rider.mean - middle
        let aged = Self.drift * age / 365
        let spread = (1 / total + rider.spread * rider.spread + Self.methodDoubt * Self.methodDoubt
            + doubt * doubt + aged * aged).squareRoot()
        let health = min(1, exp(mean))
        value = health
        low = min(health, exp(mean - Self.z * spread))
        high = min(1, exp(mean + Self.z * spread))
        level = middle
        needs = 0
    }

    /// Where the newest lasting step begins, or 0. A new pack, a failed cell group and a changed wheel setting all
    /// look like this: every reading after it sits at a new level. The split is the one that leaves both sides
    /// closest to their own middles. It counts only if the jump is large and far beyond what the readings' noise
    /// allows, and each side has readings of its own: two odd rides in a row are not a change.
    static func step(_ readings: [Reading]) -> Int {
        // Plain arrays and one sort a pass: the range model is rebuilt often, and this runs every time.
        let levels = readings.map(\.level), noises = readings.map(\.noise), weights = noises.map { 1 / $0 }
        let count = readings.count
        var start = 0
        for _ in 0..<3 {
            // By level, the earlier reading first among equals.
            let order = (start..<count).sorted { (levels[$0], $0) < (levels[$1], $1) }
            var best: (index: Int, cost: Double, jump: Double, error: Double)?
            var split = start + 1
            while split < count {
                var leftTotal = 0.0, rightTotal = 0.0
                for index in order {
                    if index < split { leftTotal += weights[index] } else { rightTotal += weights[index] }
                }
                // Each side's middle: the first level at which half that side's weight is reached.
                var before = 0.0, after = 0.0, leftRun = 0.0, rightRun = 0.0, leftFound = false, rightFound = false
                for index in order {
                    if index < split {
                        if !leftFound {
                            leftRun += weights[index]
                            before = levels[index]
                            leftFound = leftRun >= leftTotal / 2
                        }
                    } else if !rightFound {
                        rightRun += weights[index]
                        after = levels[index]
                        rightFound = rightRun >= rightTotal / 2
                    }
                    if leftFound && rightFound { break }
                }
                var leftCost = 0.0, rightCost = 0.0
                for index in start..<split { leftCost += abs(levels[index] - before) / noises[index] }
                for index in split..<count { rightCost += abs(levels[index] - after) / noises[index] }
                let cost = leftCost + rightCost
                if cost < (best?.cost ?? .infinity) {
                    var left = 0.0, right = 0.0
                    for index in start..<split { left += weights[index] }
                    for index in split..<count { right += weights[index] }
                    best = (split - start, cost, after - before, (1 / left + 1 / right).squareRoot())
                }
                split += 1
            }
            guard let best, min(best.index, count - start - best.index) >= stepReadings,
                  abs(best.jump) >= stepSize, abs(best.jump) / best.error >= stepScore else { break }
            start += best.index
        }
        return start
    }

    /// Which way the readings themselves are moving: above 0, more used per mile as time goes on. 0 when it may be chance.
    /// A few rides scatter enough to draw a slope of their own, so one only counts when a straight line through them
    /// rises or falls by more than scatter does 19 times in 20, or when a lasting step was found.
    static func movement(_ readings: [Reading], now: Double) -> Double {
        let recent = Array(readings.filter { (0...oldest).contains(now - $0.day) && $0.noise > 0 }.suffix(most))
        guard recent.count > minimumReadings else { return 0 }
        let total = recent.reduce(0) { $0 + 1 / $1.noise }
        let day = recent.reduce(0) { $0 + $1.day / $1.noise } / total
        let level = recent.reduce(0) { $0 + $1.level / $1.noise } / total
        let across = recent.reduce(0) { $0 + ($1.day - day) * ($1.day - day) / $1.noise }
        let along = recent.reduce(0) { $0 + ($1.day - day) * ($1.level - level) / $1.noise }
        guard across > 0 else { return 0 }
        return abs(along) >= 1.96 * across.squareRoot() || step(recent) > 0 ? along / across : 0
    }

    /// Health as it stood after each reading, oldest first, thinned to `most` points.
    static func trend(_ readings: [Reading], now: Double, doubt: Double = 0, kilograms: Double? = nil,
                      most: Int = 12) -> [(day: Double, value: Double)] {
        let recent = Array(readings.filter { (0...oldest).contains(now - $0.day) && $0.noise > 0 }.suffix(Self.most))
        guard recent.count >= minimumReadings else { return [] }
        let every = Array(minimumReadings...recent.count)
        let stride = Double(every.count - 1) / Double(max(1, most - 1))
        let ends = every.count > most ? (0..<most).map { every[Int(Double($0) * stride + 0.5)] } : every
        return ends.compactMap { end -> (day: Double, value: Double)? in
            let day = recent[end - 1].day
            return BatteryHealth(Array(recent[..<end]), now: day, doubt: doubt, kilograms: kilograms).value
                .map { (day: day, value: $0) }
        }
    }
}

/// What the Battery health page shows: the estimate, how it moved, and the steps from a new pack's miles to today's.
struct BatteryHealthReport: Equatable, Sendable {
    struct Step: Equatable, Sendable, Identifiable {
        enum Kind: String, Sendable { case new, wheels, riding, battery, cold }
        let kind: Kind
        /// Full-charge miles after this step.
        let miles: Double
        /// What the step did: −0.18 is 18% fewer miles.
        let change: Double
        var id: Kind { kind }
    }

    struct Point: Equatable, Sendable, Identifiable {
        let date: Date
        let value: Double
        var id: Date { date }
    }

    /// Boosted rated the extended pack at 12 miles on its older boards and 14 on later ones with the same cells, so
    /// on the older ones a new pack's figure is less sure (log).
    static let ratedDoubt = 0.08
    /// A ride with no temperature may have been a cold one (log, when no ride has one).
    static let weatherDoubt = 0.04
    /// A step smaller than this isn't shown.
    static let smallest = 0.005

    let health: BatteryHealth
    let steps: [Step]
    /// The mode the steps' miles are for.
    let mode: Int
    /// Rides and trips behind the estimate.
    let rides: Int
    let changed: Date?
    /// The rider's weight, when they gave one and it was used.
    let kilograms: Double?
    private let readings: [BatteryHealth.Reading]
    private let today: Double
    private let doubt: Double

    /// Health over time. Worked out when the page asks, so the range model doesn't pay for a chart on every build.
    var trend: [Point] {
        BatteryHealth.trend(readings, now: today, doubt: doubt, kilograms: kilograms)
            .map { Point(date: Date(timeIntervalSinceReferenceDate: $0.day * 86400), value: $0.value) }
    }

    /// How much health changed along `trend`: −0.08 is 8% lower. Nil while the rides' own scatter could explain it.
    static func change(_ trend: [Point], movement: Double) -> Double? {
        guard let first = trend.first, let last = trend.last, first.value > 0 else { return nil }
        let change = last.value / first.value - 1
        return change * movement < 0 ? change : nil
    }

    var movement: Double { BatteryHealth.movement(readings, now: today) }

    /// `rate` is the points per mile a new pack gives in a mode, on wheels and gearing a factor times stock.
    /// `cold` is the cold term of the weather the rider has been riding in.
    init(samples: [RangeModel.Sample], setup: Setup, mode: Int, uncertainRating: Bool, cold: Double, now: Date?,
         kilograms: Double? = nil, rate: (_ mode: Int, _ factor: Double) -> Double) {
        func day(_ date: Date) -> Double { date.timeIntervalSinceReferenceDate / 86400 }
        let readings = samples.map { sample -> BatteryHealth.Reading in
            let spent = Double(sample.spent)
            // The same doubts the range fit gives a sample: scatter that averages out over distance, two rounded
            // readings a ride, and for a passive trip the charge that could have been added unseen.
            var noise = RangeModel.rideSpread * RangeModel.rideSpread * RangeModel.lengthFactor(sample.miles)
                + Double(sample.count) / 6 / (spent * spent)
            if sample.kind == .trip {
                let share = sample.hidden / spent
                noise += RangeModel.tripSpread * RangeModel.tripSpread + (share <= 0.1 ? 0 : log(1 + share) * log(1 + share) / 3)
            }
            return BatteryHealth.Reading(
                level: log(sample.rate) - log(rate(sample.mode, sample.setup.factor)) - RangeModel.coldTerm(sample.celsius),
                noise: noise, day: day(sample.date), spent: sample.spent)
        }
        let today = day(now ?? samples.last?.date ?? .distantPast)
        let blind = samples.isEmpty ? 0 : Double(samples.filter { $0.celsius == nil }.count) / Double(samples.count)
        let rating = uncertainRating ? Self.ratedDoubt : 0
        let doubt = (rating * rating + Self.weatherDoubt * blind * Self.weatherDoubt * blind).squareRoot()
        let rider = BatteryHealth.weight(kilograms)
        let health = BatteryHealth(readings, now: today, doubt: doubt, kilograms: rider)
        self.health = health
        self.mode = mode
        self.kilograms = rider
        self.readings = readings
        self.today = today
        self.doubt = doubt
        changed = health.changed.map { Date(timeIntervalSinceReferenceDate: $0 * 86400) }
        rides = samples.filter { (0...BatteryHealth.oldest).contains(today - day($0.date)) }
            .suffix(health.readings).reduce(0) { $0 + $1.count }

        let stock = 100 / rate(mode, 1)
        var steps = [Step(kind: .new, miles: stock, change: 0)]
        var miles = stock
        let fitted = 100 / rate(mode, setup.factor)
        if abs(fitted / stock - 1) >= Self.smallest {
            miles = fitted
            steps.append(Step(kind: .wheels, miles: miles, change: fitted / stock - 1))
        }
        if let value = health.value {
            // Above a new pack's range the extra is the rider's doing, never the battery's.
            let riding = exp(-health.level) / value
            miles *= riding
            steps.append(Step(kind: .riding, miles: miles, change: riding - 1))
            miles *= value
            steps.append(Step(kind: .battery, miles: miles, change: value - 1))
            let chill = exp(-cold)
            if 1 - chill >= Self.smallest {
                miles *= chill
                steps.append(Step(kind: .cold, miles: miles, change: chill - 1))
            }
        }
        self.steps = steps
    }
}
