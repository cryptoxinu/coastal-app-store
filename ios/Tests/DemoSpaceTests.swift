import XCTest
@testable import Coastal

/// The demo is temporary: whatever is picked or rearranged in it, the rider's own places and layout stay as they were.
@MainActor
final class DemoSpaceTests: XCTestCase {
    private let home = PlanPlace(name: "Park", spot: Spot(lat: 39.74, lon: -104.99))
    private let tried = PlanPlace(name: "Library", spot: Spot(lat: 39.745, lon: -104.99))
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "demo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func store() throws -> UserDefaults {
        let suite = UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { store.removePersistentDomain(forName: suite) }
        return store
    }

    private func model(_ defaults: UserDefaults, _ history: RecentPlaces) -> PlanModel {
        PlanModel(planner: .forArguments(["-plan-sample"]), defaults: defaults, history: history)
    }

    /// The demo before agreeing has a session of its own. The one from Board, "Try the demo", runs on the rider's.
    func testNeitherDemoChangesTheRidersPlacesOrLayout() throws {
        for trial in [true, false] {
            let saved = try store(), trialStore = try store(), demoStore = try store()
            let history = RecentPlaces(file: folder.appending(path: "recent-\(trial).json"))
            let layout = try JSONEncoder().encode(DashboardLayout())
            saved.set(layout, forKey: DashboardLayout.key)
            let own = model(saved, history)
            own.pick(home, asStart: true)
            let places = try Data(contentsOf: history.file)

            let session = BoardSession(defaults: trial ? trialStore : saved, ridesURL: folder.appending(path: "rides-\(trial).json"),
                                       protectedDataAvailable: { true })
            session.preview()
            XCTAssertTrue(session.demo)
            let trips = TripSession(location: FakeLocation(), voice: TurnVoice(output: FakeSpeech(), defaults: saved),
                                    activity: TripActivity(host: FakeTripHost(), ride: nil), watch: FakeWatch(),
                                    store: TripStore(url: folder.appending(path: "trip.json")), defaults: saved)
            trips.follow(own)
            let demo = DemoSpace(session: session, trips: trips, dashboard: layout, defaults: demoStore, planner: .forArguments(["-plan-sample"]))
            trips.follow(demo.plan)
            XCTAssertTrue(trips.promises === demo.plan)
            XCTAssertEqual(demo.dashboard, layout, "Starts as the rider's own")
            XCTAssertEqual(demo.plan.recent, [], "The rider's places are not shown in a demo")

            demo.plan.pick(tried, asStart: true)
            XCTAssertEqual(demo.plan.recent, [tried])
            var changed = DashboardLayout()
            changed.toggle(.speed)
            demo.dashboard = try JSONEncoder().encode(changed)
            XCTAssertNotEqual(DashboardLayout.read(demo.dashboard), DashboardLayout())

            trips.follow(own)
            XCTAssertTrue(trips.promises === own)
            XCTAssertEqual(try Data(contentsOf: history.file), places)
            XCTAssertEqual(own.recent, [home])
            XCTAssertEqual(model(saved, history).recent, [home], "And after a relaunch")
            XCTAssertEqual(saved.data(forKey: DashboardLayout.key), layout)
        }
    }
}
