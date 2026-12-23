import XCTest
@testable import Coastal

@MainActor
final class AgeCheckTests: XCTestCase {
    private final class Signal: AgeSignal {
        let required: Bool?
        let response: AgeAnswer?
        var requests = 0, checks = 0
        init(_ required: Bool?, _ response: AgeAnswer?) {
            self.required = required
            self.response = response
        }
        func needsAgeRange() async throws -> Bool {
            checks += 1
            guard let required else { throw CocoaError(.fileReadUnknown) }
            return required
        }
        func request() async throws -> AgeAnswer {
            requests += 1
            guard let response else { throw CocoaError(.fileReadUnknown) }
            return response
        }
    }

    func testNoRangeRequestWhereNotRequiredOrEligibilityUnknown() async {
        let exempt = Signal(false, nil)
        let unknown = Signal(nil, .adult)
        let allowed = await AgeCheck.run(exempt)
        let undecided = await AgeCheck.run(unknown)
        XCTAssertEqual(allowed, .continueSetup)
        XCTAssertEqual(undecided, .continueSetup, "An unknown rule must not lock out every rider")
        XCTAssertEqual(unknown.checks, 2)
        XCTAssertEqual(exempt.requests, 0)
        XCTAssertEqual(unknown.requests, 0)
    }

    func testRequiredSignalNeverAssumesAnAdult() async {
        for (answer, expected): (AgeAnswer?, AgeCheck) in [
            (.adult, .continueSetup), (.underage, .underage), (.missing, .retry), (.refused, .retry), (nil, .retry)
        ] {
            let service = Signal(true, answer)
            let outcome = await AgeCheck.run(service)
            XCTAssertEqual(outcome, expected)
            XCTAssertEqual(service.requests, 1)
        }
        XCTAssertEqual(AgeAnswer(lower: nil, upper: 18), .underage)
        XCTAssertEqual(AgeAnswer(lower: 18, upper: nil), .adult)
        XCTAssertEqual(AgeAnswer(lower: nil, upper: nil), .missing)
        XCTAssertEqual(AgeAnswer(lower: 16, upper: 20), .missing)
    }
}
