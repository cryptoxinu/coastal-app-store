import XCTest
@testable import Coastal

final class BoardModelTests: XCTestCase {
    func testEveryCodeMapsToOneModel() {
        let expected: [Int: (BoardModel, String, BoardShape, Int)] = [
            1: (.dual, "Boosted Dual", .longV2, 3), 2: (.dualPlus, "Boosted Dual+", .longV2, 4),
            3: (.plus, "Boosted Plus", .longV3, 4), 4: (.stealth, "Boosted Stealth", .longV3, 5),
            5: (.miniS, "Boosted Mini S", .mini, 3), 6: (.miniX, "Boosted Mini X", .mini, 3)
        ]
        for (code, (model, name, shape, modes)) in expected {
            var board = Snapshot()
            board.ingest(.model, [UInt8(code)])
            XCTAssertEqual(board.model, model)
            XCTAssertEqual(board.display(.model), "\(name) (\(code))")
            XCTAssertEqual(model.name, name)
            XCTAssertEqual(model.shape, shape)
            XCTAssertEqual(model.modeNames, Array(Snapshot.modes.prefix(modes)))
            XCTAssertEqual(model.generation, code <= 2 ? 2 : 3)
        }
        XCTAssertEqual(BoardModel.allCases.count, 6)
        XCTAssertFalse(BoardModel.plus.modeNames.contains("Hyper"))
        XCTAssertFalse(BoardModel.miniX.modeNames.contains("Pro"))
    }

    func testRevFirstGenerationAndUnknownCodesStayExcluded() {
        for code: UInt8 in [0, 7, 8, 255] {
            var board = Snapshot.demo
            board.ingest(.model, [code])
            XCTAssertNil(board.model)
            XCTAssertNil(BoardModel(rawValue: Int(code)))
            XCTAssertEqual(board.display(.model), "Unknown (\(code))", "Diagnostics keep the raw code")
            XCTAssertFalse(board.canShowDashboard)
            XCTAssertNil(board.stockMiles)
            XCTAssertNil(board.stockMPH)
            XCTAssertNil(ControllerRecord(board))
            XCTAssertNil(Ride(board: board, source: "A", setup: Setup(), at: .now))
            XCTAssertFalse(board.permits(.lights, [0]))
        }
    }

    func testStockIsExactlyOneOnEveryModel() {
        for model in BoardModel.allCases {
            let stock = Setup(model: model)
            XCTAssertEqual(stock.factor, 1, "\(model)")
            XCTAssertEqual(stock.miles(ticks: 100_000), Mileage.miles(ticks: 100_000, model: model.rawValue), accuracy: 1e-12)
            XCTAssertEqual(stock.ticks(miles: stock.miles(ticks: 12_345)), 12_345, accuracy: 1e-6)
            var prefs = Preferences()
            prefs.profile.reported = model
            XCTAssertEqual(prefs.setup, stock)
            XCTAssertEqual(prefs.setup.title, "Stock · \(model.stockParts)")
        }
        XCTAssertEqual(BoardModel.stealth.stockParts, "85 mm · 56T")
        XCTAssertEqual(BoardModel.dual.stockParts, "80 mm · 56T")
    }

    func testCustomPartsScaleAgainstTheModelsStock() {
        XCTAssertEqual(Setup(model: .stealth, parts: Parts(mm: 90, teeth: 56)).factor, 90.0 / 85, accuracy: 1e-12)
        XCTAssertEqual(Setup(model: .miniS, parts: Parts(mm: 80, teeth: 60)).factor, 56.0 / 60, accuracy: 1e-12)
        XCTAssertEqual(Setup(model: .dualPlus, parts: Parts(mm: 97, teeth: 68), calibration: 1.02).factor,
                       97.0 / 80 * 56 / 68 * 1.02, accuracy: 1e-12)
        // The same parts cover the same ground whichever model is shown.
        let parts = Parts(mm: 100, teeth: 66)
        let id = UUID()
        let mini = Setup(model: .miniX, parts: parts, id: id), stealth = Setup(model: .stealth, parts: parts, id: id)
        XCTAssertEqual(mini.miles(ticks: 50_000), stealth.miles(ticks: 50_000), accuracy: 1e-9)
        XCTAssertEqual(mini.key, stealth.key)
        XCTAssertFalse(Setup(model: .miniX).sameParts(as: Setup(model: .stealth)))
        XCTAssertEqual(Setup(model: .stealth, parts: Parts(mm: 90, teeth: 56)).title, "90 mm · 56T")
    }

