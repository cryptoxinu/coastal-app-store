import XCTest
@testable import Coastal

/// The Watch app's packet decoder from build 20: a Watch not yet updated decodes with this.
private struct OldWatchNav: Codable {
    struct Point: Codable { let lat: Double; let lon: Double }
    struct Transit: Codable {
        let line: String
        let board: String
        let exit: String
        let stops: Int
        let stopsLeft: Int?
    }
    struct Tap: Codable {
        enum Kind: String, Codable { case turn, alert }
        let id: String
        let kind: Kind
    }
    var version = 1
    let trip: UUID
    let sequence: Int
    let sentAt: Date
    let validUntil: Date
    var ended = false
    var leg: String
    var title: String
    var symbol: String
    var distance: String?
    var text: String
    var status: String?
    var progress: Double
    var path: [Point] = []
    var position: Point?
    var transit: Transit?
    var tap: Tap?
}

final class WatchTests: XCTestCase {
    private func packet(at time: Date, connected: Bool = true, rideStart: Date? = nil,
                        readings: [WatchMetric: WatchReading]? = nil,
                        dashboard: WatchDashboard = WatchDashboard()) -> WatchPacket {
        let values = readings ?? [
            .speed: WatchReading(value: "12.0", unit: "mph", validUntil: time.addingTimeInterval(3)),
            .battery: WatchReading(value: "82", unit: "%", validUntil: time.addingTimeInterval(35)),
            .range: WatchReading(value: "6.8", unit: "mi", validUntil: time.addingTimeInterval(35)),
            .odometer: WatchReading(value: "327.4", unit: "mi", validUntil: time.addingTimeInterval(10)),
        ]
        return WatchPacket(sentAt: time, connected: connected, recording: connected && rideStart != nil,
                           dashboard: dashboard, setup: "80 mm · 68T", readings: connected ? values : [:],
                           rideStart: rideStart)
    }

