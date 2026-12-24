#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation

// Measures the trip search on the bundled timetables: what a rider is shown for a fixed set of trips, judged against
// an independent search, then how long it takes and how much memory it needs.
// Arguments: the repository root and a scratch directory.

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    print("usage: bench <repository root> <scratch directory>")
    exit(2)
}
let root = URL(fileURLWithPath: arguments[1]), scratch = URL(fileURLWithPath: arguments[2])

func milliseconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
}

@MainActor func summary(_ name: String, _ samples: [Double], budget: Double) -> Bool {
    let sorted = samples.sorted()
    func at(_ share: Double) -> Double { sorted[min(sorted.count - 1, Int((Double(sorted.count) * share).rounded(.up)) - 1)] }
    let p95 = at(0.95)
    print(name + String(format: ": p50 %.1f ms, p95 %.1f ms, max %.1f ms over %d (budget p95 %.0f ms) ", at(0.5), p95, sorted.last ?? 0, sorted.count, budget)
        + (p95 <= budget ? "OK" : "OVER"))
    return p95 <= budget
}

let clock = ContinuousClock()
var passed = true

// Cold load, first launch: inflate, validate and index the bundled parts. Later launches map the saved raw file.
func inflate(_ name: String) throws -> Timetable {
    let compressed = try Data(contentsOf: root.appendingPathComponent("shared/plan-data/timetable/\(name).ctt.z"))
    return try Timetable(data: Timetable.inflate(compressed), generation: name)
}
var parts: [Timetable] = []
let inflated = try clock.measure { parts = try ["subway", "bus"].map(inflate) }
let bay = try inflate("sf-subway")
for part in parts { try part.bytes.slice(0, part.bytes.count).write(to: scratch.appendingPathComponent("\(part.part.rawValue).ctt")) }
var mapped: [Timetable] = []
let mapping = try clock.measure {
    mapped = try ["subway", "bus"].map { try Timetable(mapping: scratch.appendingPathComponent("\($0).ctt"), generation: $0) }
}
let noon = ServiceDay(value: 20261218).origin + 12 * 3600
var built: TransitMap?
let indexing = clock.measure { built = TransitMap(parts: mapped, at: noon) }
guard let newYork = built, let sanFrancisco = TransitMap(parts: [bay], at: noon, calendar: RegionPack.sanFrancisco.calendar) else {
    print("No part covers 18 December 2026")
    exit(1)
}
print("Parts: " + newYork.infos.map { "\($0.part.rawValue) \($0.validFrom.value) to \($0.validThrough.value)" }.joined(separator: ", "))
print(String(format: "Load: first launch %.0f ms, later launches %.0f ms (inflate or map, check, index)",
             milliseconds(inflated) + milliseconds(indexing), milliseconds(mapping) + milliseconds(indexing)))

// MARK: Quality

struct Row { let trip: BenchTrip; let skating: Bool; let shown: Shown; let review: Review; let late: Bool }
var rows: [Row] = []
let quality = clock.measure {
    for trip in benchTrips {
        let map = trip.city == .newYork ? newYork : sanFrancisco
        for skating in [true, false] {
            let planned = Planned(map: map, trip: trip, skating: skating), scheduled = LiveTransit(schedule: map)
            let shown = planned.shown(scheduled)
            let mph = skating ? Planned.mph : TransitOptions.walkingMPH
            let best = trip.closed ? nil : Reference(network: map.network, skating: skating, mph: mph, late: []).best(from: trip.from, to: trip.to, at: trip.date)
            rows.append(Row(trip: trip, skating: skating, shown: shown, review: Review(shown, trip, map, skating: skating, live: scheduled, reference: best), late: false))
            // The first train of its best way, 25 minutes late.
            guard trip.late, let run = shown.ways.first(where: { $0.kind == .transit })?.rides.first(where: { !$0.bus })?.run,
                  let live = LateFeed.make(run, seconds: 1500, map: map, now: trip.date),
                  let index = map.network.parts.firstIndex(where: { $0.part == run.part }) else { continue }
            let late = [Reference.Late(part: index, trip: Int(run.trip), day: run.day, seconds: 1500)]
            let delayed = planned.shown(live)
            let around = Reference(network: map.network, skating: skating, mph: mph, late: late).best(from: trip.from, to: trip.to, at: trip.date)
            rows.append(Row(trip: trip, skating: skating, shown: delayed, review: Review(delayed, trip, map, skating: skating, live: live, reference: around), late: true))
        }
    }
}
for row in rows {
    print("\n\(row.trip.name) · \(row.skating ? "skating" : "on foot")\(row.late ? " · first train 25 min late" : "")"
        + String(format: " · %d ways from %d, %.0f ms", row.shown.ways.count, row.shown.searched, row.shown.milliseconds)
        + (row.review.gap.map { String(format: " · %.1f min off the best", $0) } ?? ""))
    for way in row.shown.ways {
        let steps = way.itinerary.steps.map { step -> String in
            switch step {
            case .move(let move): move.inStation ? "change" : String(format: "%@ %.1f mi", move.walking ? "walk" : "skate", move.miles)
            case .ride(let ride): "\(ride.line) \(ride.from.name) to \(ride.to.name) (\(Int(ride.wait.rounded())) wait, \(Int(ride.minutes.rounded())))"
            }
        }
        print(String(format: "   %3.0f min, cost %3.0f: ", way.minutes, RiderCost.of(way)) + steps.joined(separator: ", "))
    }
    for item in row.review.flags { print("   ! \(item.flag.rawValue): \(item.note)") }
}
print("\n== Quality: \(rows.filter { !$0.late }.count) plans of \(benchTrips.count) trips, and \(rows.filter(\.late).count) with a late train")
for flag in Flag.allCases {
    func plans(_ late: Bool) -> Int { rows.filter { $0.late == late && $0.review.flags.contains { $0.flag == flag } }.count }
    print("\(flag.rawValue): \(plans(false)) plans, \(plans(true)) with a late train")
}
for late in [false, true] {
    let gaps = rows.filter { $0.late == late }.compactMap(\.review.gap), best = rows.filter { $0.late == late }.compactMap(\.review.bestGap)
    guard !gaps.isEmpty else { continue }
    print(String(format: "%@: recommended way %.1f min off the best on average, best shown %.1f", late ? "Late train" : "On time",
                 gaps.reduce(0, +) / Double(gaps.count), best.reduce(0, +) / Double(best.count)))
}
print("(judged in \(Int(milliseconds(quality) / 1000)) s)")

