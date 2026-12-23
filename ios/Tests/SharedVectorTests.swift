import XCTest
@testable import Coastal

final class SharedVectorTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Board: Decodable {
            let code: UInt8
            let name: String
            let count: Int
            let miles, eco: Double
        }
        struct Wheels: Decodable {
            let model, mm, teeth: Int
            let factor: Double
        }
        let tolerance, ecoTolerance, mph: Double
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
            XCTAssertEqual(model.modeNames, Array(v.modes.prefix(row.count)))
            XCTAssertEqual(try XCTUnwrap(board.stockMPH), v.mph, accuracy: v.tolerance)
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
        for row in v.parts {
            let model = try XCTUnwrap(BoardModel(rawValue: row.model))
            let setup = Setup(model: model, parts: Parts(mm: row.mm, teeth: row.teeth))
            XCTAssertEqual(setup.factor, row.factor, accuracy: v.tolerance)
        }
    }
}