    func testReceiverRejectsATardySummaryAndCachedReadingsAfterSwitch() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var store = WatchPacketStore(defaults: defaults)
        let now = Date.now
        let old = packet(at: now.addingTimeInterval(-1))
        store.save(packet(at: old.sentAt, connected: false), readings: old, at: old.sentAt)
        var switched = packet(at: now, connected: false)
        switched.noBoard = true
        store.save(switched, readings: nil, at: now)
        store.saveReadings(old)
        let loaded = store.load()
        XCTAssertEqual(loaded.latest, switched)
        XCTAssertNil(loaded.readings)
        let summary = try XCTUnwrap(WatchComplication(readings: old, settings: old.dashboard))
        XCTAssertFalse(switched.acceptsReadings(at: summary.asOf))
        XCTAssertFalse(switched.acceptsReadings(at: now))
        XCTAssertTrue(switched.acceptsReadings(at: now.addingTimeInterval(1)))
    }

    // MARK: Commands

    func testCommandRoundTripAndRejectsStaleFutureOrForeignData() throws {
        let now = Date.now
        for kind in [WatchCommandKind.startRide, .endRide] {
            let command = WatchCommand(kind: kind, issuedAt: now)
            XCTAssertEqual(WatchCommand.decode(try command.encoded(), now: now.addingTimeInterval(2)), command)
        }
        let old = try WatchCommand(kind: .startRide, issuedAt: now.addingTimeInterval(-31)).encoded()
        XCTAssertNil(WatchCommand.decode(old, now: now))
        let future = try WatchCommand(kind: .startRide, issuedAt: now.addingTimeInterval(31)).encoded()
        XCTAssertNil(WatchCommand.decode(future, now: now))
        XCTAssertNil(WatchCommand.decode(WatchPacket.refresh, now: now))
        XCTAssertNil(WatchCommand.decode(Data("coastal.command:{\"kind\":\"lights\",\"issuedAt\":0}".utf8), now: now))
        let body = try JSONEncoder().encode(WatchCommand(kind: .startRide, issuedAt: now))
        XCTAssertNil(WatchCommand.decode(body, now: now), "A command needs its prefix")
        XCTAssertNil(WatchCommand.decode(WatchCommand.prefix + Data(repeating: 32, count: 400), now: now))
    }

    func testRideNoticeRoundTripsAndOlderPacketsStillDecode() throws {
        let now = Date.now
        var failed = packet(at: now, connected: false)
        failed.rideNotice = "No ride. Board didn’t answer"
        let data = try JSONEncoder().encode(failed)
        XCTAssertEqual(try JSONDecoder().decode(WatchPacket.self, from: data), failed)
        XCTAssertTrue(failed.stateChanged(since: packet(at: now, connected: false)),
                      "A failed start must reach the Watch even when nothing else changed")
        // An iPhone that hasn't updated yet sends no notice.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["rideNotice"] = nil
        let older = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNil(try JSONDecoder().decode(WatchPacket.self, from: older).rideNotice)
        XCTAssertEqual(WatchCommandReply.cancelled.outcome, .idle)
    }

    /// The iPhone says "Saving", then can't save. That can happen before its first answer reaches the Watch.
    func testALateFailureReplacesTheAnswerOnTheWatch() {
        let tap = Date.now
        var failed = packet(at: tap.addingTimeInterval(1), connected: false)
        failed.rideNotice = "Ride not saved yet. Check iPhone"
        let answered = tap.addingTimeInterval(2)
        let refused = WatchCommandReply.refused("Ride not saved yet. Check iPhone")
        XCTAssertEqual(WatchCommandReply.finishing.failure(in: failed, sent: tap, answered: answered), refused)
        XCTAssertNil(WatchCommandReply.starting.failure(in: failed, sent: tap, answered: answered),
                     "An earlier start's notice says nothing about this one")
        XCTAssertEqual(WatchCommandReply.starting.failure(in: failed, sent: tap, answered: tap), refused)
        XCTAssertNil(WatchCommandReply.saved.failure(in: failed, sent: tap, answered: tap))
        failed.rideNotice = nil
        XCTAssertNil(WatchCommandReply.finishing.failure(in: failed, sent: tap, answered: tap))
    }

    /// "Saving on iPhone" becomes "Ride saved" once a packet shows the ride is over, whichever arrives first.
    func testSavingBecomesSavedWhenThePhoneStopsRecording() {
        let tap = Date.now, ride = tap - 600
        let riding = packet(at: tap - 1, rideStart: ride)
        let end = WatchCommand(kind: .endRide, issuedAt: tap, ride: ride)
        let over = packet(at: tap + 2, connected: false)

        var replyFirst = WatchRideStatus()
        replyFirst.sent(end, latest: riding)
        replyFirst.answered(.finishing, to: end, latest: riding, at: tap + 1)
        XCTAssertEqual(replyFirst.shown(at: tap + 1), .finishing)
        XCTAssertFalse(replyFirst.heard(packet(at: tap + 1.5, rideStart: ride), at: tap + 1.5))
        XCTAssertEqual(replyFirst.shown(at: tap + 1.5), .finishing, "Still recording")
        XCTAssertFalse(replyFirst.heard(over, at: tap + 2))
        XCTAssertEqual(replyFirst.shown(at: tap + 2), .saved)

        var packetFirst = WatchRideStatus()
        packetFirst.sent(end, latest: riding)
        packetFirst.heard(over, at: tap + 2)
        packetFirst.answered(.finishing, to: end, latest: over, at: tap + 3)
        XCTAssertEqual(packetFirst.shown(at: tap + 3), .saved)

        // The Watch clock runs ahead of iPhone's, and the packet is the last one before iPhone goes quiet.
        var ahead = WatchRideStatus()
        ahead.sent(end, latest: packet(at: tap - 4, rideStart: ride))
        ahead.answered(.finishing, to: end, latest: packet(at: tap - 4, rideStart: ride), at: tap + 1)
        ahead.heard(packet(at: tap - 2, connected: false), at: tap + 2)
        XCTAssertEqual(ahead.shown(at: tap + 2), .saved)
    }

    func testSavedIsNeverClaimedForARideThatWasNot() {
        let tap = Date.now, ride = tap - 600
        let riding = packet(at: tap - 1, rideStart: ride)
        let end = WatchCommand(kind: .endRide, issuedAt: tap, ride: ride)
        var failed = packet(at: tap + 2, connected: false)
        failed.rideNotice = "Ride not saved yet. Check iPhone"
        var status = WatchRideStatus()
        status.sent(end, latest: riding)
        status.answered(.finishing, to: end, latest: riding, at: tap + 1)
        XCTAssertTrue(status.heard(failed, at: tap + 2))
        status.heard(packet(at: tap + 70, connected: false), at: tap + 70)
        XCTAssertEqual(status.shown(at: tap + 70), .refused("Ride not saved yet. Check iPhone"),
                       "The notice ending isn't the ride being saved")
    }

    func testStartingClearsOnceTheRideRecords() {
        let tap = Date.now
        let before = packet(at: tap - 1)
        let riding = packet(at: tap + 3, rideStart: tap + 2)
        let start = WatchCommand(kind: .startRide, issuedAt: tap)
        for reply in [WatchCommandReply.starting, .connecting, .recording] {
            var replyFirst = WatchRideStatus()
            replyFirst.sent(start, latest: before)
            replyFirst.answered(reply, to: start, latest: before, at: tap + 1)
            replyFirst.heard(packet(at: tap + 2), at: tap + 2)
            XCTAssertEqual(replyFirst.shown(at: tap + 2), reply)
            replyFirst.heard(riding, at: tap + 3)
            XCTAssertNil(replyFirst.shown(at: tap + 3))

            var packetFirst = WatchRideStatus()
            packetFirst.sent(start, latest: before)
            packetFirst.heard(riding, at: tap + 3)
            packetFirst.answered(reply, to: start, latest: riding, at: tap + 4)
            XCTAssertNil(packetFirst.shown(at: tap + 4))
        }
    }

    func testAnswersDoNotStayOnTheRidePageForEver() throws {
        let tap = Date.now
        let start = WatchCommand(kind: .startRide, issuedAt: tap)
        var starting = WatchRideStatus()
        starting.sent(start, latest: nil)
        starting.answered(.connecting, to: start, latest: nil, at: tap)
        XCTAssertEqual(starting.expires, tap + WatchCommand.startWindow, "The page is drawn again then")
        XCTAssertEqual(starting.shown(at: tap + WatchCommand.startWindow - 1), .connecting)
        XCTAssertNil(starting.shown(at: tap + WatchCommand.startWindow))

        let end = WatchCommand(kind: .endRide, issuedAt: tap, ride: tap - 600)
        var saved = WatchRideStatus()
        saved.sent(end, latest: nil)
        saved.answered(.saved, to: end, latest: nil, at: tap)
        XCTAssertEqual(saved.shown(at: tap + 59), .saved)
        XCTAssertNil(saved.shown(at: try XCTUnwrap(saved.expires)))

        var refused = WatchRideStatus()
        refused.show(.refused("Connect board on iPhone"), at: tap)
        XCTAssertNil(refused.expires)
        XCTAssertNotNil(refused.shown(at: tap + 600), "What to do stays until the next try")
    }

    func testReplyDecodingIsBoundedAndRoundTrips() throws {
        let reply = WatchCommandReply.refused("Connect board on iPhone")
        XCTAssertEqual(WatchCommandReply.decode(try JSONEncoder().encode(reply)), reply)
        XCTAssertNil(WatchCommandReply.decode(Data()))
        XCTAssertNil(WatchCommandReply.decode(Data(repeating: 1, count: 2000)))
    }

    /// Release20-Rides L6: a request the Watch couldn't send yet says it's waiting while it will still be retried, and
    /// only says iPhone isn't reachable once it's too old to send.
    func testAnUnsentCommandWaitsUntilItIsTooOld() {
        let issued = Date(timeIntervalSince1970: 1_800_000_000)
        let command = WatchCommand(kind: .startRide, issuedAt: issued)
        XCTAssertEqual(command.unsent(at: issued + 5), .waiting)
        XCTAssertEqual(command.unsent(at: issued + WatchCommand.maxAge - 1), .waiting)
        XCTAssertEqual(command.unsent(at: issued + WatchCommand.maxAge), .refused("iPhone not reachable"))
        XCTAssertEqual(WatchCommandReply.waiting.message, "Waiting for iPhone…")
    }

    func testCommandPolicyNeverStartsWithoutAReadyBoard() {
        func decide(_ kind: WatchCommandKind, _ context: WatchRideContext) -> WatchCommandDecision {
            WatchCommandPolicy.decide(kind, context: context)
        }
        XCTAssertEqual(decide(.startRide, WatchRideContext()), .reply(.refused("Connect board on iPhone")))
        XCTAssertEqual(decide(.startRide, WatchRideContext(live: true)), .requestStart)
        XCTAssertEqual(decide(.startRide, WatchRideContext(live: true, recording: true)), .reply(.recording))
        XCTAssertEqual(decide(.startRide, WatchRideContext(live: true, busy: true)),
                       .reply(.refused("iPhone is busy. Try again.")))
        XCTAssertEqual(decide(.startRide, WatchRideContext(busy: true)),
                       .reply(.refused("iPhone is busy. Try again.")))
        XCTAssertEqual(decide(.endRide, WatchRideContext(live: true)), .reply(.idle))
        XCTAssertEqual(decide(.endRide, WatchRideContext(live: true, recording: true)), .requestFinish)
        XCTAssertEqual(decide(.endRide, WatchRideContext(recording: true)), .requestFinish,
                       "A ride can be finished while the board link is down")
        XCTAssertEqual(decide(.endRide, WatchRideContext(live: true, recording: true, busy: true)), .reply(.finishing))
        for kind in [WatchCommandKind.startRide, .endRide] {
            XCTAssertEqual(decide(kind, WatchRideContext(demo: true, live: true, recording: true)),
                           .reply(.refused("Demo mode on iPhone")))
        }
    }

    // MARK: Ride link

    func testWatchJoinsPhoneRideOnlyWhenEnabledRecentAndInForeground() {
        let now = Date.now
        var settings = WatchDashboard()
        let ride = now.addingTimeInterval(-20)
        var link = WatchRideLink()
        XCTAssertEqual(link.observe(packet(at: now, rideStart: ride), at: now, workoutRunning: false, foreground: true),
                       .none, "Auto-start is off by default")
        settings.startsWithPhoneRide = true
        let enabled = packet(at: now, rideStart: ride, dashboard: settings)
        XCTAssertEqual(link.observe(enabled, at: now, workoutRunning: false, foreground: false), .none)
        XCTAssertEqual(link.observe(enabled, at: now.addingTimeInterval(9), workoutRunning: false, foreground: true),
                       .none, "Cached packets never start a workout")
        let old = packet(at: now, rideStart: now.addingTimeInterval(-700), dashboard: settings)
        XCTAssertEqual(link.observe(old, at: now, workoutRunning: false, foreground: true), .none)
        XCTAssertEqual(link.observe(enabled, at: now, workoutRunning: false, foreground: true), .startWorkout)
        XCTAssertEqual(link.observe(enabled, at: now, workoutRunning: false, foreground: true), .none,
                       "The same ride is joined once")
    }

    func testEndingOnEitherDeviceEndsBothButNotAWatchOnlyRide() {
        let now = Date.now
        let ride = now.addingTimeInterval(-60)
        var link = WatchRideLink()
        XCTAssertEqual(link.observe(packet(at: now), at: now, workoutRunning: true, foreground: true), .none,
                       "A watch-only ride keeps going when the phone has no ride")
        XCTAssertEqual(link.observe(packet(at: now, rideStart: ride), at: now, workoutRunning: true, foreground: false), .none)
        XCTAssertEqual(link.linkedRide, ride)
        let stale = packet(at: now.addingTimeInterval(-20))
        XCTAssertEqual(link.observe(stale, at: now, workoutRunning: true, foreground: false), .none)
        let offline = packet(at: now, connected: false, rideStart: ride)
        XCTAssertEqual(link.observe(offline, at: now, workoutRunning: true, foreground: false), .none,
                       "A board link drop is not the end of the phone ride")
        XCTAssertEqual(link.observe(packet(at: now.addingTimeInterval(1)), at: now.addingTimeInterval(1),
                                    workoutRunning: true, foreground: false), .endWorkout)
        XCTAssertNil(link.linkedRide)

        var late = WatchRideLink()
        XCTAssertEqual(late.observe(packet(at: now, rideStart: ride), at: now, workoutRunning: true, foreground: false), .none)
        XCTAssertEqual(late.observe(packet(at: now.addingTimeInterval(1)), at: now.addingTimeInterval(90),
                                    workoutRunning: true, foreground: false), .endWorkout,
                       "A ride-ended packet sent after the link ends the workout even when delivered late")
        var unlinked = WatchRideLink()
        XCTAssertEqual(unlinked.observe(packet(at: now.addingTimeInterval(1)), at: now.addingTimeInterval(90),
                                        workoutRunning: true, foreground: false), .none)

        var settings = WatchDashboard()
        settings.startsWithPhoneRide = true
        var ended = WatchRideLink()
        ended.workoutEnded(phoneRide: ride)
        XCTAssertEqual(ended.observe(packet(at: now, rideStart: ride, dashboard: settings), at: now,
                                     workoutRunning: false, foreground: true), .none,
                       "A ride the rider ended on the watch is not rejoined")
    }

    /// Tap Join, and the ride ends on iPhone before another packet of it arrives.
    func testJoiningARideThatEndsAtOnceEndsTheWorkout() {
        let now = Date.now, ride = now.addingTimeInterval(-60)
        var link = WatchRideLink()
        link.join(packet(at: now, rideStart: ride))
        XCTAssertEqual(link.linkedRide, ride)
        XCTAssertNotNil(link.expires, "A phone that then goes quiet ends it too")
        XCTAssertEqual(link.observe(packet(at: now.addingTimeInterval(1)), at: now.addingTimeInterval(1),
                                    workoutRunning: true, foreground: true), .endWorkout)
        // The same when the Watch joined on its own.
        var settings = WatchDashboard()
        settings.startsWithPhoneRide = true
        var own = WatchRideLink()
        XCTAssertEqual(own.observe(packet(at: now, rideStart: ride, dashboard: settings), at: now,
                                   workoutRunning: false, foreground: true), .startWorkout)
        XCTAssertNotNil(own.expires)
        XCTAssertEqual(own.observe(packet(at: now.addingTimeInterval(1), dashboard: settings), at: now.addingTimeInterval(1),
                                   workoutRunning: true, foreground: true), .endWorkout)
        var none = WatchRideLink()
        none.join(packet(at: now))
        XCTAssertNil(none.linkedRide)
    }

    /// Coastal is killed on the Watch during a ride. Its workout runs on, so the ride's end, or a silent iPhone, still
    /// has to end it once Coastal is back.
    func testARelaunchedWatchStillEndsTheWorkoutWithItsRide() throws {
        let now = Date.now, ride = now.addingTimeInterval(-60)
        var link = WatchRideLink()
        link.join(packet(at: now, rideStart: ride))
        XCTAssertTrue(link.differs(from: WatchRideLink()))
        let saved = try JSONEncoder().encode(link), over = packet(at: now + 5)

        var back = try WatchRideLink(saved: saved)
        XCTAssertEqual(back.observe(over, at: now + 6, workoutRunning: false, foreground: true), .none, "The workout isn't found yet")
        XCTAssertNil(back.expires)
        XCTAssertFalse(back.expire(at: now + 7200))
        back.settle(running: true)
        XCTAssertEqual(back.linkedRide, ride)
        XCTAssertEqual(back.observe(over, at: now + 60, workoutRunning: true, foreground: true), .endWorkout)

        var silent = try WatchRideLink(saved: saved)
        silent.settle(running: true, at: now + 5)
        XCTAssertTrue(silent.expire(at: now + WatchRideLink.quiet))

        // Back after longer than that: the iPhone gets a moment to say the ride is still on before the workout ends.
        var away = try WatchRideLink(saved: saved)
        let found = now + 2 * WatchRideLink.quiet
        away.settle(running: true, at: found)
        XCTAssertFalse(away.expire(at: found + 1), "The iPhone hasn't been heard yet")
        var heard = away
        XCTAssertEqual(heard.observe(packet(at: found + 10, rideStart: ride), at: found + 10, workoutRunning: true, foreground: false), .none)
        XCTAssertFalse(heard.expire(at: found + 120), "Still riding")
        XCTAssertTrue(away.expire(at: found + WatchRideLink.recoveryGrace), "Still silent")

        // No workout to find: the link goes, and the ride isn't joined again by itself.
        var gone = try WatchRideLink(saved: saved)
        gone.settle(running: false)
        XCTAssertNil(gone.linkedRide)
        XCTAssertEqual(gone.handledRide, ride)
    }

    /// Up to 30 s waiting to be sent, then up to 45 s while iPhone reaches the board.
    func testAStartCanBeTakenBackForAsLongAsItCanStillBeginARide() {
        let sent = Date.now
        XCTAssertTrue(WatchCommand.mayStillStart(sent: sent, at: sent + 75))
        XCTAssertFalse(WatchCommand.mayStillStart(sent: sent, at: sent + 120))
    }

    func testASilentPhoneEndsTheLinkButAShortGapDoesNot() {
        let now = Date.now
        let ride = now.addingTimeInterval(-60)
        var link = WatchRideLink()
        XCTAssertNil(link.expires)
        XCTAssertFalse(link.expire(at: now))
        _ = link.observe(packet(at: now, rideStart: ride), at: now, workoutRunning: true, foreground: false)
        let gap = now.addingTimeInterval(610)
        XCTAssertFalse(link.expire(at: gap), "Longer than a ride waits for its board")
        XCTAssertEqual(link.linkedRide, ride)
        _ = link.observe(packet(at: gap, connected: false, rideStart: ride), at: gap, workoutRunning: true, foreground: false)
        XCTAssertEqual(link.expires, gap.addingTimeInterval(WatchRideLink.quiet), "Counted from the last packet of the ride")
        XCTAssertFalse(link.expire(at: now.addingTimeInterval(WatchRideLink.quiet + 1)))
        let end = gap.addingTimeInterval(WatchRideLink.quiet)
        XCTAssertTrue(link.expire(at: end))
        XCTAssertNil(link.linkedRide)
        XCTAssertNil(link.expires)
        XCTAssertFalse(link.expire(at: end), "Once")
        var settings = WatchDashboard()
        settings.startsWithPhoneRide = true
        XCTAssertEqual(link.observe(packet(at: end, rideStart: ride, dashboard: settings), at: end,
                                    workoutRunning: false, foreground: true), .none, "Not joined again by itself")
    }

    /// The board is off or iPhone is out of reach: no packets come, and the ride goes on.
    func testAQuietPhoneIsStillRecording() throws {
        let now = Date.now, ride = now - 60
        let last = packet(at: now, connected: false, rideStart: ride)
        XCTAssertEqual(last.standingRide(at: now, ended: nil), ride)
        XCTAssertEqual(last.standingRide(at: now + 9, ended: nil), ride)
        XCTAssertEqual(last.standingRide(at: now + 610, ended: nil), ride, "As long as a ride waits for its board")
        XCTAssertEqual(last.rideStandsUntil, now + WatchRideLink.quiet, "The page is drawn again then")
        XCTAssertNil(last.standingRide(at: now + WatchRideLink.quiet, ended: nil))
        XCTAssertFalse(last.isRecent(at: now + 9), "Joining by itself and charging still need a recent packet")
        let over = packet(at: now + 1)
        XCTAssertNil(over.standingRide(at: now + 1, ended: nil))
        XCTAssertNil(over.rideStandsUntil)
    }

    /// iPhone was killed mid-ride. It answers the End, and no packet follows.
    func testAnAnswerThatTheRideIsOverClearsIt() {
        let now = Date.now, ride = now - 600
        let last = packet(at: now, rideStart: ride)
        let end = WatchCommand(kind: .endRide, issuedAt: now + 60, ride: ride)
        for reply in [WatchCommandReply.idle, .saved, .otherRide] {
            var status = WatchRideStatus()
            status.sent(end, latest: last)
            status.answered(reply, to: end, latest: last, at: now + 61)
            XCTAssertNil(last.standingRide(at: now + 61, ended: status.endedRide))
            let next = packet(at: now + 90, rideStart: now + 80)
            XCTAssertEqual(next.standingRide(at: now + 90, ended: status.endedRide), now + 80, "A newer ride shows")
        }
        for reply in [WatchCommandReply.finishing, .refused("iPhone not reachable")] {
            var status = WatchRideStatus()
            status.sent(end, latest: last)
            status.answered(reply, to: end, latest: last, at: now + 61)
            XCTAssertEqual(last.standingRide(at: now + 61, ended: status.endedRide), ride)
        }
        // Taking back a start says nothing about a ride begun on iPhone.
        let withdrawal = WatchCommand(kind: .endRide, issuedAt: now + 60, withdraws: now + 50)
        var status = WatchRideStatus()
        status.sent(withdrawal, latest: last)
        status.answered(.otherRide, to: withdrawal, latest: last, at: now + 61)
        XCTAssertEqual(last.standingRide(at: now + 61, ended: status.endedRide), ride)
    }

    func testJoiningFromAnOldPacketAsksThePhoneFirst() {
        let now = Date.now, ride = now - 300, sent = now - 120
        let last = packet(at: sent, connected: false, rideStart: ride)
        let check = WatchJoinCheck(ride: ride, asked: now)
        XCTAssertEqual(check.result(last, answer: false, at: now), .wait, "The cached packet proves nothing")
        XCTAssertEqual(check.result(last, answer: true, at: now + 1), .join, "iPhone says it's still the latest")
        XCTAssertEqual(check.result(packet(at: now + 1, rideStart: ride), answer: false, at: now + 1), .join)
        XCTAssertEqual(check.result(packet(at: now + 1), answer: false, at: now + 1), .over)
        XCTAssertEqual(check.result(packet(at: sent + 5), answer: true, at: now + 1), .over)
        XCTAssertEqual(check.result(packet(at: now + 1, rideStart: now), answer: true, at: now + 1), .over,
                       "Another ride is the rider's to join")
        XCTAssertEqual(check.result(last, answer: true, at: check.expires), .wait, "Long after the tap nothing starts")
    }

    func testARideOnThePhoneCanAlwaysBeEndedFromTheWatch() {
        XCTAssertEqual(WatchRideAction.offered(phoneRecording: true, healthAllowed: true), [.join, .end])
        XCTAssertEqual(WatchRideAction.offered(phoneRecording: true, healthAllowed: false), [.end])
        XCTAssertEqual(WatchRideAction.offered(phoneRecording: false, healthAllowed: true), [.start])
        XCTAssertEqual(WatchRideAction.offered(phoneRecording: false, healthAllowed: false), [.start])
    }

    func testPhoneLaunchesWatchWorkoutOncePerPhoneStartedRide() {
        let now = Date.now
        var auto = WatchAutoStart()
        XCTAssertFalse(auto.observe(rideStart: nil, enabled: true, at: now))
        XCTAssertFalse(auto.observe(rideStart: now, enabled: false, at: now))
        XCTAssertFalse(auto.observe(rideStart: now, enabled: true, at: now), "Already seen while disabled")
        let second = now.addingTimeInterval(600)
        XCTAssertTrue(auto.observe(rideStart: second, enabled: true, at: second))
        XCTAssertFalse(auto.observe(rideStart: second, enabled: true, at: second))
        let third = now.addingTimeInterval(1200)
        auto.watchRequestedStart(at: third)
        XCTAssertFalse(auto.observe(rideStart: third, enabled: true, at: third.addingTimeInterval(4)),
                       "The watch already runs a workout for its own ride")
        let fourth = now.addingTimeInterval(1800)
        XCTAssertTrue(auto.observe(rideStart: fourth, enabled: true, at: fourth))
    }

    // MARK: Settings

    func testOlderDashboardDecodesWithDefaultsAndResetStaysEqual() throws {
        let saved = Data("""
        {"main":"battery","left":"speed","right":"trip","accent":"mint","showIcons":false,
         "showSetup":true,"firstPage":"gps","rightIcon":"star.fill"}
        """.utf8)
        var layout = try JSONDecoder().decode(WatchDashboard.self, from: saved)
        XCTAssertEqual(layout.main, .battery)
        XCTAssertEqual(layout.openingPage, .gps)
        XCTAssertEqual(layout.pages, WatchDashboard.defaultPages)
        XCTAssertFalse(layout.startsWithPhoneRide)
        XCTAssertTrue(layout.savesToHealth)
        XCTAssertFalse(layout.showsHeartRate)
        XCTAssertEqual(layout.complication, .battery)
        layout.startsWithPhoneRide = true
        layout.savesToHealth = false
        layout.showsHeartRate = true
        layout.complication = .range
        layout.pages = [.dashboard, .ride]
        let round = try JSONDecoder().decode(WatchDashboard.self, from: JSONEncoder().encode(layout))
        XCTAssertEqual(round, layout)

        var reset = WatchDashboard()
        reset.startsWithPhoneRide = true
        reset.startsWithPhoneRide = false
        reset.savesToHealth = false
        reset.savesToHealth = true
        reset.complication = .odometer
        reset.complication = .battery
        reset.pages = [.board]
        reset.pages = WatchDashboard.defaultPages
        XCTAssertEqual(reset, WatchDashboard())
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(reset), as: UTF8.self).contains("pageOrder"))
    }

    /// An older Watch app's schema. Its WatchPage has no Ride case and
    /// its receiver drops a packet that fails to decode.
    private struct OlderDashboard: Decodable {
        enum Page: String, Decodable { case board, gps, dashboard }
        var firstPage: Page?
        var main: WatchMetric
        var left: WatchMetric
        var right: WatchMetric
        var mainIcon: String?
        var leftIcon: String?
        var rightIcon: String?
        var accent: WatchAccent
        var showIcons: Bool
        var showSetup: Bool
    }

    private struct OlderPacket: Decodable {
        let sentAt: Date
        let connected: Bool
        let recording: Bool
        let dashboard: OlderDashboard
        let setup: String
        let readings: [WatchMetric: WatchReading]
        var gpsSpeed: WatchReading?
        var gpsAccuracy: String?
        var gpsHint: String?
    }

    func testRideOpeningPageStillDecodesOnAnOlderWatch() throws {
        let now = Date.now
        for page in WatchPage.allCases {
            var layout = WatchDashboard()
            layout.openingPage = page
            let data = try JSONEncoder().encode(packet(at: now, dashboard: layout))
            let old = try JSONDecoder().decode(OlderPacket.self, from: data)
            XCTAssertEqual(old.dashboard.firstPage?.rawValue, page == .ride || page == .board ? nil : page.rawValue)
            XCTAssertEqual(old.readings[.battery]?.value, "82", "The old Watch keeps its readings")
            let current = try JSONDecoder().decode(WatchPacket.self, from: data)
            XCTAssertEqual(current.dashboard.openingPage, page)
            XCTAssertEqual(current.dashboard, layout)
        }
        // A dashboard saved by an earlier version kept Ride in the old key. It still opens on
        // Ride, and is written back in the form older Watches accept.
        let early = Data(#"{"main":"speed","left":"battery","right":"odometer","accent":"orange","showIcons":true,"showSetup":true,"firstPage":"ride"}"#.utf8)
        let migrated = try JSONDecoder().decode(WatchDashboard.self, from: early)
        XCTAssertEqual(migrated.openingPage, .ride)
        let rewritten = try JSONEncoder().encode(migrated)
        XCTAssertNil(try JSONDecoder().decode(OlderDashboard.self, from: rewritten).firstPage)
        XCTAssertEqual(try JSONDecoder().decode(WatchDashboard.self, from: rewritten).openingPage, .ride)
    }

    /// On a charger the charge leads instead of a speed of zero. The rider's own layout and symbols stay as stored.
    func testAChargingBoardLeadsWithItsCharge() {
        var layout = WatchDashboard()
        layout.rightIcon = "star.fill"
        XCTAssertEqual(layout.rows(charging: false).map(\.metric), [.speed, .battery, .odometer])
        XCTAssertEqual(layout.rows(charging: true), [WatchRow(metric: .battery), WatchRow(metric: .range), WatchRow(metric: .odometer, icon: "star.fill")])
        XCTAssertEqual(layout.main, .speed)

        layout.left = .range
        XCTAssertEqual(layout.rows(charging: true).map(\.metric), [.battery, .range, .odometer], "Range shows once")
        layout.main = .odometer
        layout.right = .trip
        XCTAssertEqual(layout.rows(charging: true).map(\.metric), [.battery, .odometer, .range], "The charge leads even when it wasn't chosen")
        layout = WatchDashboard()
        layout.main = .battery
        layout.left = .mode
        layout.right = .trip
        XCTAssertEqual(layout.rows(charging: true), layout.rows(charging: false))
    }

    func testPagesKeepRideControlsAndOpenToAVisiblePage() {
        var layout = WatchDashboard()
        layout.pages = [.gps, .gps, .board]
        XCTAssertEqual(layout.pages, [.gps, .board, .ride])
        layout.pages = []
        XCTAssertEqual(layout.pages, WatchDashboard.defaultPages)
        layout.pages = [.dashboard]
        XCTAssertEqual(layout.pages, [.dashboard, .ride])
        XCTAssertEqual(layout.startPage, .dashboard, "Board is hidden, so open to the first reading page")
        layout.openingPage = .ride
        XCTAssertEqual(layout.startPage, .ride)
        layout.pages = [.ride]
        layout.openingPage = .gps
        XCTAssertEqual(layout.startPage, .ride)
    }

    func testPreferencesCarryWatchSettingsAcrossSaves() throws {
        var prefs = Preferences()
        prefs.watchLayout.startsWithPhoneRide = true
        prefs.watchLayout.pages = [.board, .ride, .dashboard]
        prefs.watchLayout.complication = .odometer
        let saved = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        XCTAssertEqual(saved.watchLayout, prefs.watchLayout)
        XCTAssertTrue(saved.valid)
    }

    // MARK: Packets and persistence

    func testOlderPacketsDecodeAndStaleSpeedNeverShows() throws {
        let now = Date.now
        let current = packet(at: now, rideStart: now.addingTimeInterval(-30))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(current)) as? [String: Any])
        json["rideStart"] = nil
        let legacy = try JSONDecoder().decode(WatchPacket.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(legacy.rideStart)

        XCTAssertEqual(current.reading(.speed, at: now).value, "12.0")
        XCTAssertEqual(current.reading(.speed, at: now.addingTimeInterval(3)), .missing)
        XCTAssertNil(current.lastKnown(.speed), "Speed is never shown as last known")
        XCTAssertNil(current.lastKnown(.ride))
        XCTAssertEqual(current.lastKnown(.battery)?.value, "82")
        XCTAssertEqual(current.lastKnown(.odometer)?.value, "327.4")
        XCTAssertNil(packet(at: now, connected: false).lastKnown(.battery))
        XCTAssertTrue(current.isRecent(at: now.addingTimeInterval(7)))
        XCTAssertFalse(current.isRecent(at: now.addingTimeInterval(8)))
        XCTAssertFalse(current.isRecent(at: now.addingTimeInterval(-6)))
    }

    /// The Watch clock can run a little behind iPhone's. Every reading allows for the same few seconds.
    func testASlightlySlowWatchClockKeepsLiveReadings() {
        let now = Date.now
        var current = packet(at: now, rideStart: now - 30)
        current.gpsSpeed = WatchReading(value: "11.8", unit: "mph", validUntil: now + 3)
        current.chargingUntil = now + 25
        for behind in [0.5, 5] {
            let watch = now - behind
            XCTAssertTrue(current.isFresh(at: watch))
            XCTAssertEqual(current.reading(.speed, at: watch).value, "12.0")
            XCTAssertEqual(current.liveGPS(at: watch).value, "11.8")
            XCTAssertTrue(current.isCharging(at: watch))
        }
        XCTAssertFalse(current.isFresh(at: now - 6))
        XCTAssertEqual(current.liveGPS(at: now - 6), .missing)
        XCTAssertFalse(current.isCharging(at: now - 6))
        XCTAssertTrue(current.isFresh(at: now + 7))
        XCTAssertFalse(current.isFresh(at: now + 8), "Expiry is unchanged")
        XCTAssertFalse(packet(at: now, connected: false).isFresh(at: now))
    }

    func testWatchStoreRestoresLastPacketsAndThrottlesLiveWrites() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date.now
        var store = WatchPacketStore(defaults: defaults)
        XCTAssertNil(store.load().latest)
        let first = packet(at: now)
        store.save(first, readings: first, at: now)
        let second = packet(at: now.addingTimeInterval(1))
        XCTAssertFalse(store.needsSave(second, at: now.addingTimeInterval(1)))
        store.save(second, readings: second, at: now.addingTimeInterval(1))
        XCTAssertEqual(WatchPacketStore(defaults: defaults).load().latest, first)
        let offline = packet(at: now.addingTimeInterval(2), connected: false)
        XCTAssertTrue(store.needsSave(offline, at: now.addingTimeInterval(2)), "State changes save at once")
        store.save(offline, readings: second, at: now.addingTimeInterval(2))
        let restored = WatchPacketStore(defaults: defaults).load()
        XCTAssertEqual(restored.latest, offline)
        XCTAssertEqual(restored.readings, second)
        XCTAssertEqual(restored.latest?.reading(.speed, at: .now), .missing)
        XCTAssertTrue(store.needsSave(offline, at: now.addingTimeInterval(17)))

        defaults.set(Data("not json".utf8), forKey: WatchPacketStore.latestKey)
        XCTAssertNil(WatchPacketStore(defaults: defaults).load().latest)
        defaults.set(try JSONEncoder().encode(offline), forKey: WatchPacketStore.readingsKey)
        XCTAssertNil(WatchPacketStore(defaults: defaults).load().readings, "Readings need a connected packet")
    }

    // MARK: Complications

    func testComplicationSummaryComesFromLastConnectedReadings() throws {
        let now = Date.now
        var settings = WatchDashboard()
        settings.accent = .blue
        settings.complication = .range
        let summary = try XCTUnwrap(WatchComplication(readings: packet(at: now, rideStart: now), settings: settings))
        XCTAssertEqual(summary.battery, 82)
        XCTAssertEqual(summary.range, "6.8")
        XCTAssertEqual(summary.odometer, "327.4")
        XCTAssertEqual(summary.unit, "mi")
        XCTAssertEqual(summary.asOf, now)
        XCTAssertTrue(summary.riding)
        XCTAssertEqual(summary.focus, .range)
        XCTAssertEqual(summary.accent, .blue)
        XCTAssertFalse(summary.isStale(at: now.addingTimeInterval(29 * 60)))
        XCTAssertTrue(summary.isStale(at: now.addingTimeInterval(30 * 60)))
        XCTAssertNil(WatchComplication(readings: packet(at: now, connected: false), settings: settings))
        XCTAssertNil(WatchComplication(readings: packet(at: now, readings: [:]), settings: settings))
        XCTAssertNil(WatchComplication(readings: nil, settings: settings))
        XCTAssertEqual(WatchComplication(battery: 140, range: nil, odometer: nil, unit: "", asOf: now, riding: false,
                                         accent: .orange, focus: .battery).battery, 100)

        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        summary.save(to: defaults)
        XCTAssertEqual(WatchComplication.load(from: defaults), summary)
        XCTAssertNil(WatchComplication.load(from: nil))
    }

    /// A board that hasn't reported its mode has no range estimate. The complication then read "82% · — left".
    func testAComplicationSaysOnlyWhatItKnows() {
        let read = Date(timeIntervalSince1970: 1_800_000_000)
        func summary(_ battery: Int?, _ range: String?, _ odometer: String?, focus: WatchComplicationFocus = .battery) -> WatchComplication {
            WatchComplication(battery: battery, range: range, odometer: odometer, unit: "mi", asOf: read, riding: false, accent: .orange, focus: focus)
        }
        XCTAssertEqual(summary(82, "6.8", "327.4").mainText, "82% · ≈6.8 mi left")
        XCTAssertEqual(summary(82, nil, "327.4").mainText, "82%")
        XCTAssertEqual(summary(nil, nil, "327.4").mainText, "Charge not read yet")
        XCTAssertEqual(summary(82, "6.8", nil).inlineText(at: read), "82% · ≈6.8 mi")
        XCTAssertEqual(summary(82, nil, nil).inlineText(at: read), "82%")
        XCTAssertEqual(summary(82, "6.8", nil).inlineText(at: read + 9 * 3600), "82% · 9h")
        XCTAssertEqual(summary(82, nil, nil).spokenText, "Battery 82 percent")
        XCTAssertEqual(summary(82, "6.8", nil).spokenText, "Battery 82 percent, about 6.8 mi left")
        XCTAssertEqual(summary(82, "6.8", nil, focus: .range).focusText, "≈6.8 mi")
        XCTAssertNil(summary(82, nil, nil, focus: .range).focusText)
        XCTAssertEqual(summary(82, nil, nil, focus: .range).focusUnit, "", "No unit under a dash")
        XCTAssertEqual(summary(82, nil, nil).focusText, "82%")
    }

    func testAnOldChargeSaysHowOldItIs() throws {
        let read = Date(timeIntervalSince1970: 1_800_000_000)
        let summary = try XCTUnwrap(WatchComplication(readings: packet(at: read), settings: WatchDashboard()))
        XCTAssertEqual(summary.lastRead(at: read + 40), "Last read just now")
        XCTAssertEqual(summary.lastRead(at: read + 9 * 3600), "Last read 9h ago")
        XCTAssertEqual(summary.lastRead(at: read + 3 * 86400), "Last read 3d ago")
    }

    func testComplicationReloadsStayWithinWidgetBudget() {
        let now = Date.now
        func summary(_ battery: Int, riding: Bool = false, focus: WatchComplicationFocus = .battery,
                     at time: Date) -> WatchComplication {
            WatchComplication(battery: battery, range: "6.8", odometer: "327.4", unit: "mi", asOf: time,
                              riding: riding, accent: .orange, focus: focus)
        }
        var policy = ComplicationReloadPolicy()
        XCTAssertTrue(policy.shouldReload(summary(82, at: now), at: now, foreground: false))
        XCTAssertFalse(policy.shouldReload(summary(82, at: now.addingTimeInterval(5)), at: now.addingTimeInterval(5),
                                           foreground: false), "Only the time changed")
        XCTAssertFalse(policy.shouldReload(summary(81, at: now.addingTimeInterval(60)), at: now.addingTimeInterval(60),
                                           foreground: false))
        XCTAssertTrue(policy.shouldReload(summary(77, at: now.addingTimeInterval(90)), at: now.addingTimeInterval(90),
                                          foreground: false), "A five point drop reloads")
        XCTAssertTrue(policy.shouldReload(summary(77, riding: true, at: now.addingTimeInterval(91)),
                                          at: now.addingTimeInterval(91), foreground: false))
        XCTAssertFalse(policy.shouldReload(summary(76, riding: true, at: now.addingTimeInterval(120)),
                                           at: now.addingTimeInterval(120), foreground: true))
        XCTAssertTrue(policy.shouldReload(summary(76, riding: true, at: now.addingTimeInterval(160)),
                                          at: now.addingTimeInterval(160), foreground: true))
        XCTAssertTrue(policy.shouldReload(summary(76, riding: true, focus: .range, at: now.addingTimeInterval(161)),
                                          at: now.addingTimeInterval(161), foreground: false))

        // A two hour ride losing one point every two minutes reloads at most every 20 minutes
        // or each five points: far below WidgetKit's 40 to 70 daily refreshes.
        var ride = ComplicationReloadPolicy()
        var reloads = 0
        for minute in stride(from: 0, through: 120, by: 2) {
            let time = now.addingTimeInterval(Double(minute) * 60)
            if ride.shouldReload(summary(100 - minute / 2, riding: true, at: time), at: time, foreground: false) {
                reloads += 1
            }
        }
        XCTAssertLessThanOrEqual(reloads, 14)
    }

    func testComplicationTransfersKeepAReserveAndSendTheDisconnectSnapshot() {
        let now = Date.now
        func summary(_ battery: Int, at time: Date) -> WatchComplication {
            WatchComplication(battery: battery, range: nil, odometer: "10", unit: "mi", asOf: time,
                              riding: false, accent: .orange, focus: .battery)
        }
        var policy = ComplicationTransferPolicy()
        XCTAssertFalse(policy.shouldSend(summary(80, at: now), at: now, enabled: false, remaining: 50))
        XCTAssertFalse(policy.shouldSend(summary(80, at: now), at: now, enabled: true, remaining: 5))
        XCTAssertTrue(policy.shouldSend(summary(80, at: now), at: now, enabled: true, remaining: 50))
        XCTAssertFalse(policy.shouldSend(summary(79, at: now.addingTimeInterval(60)), at: now.addingTimeInterval(60),
                                         enabled: true, remaining: 49))
        XCTAssertTrue(policy.shouldSend(summary(79, at: now.addingTimeInterval(61)), at: now.addingTimeInterval(61),
                                        enabled: true, remaining: 49, force: true))
        XCTAssertFalse(policy.shouldSend(summary(78, at: now.addingTimeInterval(120)), at: now.addingTimeInterval(120),
                                         enabled: true, remaining: 48))
        XCTAssertTrue(policy.shouldSend(summary(78, at: now.addingTimeInterval(1900)), at: now.addingTimeInterval(1900),
                                        enabled: true, remaining: 48))
        XCTAssertTrue(policy.shouldSend(summary(70, at: now.addingTimeInterval(1910)), at: now.addingTimeInterval(1910),
                                        enabled: true, remaining: 47))
        XCTAssertFalse(policy.shouldSend(summary(60, at: now.addingTimeInterval(1920)), at: now.addingTimeInterval(1920),
                                         enabled: true, remaining: 5, force: true))
    }

    // MARK: Delivery

    func testChargerTransitionsSendImmediatelyAndExpireAtTheEarlierDeadline() {
        let now = Date.now
        let start = ContinuousClock.now
        var delivery = WatchLiveDelivery()
        let off = packet(at: now)
        var on = packet(at: now + 0.1)
        on.chargingUntil = now + 3
        XCTAssertTrue(on.isCharging(at: now + 1))
        XCTAssertFalse(on.isCharging(at: now + 3))
        XCTAssertTrue(on.expirations.contains(now + 3))
        for (index, value) in [off, on, packet(at: now + 0.2)].enumerated() {
            XCTAssertEqual(delivery.next(value, at: start + .milliseconds(index * 100), reachable: true,
                                         requested: false, lowPower: true), .send)
        }
        on.chargingUntil = now + 25
        XCTAssertFalse(on.isCharging(at: now + 9))
        XCTAssertEqual(on.chargingStatus(at: now + 9, last: nil), "Charging at last reading")
        XCTAssertEqual(packet(at: now + 1, connected: false).chargingStatus(at: now + 1, last: on), "Charging at last reading")
        XCTAssertNil(packet(at: now + 1).chargingStatus(at: now + 1, last: on))
    }

    func testLiveDeliveryResetsWhenUnreachableAndSendsRideChangesAtOnce() {
        let now = Date.now
        let start = ContinuousClock.now
        var live = WatchLiveDelivery()
        let idle = packet(at: now)
        XCTAssertEqual(live.next(idle, at: start, reachable: true, requested: false, lowPower: true), .send)
        let next = packet(at: now.addingTimeInterval(0.5))
        XCTAssertEqual(live.next(next, at: start + .milliseconds(500), reachable: true, requested: false, lowPower: true),
                       .schedule(start + .seconds(2)), "Low Power Mode spaces live sends two seconds apart")
        let riding = packet(at: now.addingTimeInterval(0.6), rideStart: now)
        XCTAssertEqual(live.next(riding, at: start + .milliseconds(600), reachable: true, requested: false, lowPower: true),
                       .send, "A ride starting is sent at once")
        XCTAssertEqual(live.next(riding, at: start + .milliseconds(700), reachable: false, requested: true, lowPower: false),
                       .idle)
        XCTAssertEqual(live.next(riding, at: start + .milliseconds(800), reachable: true, requested: false, lowPower: false),
                       .send, "After reachability returns the latest packet goes at once")
    }

    // MARK: Transit packet (S21 §3.7.3 item 5)

    /// The largest transit packet the phone can send, with every new field full, fits 8 KiB at version 1. A Watch
    /// still on the decoder from build 20 reads it and ignores the new fields; today's decoder reads an old phone's packet.
    func testTransitPacketFitsAndOldDecoderIgnoresNewFields() throws {
        let long = WatchNav.clip(String(repeating: "Wwwwwwww ", count: 20))
        let at = Date(timeIntervalSince1970: 1_797_000_000)
        var nav = WatchNav(trip: UUID(), sequence: Int64(Int32.max), sentAt: at, validUntil: at + 30, ended: false, leg: .transit,
                           title: long, symbol: "tram.fill", distance: long, text: long, status: long, progress: 1,
                           tap: .init(id: long, kind: .alert))
        nav.path = (0..<WatchNav.maximumPoints).map { WatchNav.Point(lat: 40.123456789 + Double($0) / 1e4, lon: -73.987654321) }
        nav.position = nav.path.last
        nav.transit = .init(line: long, board: long, exit: long, stops: 99, stopsLeft: 98, action: "Board", toward: long,
                            departs: at + 360, source: "live boarding", next: long)
        nav.transit?.arrives = at + 2400
        nav.street = long
        nav.thenSymbol = "arrow.turn.up.left"
        nav.roundabout = true
        let data = try nav.encoded()
        XCTAssertLessThanOrEqual(data.count, WatchNav.maximumBytes)
        XCTAssertEqual(WatchNav.version, 1, "Still version 1: only optional fields were added")

        let old = try JSONDecoder().decode(OldWatchNav.self, from: data)
        XCTAssertEqual(old.version, 1)
        XCTAssertEqual(old.transit?.line, long)
        XCTAssertEqual(old.transit?.stops, 99)
        XCTAssertEqual(old.transit?.stopsLeft, 98)
        XCTAssertEqual(old.tap?.kind, .alert)

        var inbox = WatchNavInbox()
        XCTAssertEqual(inbox.receive(data, now: at + 1), .alert, "Today’s Watch takes it and taps once")
        XCTAssertEqual(inbox.current?.transit?.source, "live boarding")

        // A phone from before S21 sends none of the new fields.
        let older = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: older, as: UTF8.self).contains("action"))
        XCTAssertFalse(String(decoding: older, as: UTF8.self).contains("thenSymbol"))
        let decoded = try JSONDecoder().decode(WatchNav.self, from: older)
        XCTAssertEqual(decoded.transit, WatchNav.Transit(line: long, board: long, exit: long, stops: 99, stopsLeft: 98))
    }

    /// The Watch shows what to do first, then the line and where it goes, then the time with its source word, where to
    /// get off and stops left. A phone from before S21 sends no action and the line leads as before.
    func testWatchShowsActionFirstAndSourceWord() {
        let departs = Date(timeIntervalSince1970: 1_797_000_000)
        let time = departs.formatted(date: .omitted, time: .shortened)
        let transit = WatchNav.Transit(line: "L", board: "Bedford Av", exit: "14 St–Union Sq", stops: 3, stopsLeft: nil, action: "Board",
                                       toward: "8 Av", departs: departs, source: "scheduled", next: "1 Av")
        XCTAssertEqual(transit.rows(stopsLeft: nil),
                       ["Board", "L toward 8 Av", "\(time) · scheduled", "Get off at 14 St–Union Sq", "3 stops total", "Next: 1 Av"])
        var live = transit
        live.action = "Exit"
        live.source = "live"
        XCTAssertEqual(live.rows(stopsLeft: 1), ["Exit", "L toward 8 Av", "\(time) · live", "Get off at 14 St–Union Sq", "1 stop left", "Next: 1 Av"])
        // Aboard, the useful time is the arrival, in the phone's words for its source.
        let arrives = departs + 30 * 60
        let arrival = arrives.formatted(date: .omitted, time: .shortened)
        live.arrives = arrives
        XCTAssertEqual(live.rows(stopsLeft: 1)[2], "Arrive \(arrival) · live")
        var boarding = live
        boarding.source = "live boarding"
        XCTAssertEqual(boarding.rows(stopsLeft: 1)[2], "Arrive \(arrival) · scheduled", "The feed had no arrival time")
        boarding.action = "Board"
        XCTAssertEqual(boarding.rows(stopsLeft: nil)[2], "\(time) · live · arrival scheduled", "Before boarding, the departure")
        // A next stop from the timetable alone is an estimate; a swapped line goes "to".
        var estimate = transit
        estimate.next = nil
        estimate.nextAbout = "1 Av"
        XCTAssertEqual(estimate.rows(stopsLeft: nil).last, "Next stop about 1 Av")
        var swapped = transit
        swapped.toward = nil
        swapped.to = "14 St–Union Sq"
        XCTAssertEqual(swapped.rows(stopsLeft: nil)[1], "L to 14 St–Union Sq")
        let old = WatchNav.Transit(line: "L", board: "Bedford Av", exit: "1 Av", stops: 3, stopsLeft: 2)
        XCTAssertEqual(old.rows(stopsLeft: 2), ["L", "Get off at 1 Av", "2 stops left"])
    }

    /// Waiting for a train: the whole minutes left, never more than there are, with the source in words, and where to
    /// board. VoiceOver reads the whole leg.
    func testTheTrainPageCountsDownToTheDeparture() {
        let departs = Date(timeIntervalSince1970: 1_797_000_000)
        let time = departs.formatted(date: .omitted, time: .shortened)
        var transit = WatchNav.Transit(line: "L", board: "Bedford Av", exit: "14 St–Union Sq", stops: 3, stopsLeft: nil, action: "Board",
                                       toward: "8 Av", departs: departs, source: "scheduled")
        let face = transit.face(stopsLeft: nil, fresh: true, at: departs - 400)
        XCTAssertEqual(face.stage, .board)
        XCTAssertEqual([face.lead, face.unit, face.time, face.beside, face.stop], ["6", "min", "Scheduled · \(time)", "to 8 Av", "At Bedford Av"])
        XCTAssertEqual(face.spoken, "6 minutes, Board, L toward 8 Av, \(time), scheduled, Get off at 14 St–Union Sq, 3 stops total, from Bedford Av")
        transit.source = "live boarding"
        XCTAssertEqual(transit.face(stopsLeft: nil, fresh: true, at: departs - 360).lead, "5", "Down, never up")
        XCTAssertEqual(transit.face(stopsLeft: nil, fresh: true, at: departs - 360).time, "Live · \(time)")
        for left in [59.0, 0, -59] { XCTAssertEqual(transit.face(stopsLeft: nil, fresh: true, at: departs - left).lead, "Now") }
        // An hour off, or gone by with no word from the phone: the clock time, not a count.
        for left in [3700.0, -61] {
            let clock = transit.face(stopsLeft: nil, fresh: true, at: departs - left)
            XCTAssertTrue(time.hasPrefix(clock.lead), clock.lead)
            XCTAssertNotEqual(clock.unit, "min")
        }
        transit.toward = nil
        transit.to = "14 St–Union Sq"
        XCTAssertEqual(transit.face(stopsLeft: nil, fresh: true, at: departs - 400).beside, "to 14 St–Union Sq")
    }

    /// The minutes count down by themselves, without a word from the phone.
    func testTheTrainPageRedrawsEachMinuteBeforeTheDeparture() {
        let sent = Date(timeIntervalSince1970: 1_797_000_000)
        var nav = WatchNav(trip: UUID(), sequence: 1, sentAt: sent, validUntil: sent + 30, leg: .transit, title: "Take the L",
                           symbol: "tram.fill", text: "Take the L", progress: 0)
        nav.transit = .init(line: "L", board: "Bedford Av", exit: "1 Av", stops: 3, stopsLeft: nil, action: "Board", departs: sent + 200,
                            source: "scheduled")
        let dates = nav.redraws(from: sent)
        XCTAssertEqual(dates.filter { $0 <= sent + 260 }, [sent, sent + 20, sent + 30, sent + 80, sent + 140, sent + 200, sent + 260])
    }

    /// Aboard: the stop to get off at leads, with stops left. The next stop to get off at is said as long as the phone
    /// is heard from, and never after.
    func testAboardTheStopToGetOffLeads() {
        let arrives = Date(timeIntervalSince1970: 1_797_000_000)
        let time = arrives.formatted(date: .omitted, time: .shortened)
        var transit = WatchNav.Transit(line: "L", board: "Bedford Av", exit: "14 St–Union Sq", stops: 3, stopsLeft: 2, action: "Ride",
                                       toward: "8 Av", source: "live", arrives: arrives)
        let aboard = transit.face(stopsLeft: 2, fresh: true, at: arrives - 300)
        XCTAssertEqual(aboard.stage, .aboard)
        XCTAssertEqual([aboard.lead, aboard.beside, aboard.time], ["14 St–Union Sq", "2 stops left", "Arrive \(time) · Live"])
        XCTAssertEqual(transit.face(stopsLeft: nil, fresh: false, at: arrives - 300).beside, "3 stops total", "An old count isn't shown")
        transit.source = "live boarding"
        XCTAssertEqual(transit.face(stopsLeft: 2, fresh: true, at: arrives - 300).time, "Arrive \(time) · Scheduled")
        transit.action = "Exit"
        let next = transit.face(stopsLeft: 1, fresh: true, at: arrives - 40)
        XCTAssertEqual(next.stage, .getOff)
        XCTAssertEqual([next.lead, next.stop], ["Get off next stop", "14 St–Union Sq"])
        XCTAssertEqual(transit.face(stopsLeft: 0, fresh: true, at: arrives).lead, "Get off now")
        XCTAssertEqual(transit.face(stopsLeft: nil, fresh: false, at: arrives + 60).lead, "Get off at", "Next stop may be behind by now")
        // A phone from before S21 names no action: where to get off, without a time.
        let old = WatchNav.Transit(line: "L", board: "Bedford Av", exit: "1 Av", stops: 3, stopsLeft: 2)
        let plain = old.face(stopsLeft: 2, fresh: true, at: arrives)
        XCTAssertEqual([plain.lead, plain.beside], ["1 Av", "2 stops left"])
        XCTAssertNil(plain.time)
    }

    func testATripWithNothingListedSaysSo() {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        var nav = WatchNav(trip: UUID(), sequence: 1, sentAt: now, validUntil: now + 30, leg: .transit, title: "L from Bedford Av · no trains listed",
                           symbol: "tram.fill", text: "L from Bedford Av · no trains listed", progress: 0)
        nav.transit = .init(line: "L", board: "Bedford Av", exit: "1 Av", stops: 3, stopsLeft: nil)
        guard case .notice(let notice) = nav.face(at: now) else { return XCTFail("No stop to get off at without a train") }
        XCTAssertEqual([notice.title, notice.detail], ["No trains listed", "L from Bedford Av"])
    }

    // MARK: The turn page

    private func turn(_ distance: String?, _ symbol: String = "arrow.turn.up.left", _ text: String = "Turn left onto Kent Ave",
                      leg: WatchNav.Leg = .skate, status: String? = nil) -> WatchNav {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        return WatchNav(trip: UUID(), sequence: 1, sentAt: now, validUntil: now + 10, leg: leg, title: "Skate to Grand St", symbol: symbol,
                        distance: distance, text: text, status: status, progress: 0.4)
    }

    /// Which way, how far, which street, and nothing said twice.
    func testTheTurnPageShowsTheArrowTheDistanceAndTheStreet() throws {
        var nav = turn("350 ft")
        nav.thenSymbol = "arrow.up.right"
        let shown = try XCTUnwrap(nav.nextTurn(at: nav.sentAt))
        XCTAssertEqual(shown.maneuver, .init(.turn, left: true))
        XCTAssertEqual([shown.amount, shown.unit, shown.place], ["350", "ft", "Kent Ave"])
        XCTAssertEqual(shown.then, .init(.slight))
        XCTAssertEqual(shown.spoken, "350 ft, Turn left onto Kent Ave, then slight right")
        nav.street = "Kent Avenue"
        XCTAssertEqual(nav.nextTurn(at: nav.sentAt)?.place, "Kent Avenue", "The phone's own word for the street")
        XCTAssertNil(nav.nextTurn(at: nav.validUntil), "An old turn is no turn")
        XCTAssertEqual(turn("60 ft", "mappin.and.ellipse", "Arrive at your destination").nextTurn(at: nav.sentAt)?.place, "Grand St")
    }

    /// Every turn the phone can name has an arrow here.
    func testEveryPhoneTurnHasAnArrow() {
        for turn in [RouteCue.Turn.straight, .slightLeft, .left, .sharpLeft, .slightRight, .right, .sharpRight, .uTurn, .arrive] {
            XCTAssertEqual(WatchNav.Maneuver(symbol: turn.symbol)?.name, turn == .uTurn ? "U-turn" : turn.name.lowercased(), turn.rawValue)
        }
        XCTAssertNil(WatchNav.Maneuver(symbol: "skateboard.fill"))
    }

    func testTheStreetIsNamedAlone() {
        let cases: [(String, String?)] = [
            ("Turn left onto Kent Ave", "Kent Ave"),
            ("Slight right onto the Hudson River Greenway toward Pier 84", "Hudson River Greenway"),
            ("Continue on N 9th St.", "N 9th St"),
            ("Stay on the path", "the path"),
            ("Keep left toward Pier 84", "Toward Pier 84"),
            ("At the roundabout, take the second exit onto Ocean Pkwy", "2nd exit, Ocean Pkwy"),
            ("The destination is on your left", nil),
            ("Turn left", nil),
        ]
        for (text, street) in cases { XCTAssertEqual(WatchNav.street(in: text), street, text) }
        XCTAssertEqual(turn("350 ft", "arrow.turn.up.left", "Take the stairs").nextTurn(at: turn(nil).sentAt)?.place, "Take the stairs")
    }

    /// The bar and the change of color come from the phone's own distance words, in feet, miles, meters and kilometers.
    func testANearTurnIsToldFromAFarOne() throws {
        for (meters, metric) in [(12.0, false), (45, false), (250, false), (900, false), (45, true), (600, true), (2300, true)] {
            let read = try XCTUnwrap(WatchNav.meters(TurnWords.distance(meters, metric: metric)))
            XCTAssertEqual(read, meters, accuracy: max(16, meters * 0.08), "\(meters)")
        }
        XCTAssertNil(WatchNav.meters("soon"))
        let at = turn(nil).sentAt
        func shown(_ distance: String, _ leg: WatchNav.Leg = .skate) -> WatchNav.Turn? { turn(distance, leg: leg).nextTurn(at: at) }
        XCTAssertEqual(shown("0.8 mi")?.approach, 0)
        XCTAssertEqual(shown("0.8 mi")?.near, false)
        XCTAssertEqual(shown("200 ft")?.near, false)
        for distance in ["150 ft", "50 m", "20 ft"] {
            XCTAssertEqual(shown(distance)?.near, true, distance)
            XCTAssertEqual(shown(distance)?.approach, 1, distance)
        }
        XCTAssertEqual(shown("150 ft", .walk)?.near, false, "On foot that's a while yet")
        XCTAssertEqual(shown("60 ft", .walk)?.near, true)
        let bars = ["1000 ft", "600 ft", "300 ft"].compactMap { shown($0)?.approach }
        XCTAssertEqual(bars, bars.sorted())
        XCTAssertEqual(Set(bars).count, 3, "It fills on the way")
    }

    /// Without a turn: one title, at most one more line.
    func testWhatStandsInForATurnIsShort() {
        func notice(_ nav: WatchNav, after: TimeInterval = 0) -> WatchNav.Notice? {
            if case .notice(let notice) = nav.face(at: nav.sentAt + after) { notice } else { nil }
        }
        let paused = notice(turn(nil, "location.slash", WatchNav.paused))
        XCTAssertEqual([paused?.title, paused?.detail], ["Turns paused", "Stop safely"])
        XCTAssertEqual(paused?.mood, .caution)
        XCTAssertEqual(notice(turn("350 ft"), after: 11), paused, "An old turn")
        let start = notice(turn(nil, "skateboard.fill", "Skate to Grand St", status: "Head to the route"))
        XCTAssertEqual([start?.title, start?.detail], ["Grand St", "Head to the route"])
        let away = notice(turn(nil, "exclamationmark.triangle.fill", "Off route"))
        XCTAssertEqual(away?.title, "Off route")
        XCTAssertNil(away?.detail)
        XCTAssertEqual(notice(turn("350 ft").contextEntry)?.title, "Turns paused")
        let at = turn(nil).sentAt
        func end(_ text: String) -> WatchNav.Notice? {
            notice(.end(trip: UUID(), sequence: 2, at: at, text: text, tap: nil, workout: nil, attempt: nil))
        }
        XCTAssertEqual(end("You’ve arrived")?.title, "Arrived")
        XCTAssertEqual(end("You’ve arrived")?.mood, .arrived)
        XCTAssertEqual([end("Trip ended · No movement")?.title, end("Trip ended · No movement")?.detail], ["Trip ended", "No movement"])
    }

    /// The end stays a minute, then the Watch goes back to its readings. No trip is followed meanwhile.
    func testAnArrivalStaysAMinute() throws {
        let trip = turn("350 ft"), at = trip.sentAt
        var inbox = WatchNavInbox()
        _ = inbox.receive(try trip.encoded(), now: at)
        XCTAssertNil(inbox.farewell(at: at))
        let end = WatchNav.end(trip: trip.trip, sequence: 2, at: at + 5, text: WatchNav.arrived, tap: nil, workout: nil, attempt: nil)
        _ = inbox.receive(try end.encoded(), now: at + 5)
        XCTAssertNil(inbox.showing(at: at + 6))
        XCTAssertEqual(inbox.farewell(at: at + 6), end)
        XCTAssertNil(inbox.farewell(at: at + 5 + WatchNav.farewellFor))
        let next = WatchNav(trip: UUID(), sequence: 1, sentAt: at + 20, validUntil: at + 30, leg: .skate, title: trip.title,
                            symbol: trip.symbol, distance: trip.distance, text: trip.text, progress: 0)
        _ = inbox.receive(try next.encoded(), now: at + 20)
        XCTAssertNil(inbox.farewell(at: at + 21), "A new trip takes its place")
    }

    /// Get ready, turn, get off, arrived and leaving the route each feel different, and each stop is felt once.
    func testEachMomentHasItsOwnTap() {
        var feels = WatchNavFeels()
        var nav = turn("350 ft")
        let at = nav.sentAt
        nav.tap = .init(id: "3.2.approach", kind: .turn)
        XCTAssertEqual(feels.feel(nav, tap: .turn, now: at), .ready)
        nav.tap = .init(id: "3.2.now", kind: .turn)
        XCTAssertEqual(feels.feel(nav, tap: .turn, now: at), .turn)
        XCTAssertEqual(feels.feel(nav, tap: .alert, now: at), .alert)
        XCTAssertNil(feels.feel(nav, tap: nil, now: at))
        let end = { WatchNav.end(trip: nav.trip, sequence: 9, at: at, text: $0, tap: .init(id: "end", kind: .turn), workout: nil, attempt: nil) }
        XCTAssertEqual(feels.feel(end("You’ve arrived"), tap: .turn, now: at), .arrived)
        XCTAssertEqual(feels.feel(end("Trip ended"), tap: .turn, now: at), .ended)

        nav.leg = .transit
        nav.tap = nil
        nav.transit = .init(line: "L", board: "Bedford Av", exit: "14 St–Union Sq", stops: 3, stopsLeft: 2, action: "Ride")
        XCTAssertNil(feels.feel(nav, tap: nil, now: at))
        nav.transit?.action = "Exit"
        XCTAssertNil(feels.feel(nav, tap: nil, now: at + 5), "Late: the stop may have gone by")
        XCTAssertEqual(feels.feel(nav, tap: nil, now: at), .getOff)
        nav.transit?.action = "Ride"
        XCTAssertNil(feels.feel(nav, tap: nil, now: at))
        nav.transit?.action = "Exit"
        XCTAssertNil(feels.feel(nav, tap: nil, now: at), "Once for each stop")
    }

    /// The map has the way ahead on top, and splits the line at the rider.
    func testTheMapHeadsAlongTheRoute() throws {
        var nav = turn("350 ft")
        XCTAssertNil(nav.course, "No line, no map")
        // North for about 550 m, then east.
        nav.path = [(40.700, -73.95), (40.705, -73.95), (40.705, -73.94)].map { .init(lat: $0.0, lon: $0.1) }
        nav.position = .init(lat: 40.702, lon: -73.9501)
        let north = try XCTUnwrap(nav.course)
        XCTAssertEqual(north.heading, 0, accuracy: 1)
        XCTAssertEqual(north.ahead.count, 3)
        XCTAssertEqual(north.passed.count, 2)
        XCTAssertEqual(try XCTUnwrap(north.ahead.first).lon, -73.95, accuracy: 0.00001, "On the line, not beside it")
        nav.position = .init(lat: 40.70505, lon: -73.945)
        XCTAssertEqual(try XCTUnwrap(nav.course).heading, 90, accuracy: 1)
        nav.position = .init(lat: 40.705, lon: -73.94)
        XCTAssertEqual(try XCTUnwrap(nav.course).heading, 90, accuracy: 1, "At the end, the way it came")
    }

    /// An aged card aboard with no arrival shows no time at all, never the departure already past; before boarding it
    /// says when the run leaves, in the phone's words.
    func testAnAgedCardAboardNeverShowsThePastDeparture() {
        let departs = Date(timeIntervalSince1970: 1_797_000_000)
        let ride = WatchNav.Transit(line: "L", board: "Bedford Av", exit: "14 St–Union Sq", stops: 3, stopsLeft: nil, action: "Ride",
                                    toward: "8 Av", departs: departs, source: "live boarding")
        XCTAssertEqual(ride.aged(asOf: departs + 60, now: departs + 400).rows(stopsLeft: nil),
                       ["L toward 8 Av", "Get off at 14 St–Union Sq", "3 stops total"])
        var board = ride
        board.action = "Board"
        let clock = { (date: Date) in date.formatted(date: .omitted, time: .shortened) }
        XCTAssertEqual(board.aged(asOf: departs - 420, now: departs - 60).rows(stopsLeft: nil)[1],
                       "about \(clock(departs)) · last seen 6 min ago")
    }

    /// With the phone suspended or out of reach, the Watch's live time expires as the phone's would.
    /// After that it shows an aged estimate in the phone's words, "about" the time and when it was last seen, counting
    /// on by the minute, and no action, source or next stop, so an old "Exit" or "live" is never taken as current. A
    /// phone silent as long ages scheduled times too.
    func testTheWatchShowsAnAgedEstimateOnceItsTimesExpire() throws {
        XCTAssertEqual(WatchNav.Transit.feedLife, LiveTransit.staleAfter)
        let sent = Date(timeIntervalSince1970: 1_797_000_000)
        let fetched = sent - 60
        let arrives = sent + 10 * 60
        let clock = { (date: Date) in date.formatted(date: .omitted, time: .shortened) }
        var aboard = WatchNav.Transit(line: "L", board: "Bedford Av", exit: "14 St–Union Sq", stops: 3, stopsLeft: 2, action: "Exit",
                                      toward: "8 Av", departs: sent - 5 * 60, source: "live", next: "1 Av", arrives: arrives)
        aboard.fetched = fetched
        var nav = WatchNav(trip: UUID(), sequence: 1, sentAt: sent, validUntil: sent + 30, leg: .transit, title: "Ride the L",
                           symbol: "tram.fill", text: "Ride the L", progress: 0.5, transit: aboard)
        let expires = fetched + LiveTransit.staleAfter
        XCTAssertEqual(nav.transitExpires, expires)
        XCTAssertEqual(nav.shownTransit(at: expires - 1), aboard, "Live until the feed expires")
        let aged = try XCTUnwrap(nav.shownTransit(at: expires))
        XCTAssertNil(aged.action, "No Exit from an old time")
        XCTAssertEqual(aged.rows(stopsLeft: nil),
                       ["L toward 8 Av", "Arrive about \(clock(arrives)) · last seen 5 min ago", "Get off at 14 St–Union Sq", "3 stops total"])
        XCTAssertEqual(nav.shownTransit(at: fetched + 7 * 60 + 59)?.rows(stopsLeft: nil)[1],
                       "Arrive about \(clock(arrives)) · last seen 7 min ago")
        // The card redraws when the distance ages, when the times expire, and each minute after.
        let redraws = nav.redraws
        XCTAssertEqual(Array(redraws.prefix(4)), [sent + 30, expires, fetched + 6 * 60, fetched + 7 * 60])
        XCTAssertEqual(redraws, redraws.sorted())

        // Before boarding, the departure; scheduled times age with the phone's silence.
        var waiting = aboard
        waiting.action = "Board"
        waiting.source = "scheduled"
        waiting.fetched = nil
        nav.transit = waiting
        XCTAssertEqual(nav.transitExpires, sent + LiveTransit.staleAfter)
        XCTAssertEqual(nav.shownTransit(at: sent + LiveTransit.staleAfter - 1), waiting)
        XCTAssertEqual(nav.shownTransit(at: sent + LiveTransit.staleAfter)?.rows(stopsLeft: nil),
                       ["L toward 8 Av", "about \(clock(sent - 5 * 60)) · last seen 5 min ago", "Get off at 14 St–Union Sq", "3 stops total"])
    }

    /// SwiftUI draws a timeline as if its first date had come. The page once led with the turn's expiry, so every
    /// fresh turn showed as paused.
    func testTheWatchDrawsAFreshTurnAsCurrent() throws {
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let nav = WatchNav(trip: UUID(), sequence: 1, sentAt: now, validUntil: now + 10, leg: .skate, title: "Skate to Grand St",
                           symbol: "arrow.turn.up.left", distance: "350 ft", text: "Turn left onto Kent Ave", progress: 0.4)
        let dates = nav.redraws(from: now + 1)
        XCTAssertEqual(dates, [now + 1, now + 10])
        XCTAssertEqual(nav.shown(at: try XCTUnwrap(dates.first)).text, "Turn left onto Kent Ave")
        XCTAssertFalse(nav.shown(at: dates[1]).current)
        XCTAssertEqual(nav.redraws(from: now + 20), [now + 20])
    }

    func testTheBatteryGlyphMatchesTheCharge() {
        XCTAssertEqual(BatteryGlyph.fill(percent: 0, width: 15), 0)
        XCTAssertEqual(BatteryGlyph.fill(percent: 9, width: 15), 2, "a low charge still shows")
        XCTAssertEqual(BatteryGlyph.fill(percent: 50, width: 15), 7.5)
        XCTAssertEqual(BatteryGlyph.fill(percent: 100, width: 15), 15)
    }

    /// Once the phone's own live time is too old, it sends no source word, the time and when it was
    /// fetched. The Watch shows that as an aged estimate at once, never with a bare time that reads as current.
    func testAPhonesAgedTimeShowsAsAnEstimateOnTheWatch() throws {
        let sent = Date(timeIntervalSince1970: 1_797_000_000)
        let fetched = sent - 6 * 60
        let arrives = sent + 10 * 60
        var transit = WatchNav.Transit(line: "L", board: "Bedford Av", exit: "14 St–Union Sq", stops: 3, stopsLeft: nil, action: "Ride",
                                       toward: "8 Av", departs: sent - 9 * 60, source: nil, arrives: arrives)
        transit.fetched = fetched
        let nav = WatchNav(trip: UUID(), sequence: 1, sentAt: sent, validUntil: sent + 30, leg: .transit, title: "Ride the L",
                           symbol: "tram.fill", text: "Ride the L", progress: 0.5, transit: transit)
        let time = arrives.formatted(date: .omitted, time: .shortened)
        XCTAssertTrue(try XCTUnwrap(nav.shownTransit(at: sent)).rows(stopsLeft: nil).contains("Arrive about \(time) · last seen 6 min ago"))
        guard case .ride(let face) = nav.face(at: sent) else { return XCTFail("The train's page") }
        XCTAssertTrue(face.old)
        XCTAssertEqual(face.time, "≈\(time) · Last seen 6 min ago")
    }
}

