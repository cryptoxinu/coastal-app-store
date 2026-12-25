import XCTest
@testable import Coastal

final class ConnectSceneTests: XCTestCase {
    func testEveryStateHasOneMainActionAtMostAndAWayOut() {
        for status in [BoardStatus.notFound, .noReply, .unsupported, .pairAgain, .pairingHelp, .noPermission] {
            let info = ConnectInfo(status: status)
            XCTAssertTrue(info.failed)
            XCTAssertNotNil(status.action, "\(status) has its one button")
            XCTAssertEqual(info.extras, status == .notFound ? [.guide] : [], "\(status) has only one button, and the steps when no board answers")
            XCTAssertEqual(info.signal, .none)
        }
        for status in [BoardStatus.searching, .choosing, .pairingPrompt, .connecting] {
            XCTAssertTrue(ConnectInfo(status: status).extras.contains(.cancel), "\(status) can be cancelled")
        }
        for status in [BoardStatus.newRider, .disconnected("Board"), .looking("Board")] {
            XCTAssertTrue(ConnectInfo(status: status).extras.contains(.guide))
        }
    }

    func testRingsSpreadWhileLookingAndCloseWhileConnecting() {
        XCTAssertEqual(ConnectInfo(status: .searching).signal, .spreading)
        XCTAssertEqual(ConnectInfo(status: .looking("Board")).signal, .spreading)
        XCTAssertEqual(ConnectInfo(status: .pairingPrompt).signal, .closed, "iOS's question interrupts nothing on screen")
        XCTAssertEqual(ConnectInfo(status: .connecting).signal, .closed)
        XCTAssertLessThan(ConnectInfo(status: .notFound).light, ConnectInfo(status: .searching).light)
        XCTAssertEqual(ConnectInfo(status: .newRider).light, 1)
    }

    func testOneLineSaysTheOneThingToDo() {
        func line(_ status: BoardStatus, wait: Bool = false, found: Int = 0, unsupported: [String] = []) -> String? {
            ConnectInfo.line(for: status, longWait: wait, found: found, unsupported: unsupported)
        }
        XCTAssertEqual(line(.newRider), "Turn it on and keep it close.")
        XCTAssertEqual(line(.looking("Board")), "Turn it on and keep it close.", "A paired board needs no presses")
        XCTAssertEqual(line(.searching), "Quickly press the board’s power button 5 times.")
        XCTAssertEqual(line(.looking("Board"), wait: true), "Close other board apps and disconnect other phones.")
        XCTAssertNil(line(.choosing, found: 1))
        XCTAssertNotNil(line(.choosing, found: 2), "Two boards: the rider is told how to be sure")
        XCTAssertEqual(line(.notFound, unsupported: ["Not this one."]), "Not this one.")
        XCTAssertEqual(line(.searching, unsupported: ["Not this one."]), "Quickly press the board’s power button 5 times.", "A stranger's board hides no step")
        XCTAssertNil(line(.pairingPrompt), "Nothing competes with the question iOS asks")
    }

    func testDistanceWordsNeedAReadingAndDoNotFlicker() {
        XCTAssertNil(BoardDistance.close(nil, before: nil))
        XCTAssertNil(BoardDistance.close(127, before: true), "iOS's value for no reading")
        XCTAssertEqual(BoardDistance.close(-65, before: nil), true)
        XCTAssertEqual(BoardDistance.close(-70, before: true), true)
        XCTAssertEqual(BoardDistance.close(-70, before: false), false)
        XCTAssertEqual(BoardDistance.close(-80, before: true), false)
        XCTAssertEqual(BoardDistance.words(true), "Close")
        XCTAssertEqual(BoardDistance.words(false), "Farther away")
        XCTAssertNil(BoardDistance.words(nil))
    }

    func testThePowerButtonShowsFivePressesThenTheBlueLight() {
        let turn = (0..<100).map { PowerPress.Moment.at(Double($0) * 0.04 + 0.01) }
        XCTAssertEqual(Set(turn.map(\.presses)), [1, 2, 3, 4, 5])
        XCTAssertTrue(turn.contains { $0.down })
        XCTAssertTrue(turn.filter(\.blue).allSatisfy { $0.presses == 5 && !$0.down }, "The light comes after the fifth press")
        XCTAssertEqual(PowerPress.Moment(), PowerPress.Moment(presses: 5, down: false, blue: true), "Standing still, it shows the finished step")
    }

    func testForgettingTheOldPairingIsTheLastDrawnStep() {
        XCTAssertEqual(PairingSteps().steps.map(\.art), [.turnOn, .fivePresses, .pair])
        XCTAssertEqual(PairingSteps(again: true).steps.last?.art, .forget)
    }
}
