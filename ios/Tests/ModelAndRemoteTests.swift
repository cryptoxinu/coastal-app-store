import XCTest
@testable import Coastal

final class ModelAndRemoteTests: XCTestCase {
    func testSameWheelsGiveOneSpeedAndTripRegardlessOfOverride() throws {
        let now = Date.now
        var board = Snapshot.demo
        board.ingest(.model, [4])
        board.ingest(.speed, [64, 242], at: now)
        board.ingest(.odometer, [0, 0, 0, 0])
        for setup in [Setup(model: .stealth), Setup(model: .miniX, parts: Parts(mm: 85, teeth: 56)), Setup(model: .miniX)] {
            var ride = try XCTUnwrap(Ride(board: board, source: "deck", setup: setup, at: now))
            XCTAssertTrue(ride.observe(board, at: now))
            XCTAssertEqual(ride.peak, setup.diameter == 85 ? 10.625 : 10, accuracy: 1e-8)
            var log = RideLog(rideID: ride.id, start: now)
            XCTAssertTrue(log.record(board, model: setup.model, at: now))
            let logged = try XCTUnwrap(log.board.first?.stockMPH)
            XCTAssertEqual(-logged * setup.factor, ride.peak, accuracy: 1e-8)
            var start = try XCTUnwrap(Mileage(board, previous: nil))
            start.restartTrip(setup: setup)
            var end = board
            end.ingest(.odometer, [160, 134, 1, 0])
            let reading = try XCTUnwrap(Mileage(end, previous: start))
            ride.ticks = 100_000
            XCTAssertEqual(try XCTUnwrap(reading.shownTrip(on: setup)).miles, ride.miles, accuracy: 1e-8)
            XCTAssertEqual(reading.total, 3.8386, accuracy: 1e-8)
        }
    }

    func testRemoteNameCannotBecomeARememberedBoard() {
        XCTAssertNil(BoardAdvertisement(name: "BoostedRmt00000000", services: [Field.vehicle], remembered: true))
    }

    @MainActor
    func testRemoteGuideNeedsAPairingFlagAndKeepsLegacyLight() throws {
        let service = BoardAdvertisement.handheld
        let frame: [UInt8] = [2, 0, 3, 3, 2, 255, 255, 255]
        XCTAssertTrue(RemoteScanner.pairingSignal(services: [service], manufacturer: frame))
        XCTAssertFalse(RemoteScanner.pairingSignal(services: [service, Field.vehicle], manufacturer: frame))
        XCTAssertFalse(RemoteScanner.pairingSignal(services: ["180F"], manufacturer: frame))
        XCTAssertFalse(RemoteScanner.pairingSignal(services: [service], manufacturer: [0] + frame.dropFirst()))
        XCTAssertFalse(RemoteScanner.pairingSignal(services: [service], manufacturer: []))
        XCTAssertEqual(RemoteCheck.Light.allCases.map(\.state), ["Charged", "Getting low", "Charge now"])
        let light = try JSONDecoder().decode(RemoteCheck.Light.self, from: Data(#""Amber""#.utf8))
        XCTAssertEqual(light.title, "Orange or steady red")
        XCTAssertEqual(try JSONEncoder().encode(light), Data(#""Amber""#.utf8))
        XCTAssertNil(LiveMode.announcement(from: nil, to: "Eco"))
        XCTAssertNil(LiveMode.announcement(from: "Eco", to: nil))
        XCTAssertEqual(LiveMode.announcement(from: "Expert", to: "Eco"), "Ride mode, Eco")
    }

    func testForegroundModePollAndSilentSubscription() {
        let parked = SubscriptionPlan(trust: .verified, recording: false)
        XCTAssertFalse(parked.wants(.mode, readable: true))
        XCTAssertTrue(parked.wants(.mode, readable: false))
        for recording in [true, false] {
            for lowPower in [true, false] {
                var policy = PollPolicy(recording: recording, background: false, lowPower: lowPower, inspecting: false)
                XCTAssertEqual(policy.interval(.mode), lowPower ? 30 : 5)
                XCTAssertEqual(policy.silentInterval(.mode), lowPower ? 30 : 5)
                policy.controlScreen = true
                XCTAssertEqual(policy.interval(.mode), 5)
            }
        }
    }

    func testUntestedModelsStayLocked() {
        for code: UInt8 in [1, 2, 5] {
            var board = Snapshot.demo
            board.ingest(.model, [code])
            XCTAssertNotNil(board.modeBlocker(baseline: ControllerRecord(board), at: .now))
            XCTAssertNil(ModeRequest(board, target: 0, baseline: ControllerRecord(board), at: .now))
        }
    }

    func testUnknownDualPackDoesNotAssumeXREnergy() throws {
        var board = Snapshot.demo
        board.ingest(.model, [1])
        for field in [Field.packModel, .packFirmware, .capacity] { board.ingest(field, []) }
        for (bytes, wh): ([UInt8], Double?) in [([], nil), ([0, 159, 36, 0], 9.9), ([0, 9, 61, 0], 19)] {
            board.ingest(.capacity, bytes)
            var ride = try XCTUnwrap(Ride(board: board, source: "deck", setup: Setup(model: .dual), at: .now))
            ride.remaining -= 10
            XCTAssertEqual(RideAnalysis(ride: ride, route: nil).energyWh, wh)
            let saved = try JSONDecoder().decode(Ride.self, from: JSONEncoder().encode(ride))
            XCTAssertEqual(saved.energyWh, wh)
            XCTAssertNil(saved.pack, "A capacity estimate is not a reported pack")
        }
    }
}