#if DEBUG && targetEnvironment(simulator)
extension WatchTests {
    @MainActor
    private func session() throws -> (BoardSession, () -> Void) {
        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (BoardSession(defaults: store), { store.removePersistentDomain(forName: suite) })
    }

    /// Release20-Rides L1: the answer a Watch start gets is the one the app gives, through the ride connection, not a
    /// branch the app never reached.
    @MainActor
    func testAWatchStartWithNoLiveLinkGoesThroughTheRideConnection() throws {
        let (session, cleanup) = try session()
        defer { cleanup() }
        let (other, cleanupOther) = try self.session()
        defer { cleanupOther() }
        let expected = try XCTUnwrap(other.startRideFromWatch(), "The app's own path answers")
        XCTAssertEqual(session.handleWatch(WatchCommand(kind: .startRide, issuedAt: .now)), expected)
        XCTAssertEqual(WatchCommandPolicy.decide(.startRide, context: WatchRideContext()),
                       .reply(.refused("Connect board on iPhone")), "No reconnect decision the app never takes")
    }

    @MainActor
    func testWatchStartWhileDisconnectedNeverConnects() throws {
        let (session, cleanup) = try session()
        defer { cleanup() }
        let reply = session.handleWatch(WatchCommand(kind: .startRide, issuedAt: .now))
        XCTAssertEqual(reply.outcome, .refused, "No saved trusted board: nothing to connect to")
        XCTAssertEqual(session.state, .offline)
        XCTAssertNil(session.active)
        XCTAssertEqual(session.handleWatch(WatchCommand(kind: .endRide, issuedAt: .now)), .idle)
    }

