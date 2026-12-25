import Foundation

/// Made-up telemetry for demo rides, so the ride screen can be explored without a board or GPS.
/// Deterministic per ride day. Never written to disk.
enum DemoRoute {
    /// GPS in the demo reads this much faster than the board, to show a calibration suggestion.
    static let gpsRatio = 1.06

    /// Golden Gate Park in San Francisco: John F Kennedy Drive, once around Stow Lake and on toward the ocean, 3.6 miles.
    /// Road shapes from the US Census Bureau's TIGER/Line files, which are in the public domain.
    private static let drive = Spot.decode(#"cfpeFhxkjV^dAh@rBVd@PTI^GnBKvBG~@[|EGp@UxCEd@[fDc@jF]lDo@dE{@vEW`BCR[tCAhA?PDdB?X@f@HhGFz@R~AXbA^r@`CzDjAvBv@zBLh@@r@Ez@UhA_ApDXlAElDC`@Kt@En@Dj@Ph@JTBj@`@tDZVHZLRZVVDl@Dz@An@Ij@Q`@Sl@Or@?j@Nh@Jf@?f@Kh@UV]HUB[I}AAkABw@XmEBs@?m@Eg@?e@Fe@Pa@XiA_B_Cg@XgACgAEa@M]Um@q@a@o@[i@Si@Yc@[GWHI\Bj@PjAVdERjBBd@El@ShAO\s@pAO`@Kn@MtAKr@SR_@B_@Ci@QUKKUQi@Ek@Do@Ju@Ba@DmDYmA{A`GMp@CdAB|A^lDXrB\zAnAxDRx@FVh@zBzBuAfAm@VKb@Oj@G`@Ff@LlDfBe@\m@`AQj@It@G|EC|OBzDTrDXzDJ`ALlAPfABH"#)

    private struct Profile {
        let start: Date
        let speeds: [Double]        // calibrated mph, one per second
        let battery: [Int]
        let noise: [Double]
    }

    private static func profile(for ride: Ride) -> Profile {
        var random = SeededRandom(seed: UInt64(abs(Int(ride.start.timeIntervalSince1970 / 86400))) &+ 7)
        let seconds = max(240, Int(ride.duration))
        // Two stops with a hard brake in and a hard start out, one burst of speed.
        let stops = [Int(Double(seconds) * 0.3), Int(Double(seconds) * 0.62)]
        let burst = Int(Double(seconds) * 0.8)
        // Uneven the way riders are: slow swings, small corrections and never the same twice.
        let phases = (0..<3).map { _ in random.next() * 2 * .pi }
        // Cruise so the distance matches the ride's board miles, allowing for stops.
        let average = max(6, ride.miles * 3600 / Double(seconds))
        let cruise = average * 1.12
        var speeds: [Double] = []
        var v = 0.0
        for t in 0..<seconds {
            let time = Double(t)
            var target = cruise * (1 + 0.13 * sin(time / 41 + phases[0]) + 0.09 * sin(time / 17 + phases[1])
                                   + 0.05 * sin(time / 6.3 + phases[2]))
            var rise = 1.4, fall = 2.0
            for stop in stops {
                if (stop - 2..<stop + 10).contains(t) { target = 0; fall = 6.5 }
                if (stop + 10..<stop + 14).contains(t) { rise = 5.5 }
            }
            if (burst..<burst + 7).contains(t) { target = max(13, cruise * 1.6); rise = 2.2 }
            if t >= seconds - 4 { target = 0 }
            v = target > v ? min(target, v + rise) : max(target, v - fall)
            speeds.append(v)
        }
        // The integral of one-second readings must equal the recorded odometer distance.
        let scale = ride.miles * 3600 / speeds.reduce(0, +)
        speeds = speeds.map { $0 * scale }
        // Climbs cost more. The shares add up to the ride's whole drop, so the graph ends on the ride's last reading.
        let effort = speeds.enumerated().map { t, speed in
            speed * (1 + max(0, cos(Double(t) / Double(seconds) * .pi * 3)))
        }
        let total = max(1, effort.reduce(0, +))
        let drop = Double(max(1, ride.initial - ride.remaining))
        var used = 0.0, battery: [Int] = []
        for share in effort {
            used += share / total * drop
            battery.append(max(ride.remaining, ride.initial - Int(used + 0.000_001)))
        }
        return Profile(start: ride.start, speeds: speeds, battery: battery,
                       noise: speeds.map { _ in random.next() - 0.5 })
    }

    static func make(for ride: Ride) -> RideRoute {
        let profile = profile(for: ride)
        let places = places(profile)
        var sampler = RouteSampler()
        let count = profile.speeds.count
        // A ride of a few seconds hasn't climbed a hill.
        let hills = min(1, ride.miles / 2)
        for (t, mph) in profile.speeds.enumerated() {
            let phase = Double(t) / Double(count)
            let altitude = 40 + hills * (22 * sin(phase * .pi * 3) + 6 * sin(phase * .pi * 11))
            sampler.consider(RoutePoint(
                time: profile.start.addingTimeInterval(Double(t)), latitude: places[t].spot.lat, longitude: places[t].spot.lon,
                altitude: altitude, verticalAccuracy: 4, horizontalAccuracy: 5,
                gpsSpeed: mph * gpsRatio / RideAnalysis.mphPerMetersPerSecond, battery: profile.battery[t],
                boardMPH: mph, power: nil, mode: ride.mode))
        }
        return RideRoute(rideID: ride.id, start: ride.start, points: sampler.kept, finished: true, interrupted: false)
    }

    /// Where the rider is on the drive each second, and which way the road runs there.
    private static func places(_ profile: Profile) -> [(spot: Spot, course: Double)] {
        var along = 0.0, index = 0, begins = 0.0
        return profile.speeds.map { mph in
            var length = drive[index].meters(to: drive[index + 1])
            while along > begins + length, index < drive.count - 2 {
                begins += length
                index += 1
                length = drive[index].meters(to: drive[index + 1])
            }
            let a = drive[index], b = drive[index + 1], share = min(1, max(0, (along - begins) / max(length, 0.1)))
            along += mph * gpsRatio / RideAnalysis.mphPerMetersPerSecond
            let east = (b.lon - a.lon) * cos(a.lat * .pi / 180)
            return (Spot(lat: a.lat + (b.lat - a.lat) * share, lon: a.lon + (b.lon - a.lon) * share),
                    (atan2(east, b.lat - a.lat) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360))
        }
    }

    static func log(for ride: Ride) -> RideLog {
        let profile = profile(for: ride), places = places(profile)
        var log = RideLog(rideID: ride.id, start: ride.start, finished: true)
        for (t, mph) in profile.speeds.enumerated() {
            let time = profile.start.addingTimeInterval(Double(t))
            log.board.append(BoardSample(time: time, stockMPH: mph / ride.setup.factor,
                                         battery: profile.battery[t], mode: ride.mode, charging: false, power: nil))
            log.gps.append(GPSSpeedSample(
                time: time.addingTimeInterval(0.3),
                speed: (mph * gpsRatio + profile.noise[t] * 0.2) / RideAnalysis.mphPerMetersPerSecond,
                speedAccuracy: 0.3, horizontalAccuracy: 5,
                course: places[t].course, courseAccuracy: 5))
        }
        return log
    }

    /// A Watch heart rate that follows effort with a lag, with an adrenaline rise after the
    /// burst of speed, recorded the way the Watch records it.
    static func heartRate(for ride: Ride) -> HeartRateTrace? {
        let profile = profile(for: ride)
        let count = profile.speeds.count
        let burst = Int(Double(count) * 0.8)
        var recorder = HeartRateRecorder(start: profile.start)
        var bpm = 96.0
        for (t, mph) in profile.speeds.enumerated() {
            var target = 92 + mph * 2.4
            if (burst..<burst + 40).contains(t) { target += 24 }
            // Heart rate settles over about 15 seconds.
            bpm += (target - bpm) / 15
            recorder.add(bpm + profile.noise[t] * 3, at: profile.start.addingTimeInterval(Double(t)))
        }
        return recorder.trace
    }
}

/// Deterministic values so each demo ride keeps the same shape.
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9 : seed }
    mutating func next() -> Double {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Double(state % 10_000) / 10_000
    }
}
