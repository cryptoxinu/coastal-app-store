import Foundation

/// When a trip is planned for.
enum TripWhen: Equatable, Sendable {
    case now
    /// Set off at this time.
    case leave(Date)
    /// Be there by this time, setting off as late as is sensible.
    case arrive(Date)

    /// The time to be there by, if that is what was asked.
    var deadline: Date? { if case .arrive(let date) = self { date } else { nil } }

    /// When the rider sets off, as far as the choice says. A leave time gone by means now, and so does an arrival time:
    /// each way works out its own.
    func start(at now: Date) -> Date { if case .leave(let date) = self { max(date, now) } else { now } }

    /// The date whose timetable the trip needs.
    func date(at now: Date) -> Date { max(now, deadline ?? start(at: now)) }

    /// Service alerts say what is wrong now. An hour on they may be over, so a trip after that goes by the timetable, which
    /// has the planned changes. Live times have their own rule, `seen`.
    static let alertsReach: TimeInterval = 3600

    /// Trains and buses are in the feeds about this long before they come.
    static let feedsReach: TimeInterval = 1800
    /// The moment live times are read at, for a trip that starts at `start`. Setting off soon, that is now: a train
    /// already cancelled or late is known to be. Later than the feeds see, it is the start, which no feed from now
    /// counts for.
    static func seen(_ start: Date, now: Date) -> Date { start.timeIntervalSince(now) <= feedsReach ? min(start, now) : start }
}

extension TripOption {
    /// The ways that are there in time. When none is, all of them.
    static func making(_ options: [TripOption]) -> [TripOption] {
        let making = options.filter { $0.running && $0.inTime }
        return making.isEmpty ? options : making
    }

    /// Timed for when the trip is wanted.
    func timed(_ rider: PlanRider, mode: Int?, live: LiveTransit, when: TripWhen, now: Date) -> TripOption {
        guard let deadline = when.deadline else {
            let start = when.start(at: now)
            return timed(rider, mode: mode, live: live, at: start, seen: TripWhen.seen(start, now: now))
        }
        return timed(rider, mode: mode, live: live, arriving: deadline, now: now)
    }

    /// The latest start that still gets there by `deadline`, with the usual minutes in hand at the first platform. When
    /// even leaving now is too late, it is timed from now and isn't `inTime`.
    private func timed(_ rider: PlanRider, mode: Int?, live: LiveTransit, arriving deadline: Date, now: Date) -> TripOption {
        guard kind != .apple else { return self }
        func leaving(_ date: Date) -> TripOption {
            let start = max(now, date)
            return timed(rider, mode: mode, live: live, at: start, seen: TripWhen.seen(start, now: now)).due(deadline)
        }
        let first = leaving(deadline - draft.minutes * 60)
        guard let ride = draft.rides.first else {
            // Whole seconds, rounded to set off sooner, so the rider is never a moment late.
            return leaving(Date(timeIntervalSince1970: (deadline.timeIntervalSince1970 - first.minutes * 60).rounded(.down)))
        }
        // The search chose the run to catch. Street times can differ from its guess, so look a little later, then sooner.
        let reach = first.itinerary.steps.prefix { if case .move = $0 { true } else { false } }.reduce(0.0) { total, step in
            if case .move(let move) = step { total + move.minutes + move.station } else { total }
        }
        let aim = ride.scheduledDeparts.map { $0 - reach * 60 - LiveTransit.margin } ?? deadline - first.minutes * 60
        for minutes in [10.0, 6, 3, 0, -1, -2, -4, -7, -11, -16, -23, -32, -45, -60, -90] {
            let start = aim + minutes * 60
            let way = leaving(start)
            if way.inTime, way.running {
                // Waiting at home beats waiting on the platform.
                guard let later = way.leaveBy(from: way.start ?? start) else { return way }
                let easy = leaving(later)
                return easy.inTime && easy.running ? easy : way
            }
            if start <= now { return way }
        }
        return leaving(now)
    }
}

extension TransitMap {
    /// This timetable as it stands on another date: itself, or without the parts that don't cover that day. Nil when none does.
    func serving(_ date: Date) -> TransitMap? {
        let day = ServiceDay(containing: date, calendar: network.calendar)
        return network.parts.allSatisfy { $0.covers(day) } ? self : TransitMap(parts: network.parts, at: date, calendar: network.calendar)
    }
}