    @MainActor
    func testWatchCommandsAreRefusedInDemo() throws {
        let (session, cleanup) = try session()
        defer { cleanup() }
        session.preview()
        XCTAssertTrue(session.demo)
        let reply = session.handleWatch(WatchCommand(kind: .startRide, issuedAt: .now))
        XCTAssertEqual(reply, .refused("Demo mode on iPhone"))
        XCTAssertNil(session.active)
    }

    @MainActor
    func testWatchCommandsOnAConnectedBoardUseTheRideBoundaryOnly() throws {
        let (session, cleanup) = try session()
        defer { cleanup() }
        var packets: [WatchPacket] = []
        session.onWatchPacket = { packets.append($0) }
        session.simulateConnection(board: .demo, id: UUID())
        let writable = session.writable
        // The simulated link has no odometer characteristic, so the fresh read the boundary needs
        // is unavailable and nothing starts.
        let refused = session.handleWatch(WatchCommand(kind: .startRide, issuedAt: .now))
        XCTAssertEqual(refused, .refused("Couldn’t start. Check iPhone."))
        XCTAssertNil(session.active)
        session.message = nil

        session.beginRide()
        let ride = try XCTUnwrap(session.active)
        XCTAssertEqual(packets.last?.rideStart, ride.start)
        XCTAssertEqual(session.handleWatch(WatchCommand(kind: .startRide, issuedAt: .now)), .recording)
        XCTAssertEqual(session.active?.id, ride.id, "An existing ride is not restarted")

        let end = session.handleWatch(WatchCommand(kind: .endRide, issuedAt: .now))
        XCTAssertEqual(end, .saved)
        XCTAssertNil(session.active)
        XCTAssertEqual(session.prefs.rides.first?.id, ride.id)
        XCTAssertNil(packets.last?.rideStart)
        XCTAssertEqual(session.writable, writable, "Watch commands never change write access")
        XCTAssertEqual(session.state, .live)
    }