// MARK: Arrive by

// Each open trip again, to be there 75 minutes on (or twice the way there, if that is longer).
var arrivals: [Double] = [], lateWays = 0, noWay: [String] = [], early: [String] = []
for trip in benchTrips where !trip.closed {
    let map = trip.city == .newYork ? newYork : sanFrancisco, scheduled = LiveTransit(schedule: map)
    for skating in [true, false] {
        let planned = Planned(map: map, trip: trip, skating: skating), name = "\(trip.name) · \(skating ? "skating" : "on foot")"
        guard let soonest = planned.shown(scheduled).ways.filter({ $0.kind == .transit && $0.running }).map(\.minutes).min() else { continue }
        let deadline = trip.date + max(75, soonest * 2) * 60
        let shown = planned.shown(scheduled, when: .arrive(deadline))
        arrivals.append(shown.milliseconds)
        lateWays += shown.ways.count { !$0.inTime || ($0.arrives ?? deadline) > deadline }
        guard let way = shown.ways.first(where: { $0.kind == .transit && $0.running && $0.inTime }) else { noWay.append(name); continue }
        let spare = planned.spare(way, deadline: deadline, live: scheduled)
        if spare >= 8 { early.append("\(name): \(Review.lines(way)) could leave \(Int(spare)) min later") }
    }
}
print("\n== Arrive by: \(arrivals.count) plans, \(lateWays) ways shown that get there late, \(noWay.count) plans with no way, \(early.count) that set off 8 min or more too early")
(noWay.map { "   no way: \($0)" } + early.map { "   \($0)" }).forEach { print($0) }

// MARK: Speed

/// A fixed sequence, so every run measures the same cases.
struct Picker {
    var state: UInt64
    mutating func next(_ bound: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((state >> 33) % UInt64(bound))
    }
}
var picker = Picker(state: 2026)
let spots = benchTrips.filter { $0.city == .newYork }.flatMap { [$0.from, $0.to] }
let hours: [(Int32, Double)] = [(20261217, 8.25), (20261217, 12.5), (20261218, 18), (20261219, 26.5), (20261219, 14), (20261220, 9)]
var cases: [(from: Spot, to: Spot, date: Date)] = []
while cases.count < 120 {
    let from = spots[picker.next(spots.count)], to = spots[picker.next(spots.count)]
    guard from.miles(to: to) > 0.4 else { continue }
    let hour = hours[cases.count % hours.count]
    cases.append((from, to, ServiceDay(value: hour.0).origin + hour.1 * 3600))
}
var found = 0
@MainActor func plan(_ item: (from: Spot, to: Spot, date: Date)) {
    found += TransitOptions.search(newYork, from: item.from, to: item.to, at: item.date, skateMPH: Planned.mph).options.isEmpty ? 0 : 1
}
cases.prefix(6).forEach(plan)
found = 0
let one = cases.map { item in
    milliseconds(clock.measure { _ = newYork.itineraries(TransitQuery(from: item.from, to: item.to, date: item.date, mph: Planned.mph)) })
}
let whole = cases.map { item in milliseconds(clock.measure { plan(item) }) }
print("\n== Speed: \(found) of \(cases.count) plans found a way")
_ = summary("One search", one, budget: 20)
passed = summary("A plan's whole search", whole, budget: 150) && passed
passed = summary("An arrive-by plan's search and timing", arrivals, budget: 150) && passed
passed = lateWays == 0 && noWay.isEmpty && passed

#if canImport(Darwin)
func footprint() -> (now: Double, peak: Double) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    guard result == KERN_SUCCESS else { return (0, 0) }
    return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
}
print(String(format: "Memory: %.0f MB now, %.0f MB at most, with every part loaded twice", footprint().now, footprint().peak))
#endif
print(passed ? "PASS" : "OVER BUDGET")
exit(passed ? 0 : 1)