    func testRatedRangeMatchesEachModelsSpecInEco() throws {
        let packs: [(BoardModel, Int?, Double?)] = [
            (.miniS, nil, 7), (.miniX, nil, 14), (.plus, nil, 14), (.stealth, nil, 14),
            (.dual, nil, nil), (.dualPlus, nil, nil), (.dual, 1, 7), (.dualPlus, 2, 12),
            (.miniS, 2, 12), (.miniX, 1, 7)
        ]
        for (model, pack, rated) in packs {
            XCTAssertEqual(model.ratedMiles(pack: pack), rated, "\(model) \(String(describing: pack))")
            let range = RangeModel(history: [], source: "", setup: Setup(model: model), modes: model.modeCount,
                                   model: model, pack: pack)
            XCTAssertEqual(range.modeCount, model.modeCount)
            let eco = try XCTUnwrap(range.range(mode: 1, charge: 100, reserve: 0))
            guard let rated else {
                XCTAssertNil(eco.rated, "\(model): an unknown pack has no rated range")
                XCTAssertEqual(eco.full, 7, accuracy: 0.1, "\(model): an unknown pack is assumed small")
                continue
            }
            // The original formula's Eco figure at the default rider weight, about 0.2% under the spec.
            XCTAssertEqual(try XCTUnwrap(eco.rated), rated, accuracy: rated * 0.01, "\(model)")
            XCTAssertEqual(eco.full, rated, accuracy: rated * 0.01, "\(model): stock parts start at the rated range")
        }
        // Faster modes cost more, and the Mini S's SR pack holds half a Mini X's XR.
        let miniS = RangeModel(history: [], source: "", setup: Setup(model: .miniS), modes: 3, model: .miniS)
        let miniX = RangeModel(history: [], source: "", setup: Setup(model: .miniX), modes: 3, model: .miniX)
        XCTAssertLessThan(miniX.rates[2].miles, miniX.rates[1].miles)
        XCTAssertEqual(miniS.rates[2].miles * 2, miniX.rates[2].miles, accuracy: 0.01)
        XCTAssertEqual(BoardModel.miniS.topMPH[2], 18)
        XCTAssertEqual(BoardModel.stealth.topMPH.last, 23.6)
    }

    func testModeSegmentsUseTheSameDistanceScaleAsTheRide() throws {
        for model in BoardModel.allCases {
            var board = Snapshot.demo
            board.ingest(.model, [UInt8(model.rawValue)])
            let setup = Setup(model: model, calibration: 1.04)
            var ride = try XCTUnwrap(Ride(board: board, source: "test", setup: setup, at: .now))
            ride.end = ride.start.addingTimeInterval(1200)
            ride.ticks += 100_000
            ride.remaining -= 30
            ride.segments = [
                ModeSegment(mode: 1, ticks: ride.startTicks, battery: ride.initial),
                ModeSegment(mode: 2, ticks: ride.startTicks + 40_000, battery: ride.initial - 12)
            ]
            let segments = try XCTUnwrap(RideExport(ride).segments)
            XCTAssertEqual(segments[0].miles, ride.miles * 0.4, accuracy: 1e-9, model.name)
            XCTAssertEqual(segments[1].miles, ride.miles * 0.6, accuracy: 1e-9, model.name)
            let samples = RangeModel.samples([ride], trips: []).sorted { $0.mode < $1.mode }
            XCTAssertEqual(samples.count, 2)
            for (sample, segment) in zip(samples, segments) {
                XCTAssertEqual(sample.rate, Double(sample.spent) / segment.miles, accuracy: 1e-9, model.name)
            }
        }
    }