    @MainActor
    func testWatchStartForSavedBoardAsksForReadOnlyRideConnection() throws {
        func offlineSavedBoard() throws -> (BoardSession, () -> Void) {
            let (session, cleanup) = try self.session()
            session.simulateConnection(board: .demo, id: UUID())
            session.autoConnect = true
            session.disconnect()
            XCTAssertEqual(session.state, .offline)
            return (session, cleanup)
        }
        let (session, cleanup) = try offlineSavedBoard()
        defer { cleanup() }
        let (other, cleanupOther) = try offlineSavedBoard()
        defer { cleanupOther() }
        let writable = session.writable
        XCTAssertEqual(session.handleWatch(WatchCommand(kind: .startRide, issuedAt: .now)), other.startRideFromWatch(),
                       "The ride connection the Dashboard uses")
        XCTAssertEqual(session.writable, writable, "Read-only")
        XCTAssertNil(session.active)
    }
}
#endif

extension WatchTests {
    // MARK: Trip workouts

    func testTripWorkoutsAndHeartRateNeedAnExplicitChoice() throws {
        XCTAssertFalse(WatchDashboard().tracksTrips)
        XCTAssertFalse(WatchDashboard().showsHeartRate)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(WatchDashboard())) as? [String: Any])
        json["tripWorkouts"] = nil
        let old = try JSONDecoder().decode(WatchDashboard.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(old.tracksTrips, "No consent in an old dashboard")
        var off = WatchDashboard()
        off.tracksTrips = false
        XCTAssertFalse(try JSONDecoder().decode(WatchDashboard.self, from: JSONEncoder().encode(off)).tracksTrips)
        off.tracksTrips = true
        XCTAssertTrue(try JSONDecoder().decode(WatchDashboard.self, from: JSONEncoder().encode(off)).tracksTrips)
        off.tracksTrips = false
        XCTAssertEqual(off, WatchDashboard())
    }

    private func nav(_ trip: UUID, _ sequence: Int64, ended: Bool = false, workout: Bool? = true, tap: WatchNav.Tap? = nil,
                     at: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> WatchNav {
        var nav = WatchNav(trip: trip, sequence: sequence, sentAt: at, validUntil: at + 10, ended: ended, leg: .skate, title: "Skate",
                           symbol: "arrow.up", text: ended ? "Trip ended" : "Go", progress: 0, tap: tap)
        nav.workout = workout
        return nav
    }

    /// The end's own tap plays once, as the last thing the wrist feels of the trip.
    func testAnEndedTripTapsOnce() throws {
        var inbox = WatchNavInbox()
        let trip = UUID(), at = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNil(inbox.receive(try nav(trip, 1).encoded(), now: at))
        let end = nav(trip, 2, ended: true, tap: .init(id: "end", kind: .alert))
        XCTAssertNotNil(inbox.receive(try end.encoded(), now: at))
        XCTAssertNil(inbox.current)
        XCTAssertNil(inbox.receive(try end.encoded(), now: at), "Once")
        XCTAssertEqual(inbox.latest?.ended, true, "The controller still sees the end")
    }

    /// Resume reopens an ended trip under the same ID. Its newer packets are heard again, and its next end ends it;
    /// a packet older than the end, still in transit, stays out.
    func testAResumedTripIsHeardAgainAfterItsEnd() throws {
        var inbox = WatchNavInbox()
        let trip = UUID(), at = Date(timeIntervalSince1970: 1_800_000_000)
        _ = inbox.receive(try nav(trip, 10, at: at).encoded(), now: at)
        _ = inbox.receive(try nav(trip, 20, ended: true, tap: .init(id: "end", kind: .alert), at: at).encoded(), now: at)
        XCTAssertNil(inbox.receive(try nav(trip, 15, at: at).encoded(), now: at))
        XCTAssertNil(inbox.current, "An older packet can't bring it back")
        _ = inbox.receive(try nav(trip, 30, at: at + 60).encoded(), now: at + 60)
        XCTAssertEqual(inbox.current?.sequence, 30, "Resumed")
        XCTAssertEqual(inbox.latest?.ended, false, "The workout link sees it again")
        XCTAssertNotNil(inbox.receive(try nav(trip, 40, ended: true, tap: .init(id: "end", kind: .alert), at: at + 120).encoded(),
                                    now: at + 120), "Its next end taps")
        XCTAssertEqual(inbox.latest?.ended, true)
    }

}
