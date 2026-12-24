import XCTest
@testable import Coastal

final class SharedVectorTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Board: Decodable {
            let code: UInt8
            let name: String
            let count: Int
            let miles, eco, mph, sr, xr: Double
            let topMPH: [Double]
        }
        struct Wheels: Decodable {
            let model, mm, teeth: Int
            let factor: Double
        }
        struct Pack: Decodable {
            let model, firmware: [UInt8]
            let code: Int?
            let recall: Bool
        }
        struct Advertisement: Decodable {
            let name, kind: String
            let services: Set<String>
            let manufacturer: [UInt8]?
            let pairing: Bool?
            let version: String?
        }
        let packs: [Pack]
        let advertisements: [Advertisement]
        let tolerance, ecoTolerance: Double
        let speed, odometer, unknown: [UInt8]
        let modes: [String]
        let boards: [Board]
        let parts: [Wheels]
    }

    func testAndroidAndIPhoneConversions() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "coastal", withExtension: "json"))
        let v = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        var board = Snapshot()
        board.ingest(.speed, v.speed)
        board.ingest(.odometer, v.odometer)
        for row in v.boards {
            board.ingest(.model, [row.code])
            let model = try XCTUnwrap(board.model)
            XCTAssertEqual(model.name, row.name)
            XCTAssertEqual(Array(model.topMPH.prefix(row.count)), row.topMPH)
            XCTAssertEqual(model.ratedMiles(pack: 1), row.sr)
            XCTAssertEqual(model.ratedMiles(pack: 2), row.xr)
            XCTAssertEqual(model.modeNames, Array(v.modes.prefix(row.count)))
            XCTAssertEqual(try XCTUnwrap(board.stockMPH), row.mph, accuracy: v.tolerance)
            XCTAssertEqual(try XCTUnwrap(board.stockMiles), row.miles, accuracy: v.tolerance)
            let range = RangeModel(history: [], source: "", setup: Setup(model: model), modes: row.count, model: model)
            XCTAssertEqual(range.rates[1].miles, row.eco, accuracy: v.ecoTolerance)
        }
        for code in v.unknown {
            board.ingest(.model, [code])
            XCTAssertNil(board.model)
            XCTAssertNil(board.stockMPH)
            XCTAssertNil(board.stockMiles)
        }
        // Only a Dual+ was recalled, and only a pack that names itself an XR is cleared.
        board.ingest(.model, [2])
        for row in v.packs {
            board.ingest(.packModel, row.model)
            board.ingest(.packFirmware, row.firmware)
            XCTAssertEqual(board.packCode, row.code)
            XCTAssertEqual(board.needsRecallCheck, row.recall)
        }
        for row in v.advertisements {
            let ad = BoardAdvertisement(name: row.name, services: row.services, manufacturer: row.manufacturer ?? [])
            let excluded = BoardAdvertisement.exclusion(name: row.name, services: row.services)
            XCTAssertEqual(excluded?.rawValue ?? "board", row.kind)
            XCTAssertEqual(ad != nil, row.kind == "board", row.name)
            XCTAssertEqual(ad?.versionHint, row.version)
            XCTAssertEqual(ad?.pairingHint, row.pairing)
        }
        for row in v.parts {
            let model = try XCTUnwrap(BoardModel(rawValue: row.model))
            let setup = Setup(model: model, parts: Parts(mm: row.mm, teeth: row.teeth))
            XCTAssertEqual(setup.factor, row.factor, accuracy: v.tolerance)
        }
    }

    private struct RangeVectors: Decodable {
        struct History: Decodable {
            let rides, mode, initial, spent: Int
            let miles, seconds: Double
        }
        struct Row: Decodable {
            let mode, charge, reserve: Int
            let trained: Bool
            let expected, tolerance: Double
        }
        struct Pack: Decodable {
            let model: Int, capacity: UInt32, pack: Int?, ratio: Double
        }
        struct Board: Decodable {
            let model, pack, mode: Int
            let starting, low, learned: Double
        }
        struct TwoMode: Decodable {
            let count, slot, excluded: UInt8
            let name: String
        }
        struct Trip: Decodable {
            let start, end: UInt32
            let distance, total, reset, tolerance: Double
        }
        let model, mm, teeth: Int
        let capacity: [UInt32]
        let ratios, unweighted: [Double]
        let modes: [Int]
        let formulaTolerance: Double
        let history: History
        let cases: [Row]
        let packs: [Pack]
        let boardHistory: History
        let boards: [Board]
        let twoMode: TwoMode
        let trip: Trip
    }

    func testSharedRangeAndTrips() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "range", withExtension: "json"))
        let v = try JSONDecoder().decode(RangeVectors.self, from: Data(contentsOf: url))
        let model = try XCTUnwrap(BoardModel(rawValue: v.model))
        let setup = Setup(model: model, parts: Parts(mm: v.mm, teeth: v.teeth))
        for (i, capacity) in v.capacity.enumerated() {
            XCTAssertEqual(RangeModel.Boosted.ratio(capacity: capacity, model: model), v.ratios[i])
        }
        for mode in v.modes {
            let miles = RangeModel.Boosted.miles(mode: mode, ratio: 1, pounds: 0)
            XCTAssertEqual(miles, v.unweighted[mode], accuracy: v.formulaTolerance)
        }
        for row in v.packs {
            let ratio = try XCTUnwrap(RangeModel.Boosted.ratio(capacity: row.capacity, model: BoardModel(rawValue: row.model), pack: row.pack))
            XCTAssertEqual(ratio, row.ratio, accuracy: 0.00001, "\(row)")
        }
        let h = v.history
        var board = Snapshot.demo
        func rides(_ h: RangeVectors.History, model: Int, setup: Setup) throws -> [Ride] {
            board.ingest(.model, [UInt8(model)])
            board.ingest(.modeCount, [UInt8(v.modes.count)])
            board.ingest(.mode, [UInt8(h.mode)])
            board.ingest(.battery, [UInt8(h.initial)])
            return try (0..<h.rides).map { day in
                let start = Date(timeIntervalSince1970: Double(day) * 86400)
                var ride = try XCTUnwrap(Ride(board: board, source: "deck", setup: setup, at: start))
                ride.ticks += UInt32(setup.ticks(miles: h.miles).rounded())
                ride.remaining = h.initial - h.spent
                ride.end = start.addingTimeInterval(h.seconds)
                return ride
            }
        }
        for row in v.boards {
            let model = try XCTUnwrap(BoardModel(rawValue: row.model)), setup = Setup(model: model)
            func range(_ history: [Ride]) throws -> RangeEstimate {
                try XCTUnwrap(RangeModel(history: history, source: "deck", setup: setup, modes: v.modes.count, model: model, pack: row.pack)
                    .range(mode: row.mode, charge: 100, reserve: 15))
            }
            let starting = try range([]), learned = try range(rides(v.boardHistory, model: row.model, setup: setup))
            XCTAssertEqual(starting.miles, row.starting, accuracy: 0.001, "\(row)")
            XCTAssertEqual(starting.shown, row.low, accuracy: 0.001, "Nothing learned shows the careful end: \(row)")
            XCTAssertEqual(learned.shown, row.learned, accuracy: 0.001, "\(row)")
        }
        let history = try rides(h, model: v.model, setup: setup)
        for row in v.cases {
            let range = RangeModel(history: row.trained ? history : [], source: "deck", setup: setup,
                                   modes: v.modes.count, model: model)
            let estimate = try XCTUnwrap(range.range(mode: row.mode, charge: row.charge, reserve: row.reserve))
            XCTAssertEqual(estimate.miles, row.expected, accuracy: row.tolerance)
            XCTAssertEqual(estimate.rides, row.trained ? h.rides : 0)
        }
        board.ingest(.modeCount, [v.twoMode.count])
        board.ingest(.mode, [v.twoMode.slot])
        XCTAssertEqual(board.modeName, v.twoMode.name)
        board.ingest(.mode, [v.twoMode.excluded])
        XCTAssertNil(board.modeName)
        let trip = v.trip
        board.ingest(.odometer, withUnsafeBytes(of: trip.start.littleEndian) { Array($0) })
        var first = try XCTUnwrap(Mileage(board, previous: nil))
        first.restartTrip(setup: Setup(model: model))
        board.ingest(.odometer, withUnsafeBytes(of: trip.end.littleEndian) { Array($0) })
        var next = try XCTUnwrap(Mileage(board, previous: first))
        XCTAssertEqual(try XCTUnwrap(next.trip), trip.distance, accuracy: trip.tolerance)
        XCTAssertEqual(next.total, trip.total, accuracy: trip.tolerance)
        next.restartTrip(setup: Setup(model: model))
        XCTAssertEqual(try XCTUnwrap(next.trip), trip.reset, accuracy: trip.tolerance)
        board.ingest(.odometer, withUnsafeBytes(of: trip.start.littleEndian) { Array($0) })
        XCTAssertNil(try XCTUnwrap(Mileage(board, previous: next)).trip)
    }
}