    @MainActor
    func testStockRangeAndUndoKeepTheirBoardAfterReload() throws {
        var prefs = Preferences()
        let first = UUID()
        prefs.profile.peripheral = first
        prefs.profile.reported = .stealth
        prefs.choose(ChosenRange(miles: 8, mode: 4))
        prefs.apply(CalibrationSuggestion(setup: prefs.setup, calibration: 1.03, measured: 1.03,
                                          rides: 2, miles: 4, applicable: true, cause: nil))
        var restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        GarageStore.scope(&restored, to: UUID())
        XCTAssertEqual(restored.setup.calibration, 1)
        XCTAssertFalse(restored.undoCalibration())
        GarageStore.scope(&restored, to: first)
        restored.setModel(.miniS, reported: false)
        XCTAssertNil(restored.chosenRange)
        XCTAssertEqual(restored.setup.calibration, 1)
        XCTAssertFalse(restored.undoCalibration())
        restored.setModel(nil, reported: false)
        XCTAssertTrue(restored.valid)
        XCTAssertEqual(restored.shownModel, .stealth)
        XCTAssertEqual(restored.chosenRange, ChosenRange(miles: 8, mode: 4))
        XCTAssertEqual(restored.setup.calibration, 1.03)
        XCTAssertTrue(restored.undoCalibration())
        XCTAssertEqual(restored.setup, Setup(model: .stealth))
    }

    func testPackEnergyDefaultsToTheModelsStockPack() {
        XCTAssertEqual(PackCapacity.wattHours(pack: nil, model: .miniS).wattHours, PackCapacity.standardRange)
        XCTAssertEqual(PackCapacity.wattHours(pack: nil, model: .stealth).wattHours, PackCapacity.extendedRange)
        XCTAssertEqual(PackCapacity.wattHours(pack: 2, model: .miniS).wattHours, PackCapacity.extendedRange)
    }
}

extension BoardModelTests {
    @MainActor
    func testOverrideChangesScalingButNeverTheWritePath() throws {
        XCTAssertEqual(Field.settable, [.mode, .lights, .startup, .brightness, .pattern])
        let suite = "BoardModelTests.\(UUID())"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let now = Date.now
        for code: UInt8 in [5, 6] {
            let session = BoardSession(defaults: store)
            var board = Snapshot.demo
            board.ingest(.model, [code])
            board.ingest(.speed, [0, 0], at: now.addingTimeInterval(-2))
            board.ingest(.speed, [0, 0], at: now)
            session.simulateConnection(board: board, id: UUID())
            func locks() -> [Field: String] {
                Dictionary(uniqueKeysWithValues: Field.allCases.map { ($0, String(describing: session.controlLock(for: $0, at: now))) })
            }
            let writable = session.writable, before = locks()
            let permits = Field.allCases.map { field in (0...255).filter { session.board.permits(field, [UInt8($0)]) } }
            for model in BoardModel.allCases {
                session.prefs.setModel(model, reported: false)
                XCTAssertEqual(session.prefs.setup.model, model)
                XCTAssertEqual(session.writable, writable)
                XCTAssertEqual(locks(), before, "Override \(model) on code \(code)")
                XCTAssertEqual(Field.allCases.map { field in (0...255).filter { session.board.permits(field, [UInt8($0)]) } }, permits)
            }
            XCTAssertEqual(session.board.byte(.model), Int(code), "The override never touches the board")
            session.prefs.setModel(nil, reported: false)
            session.disconnect(forget: true)
        }
    }

    @MainActor
    func testDemoPreviewsEachModelWithStockParts() throws {
        let suite = "BoardModelTests.\(UUID())"
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let session = BoardSession(defaults: store)
        session.prefs.fit(Parts(mm: 97, teeth: 60))
        for model in BoardModel.allCases {
            session.preview(model: model)
            XCTAssertEqual(session.board.model, model)
            XCTAssertEqual(session.board.byte(.modeCount), model.modeCount)
            XCTAssertEqual(session.board.modeNames, model.modeNames)
            XCTAssertEqual(session.prefs.setup, Setup(model: model))
            XCTAssertEqual(session.boardName, model.name)
            XCTAssertEqual(session.modeSlots, Array(0..<model.modeCount))
            session.disconnect()
            XCTAssertEqual(session.prefs.setup.parts, Parts(mm: 97, teeth: 60), "The demo never keeps its setup")
        }
        session.preview()
        XCTAssertEqual(session.board.model, .miniX, "The default demo uses a stock Mini X")
        session.disconnect()
    }
}
