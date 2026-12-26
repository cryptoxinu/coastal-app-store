import CoreLocation
import XCTest
@testable import Coastal

@MainActor
final class SavedPlacesTests: XCTestCase {
    private var folder: URL!
    private var store: SavedPlaceStore!
    private let library = Spot(lat: 39.745, lon: -104.99), park = Spot(lat: 39.74, lon: -104.99), pier = Spot(lat: 39.75, lon: -104.98)

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        store = SavedPlaceStore(file: folder.appending(path: "Plan/places.json"))
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func model(_ store: SavedPlaceStore?) throws -> PlanModel {
        let suite = UUID().uuidString
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return PlanModel(planner: .forArguments(["-plan-sample"]), defaults: try XCTUnwrap(UserDefaults(suiteName: suite)),
                         history: RecentPlaces(file: folder.appending(path: "recent.json")), places: store)
    }

    func testHomeWorkAndOtherPlacesStayInOrderAcrossLaunches() throws {
        let plan = try model(store)
        try plan.save(SavedPlace(kind: .other, name: "  Climbing gym ", address: "1 Pier Road", spot: pier))
        try plan.save(SavedPlace(kind: .work, address: "Library, Main Street", spot: library))
        try plan.save(SavedPlace(kind: .home, spot: park))
        XCTAssertEqual(try model(store).saved.map(\.name), ["Home", "Work", "Climbing gym"])
        XCTAssertEqual(SavedPlacesSection.missing(plan.saved), [.other])

        // There is one Home. A new one takes the old one's place.
        try plan.save(SavedPlace(kind: .home, spot: pier))
        XCTAssertEqual(plan.saved.map(\.name), ["Home", "Work", "Climbing gym"])
        XCTAssertEqual(plan.saved.first?.spot, pier)
        XCTAssertEqual(plan.saved.first?.detail, "Point on the map")
        XCTAssertEqual(plan.saved.matching("main").map(\.name), ["Work"])
        XCTAssertEqual(plan.saved.matching(" "), [])

        try plan.removeSaved(try XCTUnwrap(plan.saved.last).id)
        XCTAssertEqual(try model(store).saved.map(\.name), ["Home", "Work"])
        plan.clearSaved()
        XCTAssertTrue(plan.saved.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.file.path))
        XCTAssertEqual(SavedPlacesSection.missing(plan.saved), [.home, .work, .other])
    }

    func testUsingASavedPlaceDoesNotFillRecentPlaces() throws {
        let plan = try model(store)
        plan.pick(PlanPlace(name: "Library", spot: library), asStart: true)
        plan.pick(PlanPlace(name: "Park", spot: park), asStart: true)
        try plan.save(SavedPlace(kind: .home, spot: park))
        XCTAssertEqual(plan.otherRecent.map(\.name), ["Library"], "Home isn't listed twice")
        plan.use(plan.saved[0], asStart: false)
        XCTAssertEqual(plan.destination?.name, "Home")
        XCTAssertEqual(plan.recent.map(\.name), ["Park", "Library"])
    }

    func testMovingHomeMovesTheTripOnScreen() throws {
        let plan = try model(store)
        let home = SavedPlace(kind: .home, spot: park)
        try plan.save(home)
        plan.start(from: PlanPlace(name: "Library", spot: library))
        plan.use(home, asStart: false)
        try plan.save(SavedPlace(id: home.id, kind: .home, spot: pier))
        XCTAssertEqual(plan.destination, PlanPlace(name: "Home", spot: pier))
        XCTAssertEqual(plan.origin?.name, "Library")
        // Another place leaves the trip alone.
        try plan.save(SavedPlace(kind: .work, spot: library))
        XCTAssertEqual(plan.destination?.spot, pier)
    }

    /// Changing a place before there is a start keeps looking for one, with the new address.
    func testMovingHomeWithoutAStartKeepsTheDestination() throws {
        let plan = try model(store)
        let home = SavedPlace(kind: .home, spot: park)
        try plan.save(home)
        plan.use(home, asStart: false)
        XCTAssertNil(plan.origin)
        let before = plan.phase
        try plan.save(SavedPlace(id: home.id, kind: .home, spot: pier))
        XCTAssertEqual(plan.destination, PlanPlace(name: "Home", spot: pier))
        XCTAssertEqual(plan.phase, before)
    }

    func testAnUnreadableFileIsNeverWrittenOver() throws {
        // A folder in the file's place reads like a file on a locked iPhone: there, but not readable.
        try FileManager.default.createDirectory(at: store.file, withIntermediateDirectories: true)
        let plan = try model(store)
        XCTAssertNotNil(plan.savedProblem)
        XCTAssertThrowsError(try plan.save(SavedPlace(kind: .home, spot: park)))
        XCTAssertTrue(plan.saved.isEmpty)
        try FileManager.default.removeItem(at: store.file)
        try store.save([SavedPlace(kind: .work, spot: library)])
        try plan.save(SavedPlace(kind: .home, spot: park))
        XCTAssertEqual(plan.saved.map(\.name), ["Home", "Work"], "What the file held is still there")
        XCTAssertNil(plan.savedProblem)
    }

    func testOneDamagedPlaceDoesNotHideTheOthers() throws {
        try store.save([SavedPlace(kind: .home, spot: park), SavedPlace(kind: .other, name: "Gym", spot: pier)])
        var items = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: store.file)) as? [[String: Any]])
        items[0]["spot"] = "nowhere"
        try JSONSerialization.data(withJSONObject: items).write(to: store.file)
        XCTAssertEqual(try store.read().map(\.name), ["Gym"])
        try Data("{".utf8).write(to: store.file)
        XCTAssertEqual(try store.read(), [])
    }

    func testOnlyARealPlaceIsSaved() throws {
        XCTAssertFalse(SavedPlace(kind: .other, name: "  ", spot: park).valid)
        XCTAssertFalse(SavedPlace(kind: .home, spot: Spot(lat: 120, lon: 0)).valid)
        XCTAssertEqual(SavedPlace(kind: .other, name: String(repeating: "a", count: 90), spot: park).name.count, SavedPlace.nameLimit)
        let full = (0...SavedPlaceStore.limit).map { SavedPlace(kind: .other, name: "Place \($0)", spot: park) }
        XCTAssertThrowsError(try store.save(full))
        XCTAssertNoThrow(try store.save(Array(full.dropLast())))
    }

    func testAPointHasNoNameToSuggest() {
        XCTAssertTrue(PlanPlace(point: park).isPoint)
        XCTAssertFalse(PlanPlace(name: "Park", spot: park).isPoint)
    }

    func testADemoHasNoneOfTheRidersPlaces() throws {
        try store.save([SavedPlace(kind: .home, spot: park)])
        let demo = try model(nil)
        XCTAssertEqual(demo.saved, [])
        try demo.save(SavedPlace(kind: .home, spot: pier))
        XCTAssertEqual(try store.read().first?.spot, park)
    }

    // MARK: Backups

    func testABackupBringsPlacesButKeepsTheHomeAlreadySet() async throws {
        let there = [SavedPlace(kind: .home, spot: pier), SavedPlace(kind: .work, spot: library), SavedPlace(kind: .other, name: "Gym", spot: park)]
        let data = try RiderArchive.data(prefs: Preferences(), recent: [], saved: there).data
        let backup = try BackupImport(data: data)
        let suite = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = BoardSession(defaults: defaults, ridesURL: folder.appending(path: "Rides.json"), protectedDataAvailable: { true })
        let plan = try model(store)
        try plan.save(SavedPlace(kind: .home, spot: park))
        let preview = backup.preview(in: session.prefs, saved: plan.saved)
        XCTAssertEqual(preview.places, 2)
        XCTAssertFalse(preview.empty)
        let routes = RouteStore(directory: folder.appending(path: "Routes"), thumbnails: folder.appending(path: "Thumbs"))
        try await session.restore(backup, plan: plan, preview: preview, store: routes)
        XCTAssertEqual(plan.saved.map(\.name), ["Home", "Work", "Gym"])
        XCTAssertEqual(plan.saved.first?.spot, park)
        XCTAssertEqual(try model(store).saved, plan.saved)
        XCTAssertEqual(backup.preview(in: session.prefs, saved: plan.saved).places, 0)
    }

    func testABackupWithAnImpossiblePlaceIsRefused() throws {
        let data = try RiderArchive.data(prefs: Preferences(), recent: [], saved: [SavedPlace(kind: .home, spot: park)]).data
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var places = try XCTUnwrap(json["savedPlaces"] as? [[String: Any]])
        places[0]["spot"] = ["lat": 400, "lon": 0]
        json["savedPlaces"] = places
        XCTAssertThrowsError(try BackupImport(data: JSONSerialization.data(withJSONObject: json)))
        json["savedPlaces"] = nil
        XCTAssertNoThrow(try BackupImport(data: JSONSerialization.data(withJSONObject: json)), "Older backups have none")
    }
}

final class SupportCoastalTests: XCTestCase {
    func testAsksOnceAfterAFewRidesAndNeverInTheDemo() {
        XCTAssertTrue(SupportLinks.asks(rides: 3, finished: true, demo: false, asked: false))
        XCTAssertFalse(SupportLinks.asks(rides: 2, finished: true, demo: false, asked: false))
        XCTAssertFalse(SupportLinks.asks(rides: 30, finished: false, demo: false, asked: false))
        XCTAssertFalse(SupportLinks.asks(rides: 3, finished: true, demo: true, asked: false))
        XCTAssertFalse(SupportLinks.asks(rides: 3, finished: true, demo: false, asked: true))
    }

    func testOnlyARealXPageIsOpened() {
        XCTAssertNotNil(SupportLinks.link("https://x.com/example"))
        for text in ["", "$(COASTAL_X)", "http://x.com/example", "https://x.com.example.org/a", "https://example.org"] {
            XCTAssertNil(SupportLinks.link(text), text)
        }
    }

    func testAPostAlsoLeadsToItsPage() throws {
        let post = try XCTUnwrap(SupportLinks.link("https://x.com/example/status/1")), page = try XCTUnwrap(URL(string: "https://x.com/example"))
        XCTAssertEqual(SupportLinks.post(post), post)
        XCTAssertEqual(SupportLinks.profile(post), page)
        XCTAssertNil(SupportLinks.post(page))
        XCTAssertEqual(SupportLinks.profile(page), page)
        XCTAssertNil(SupportLinks.profile(try XCTUnwrap(URL(string: "https://x.com"))))
    }

    /// Boards from a backup have no radio address, and a forgotten board leaves the others behind.
    @MainActor func testTheTourIsForRidersWithoutABoardOrRides() {
        var prefs = Preferences()
        XCTAssertTrue(FirstTour.isNew(prefs, savedBoard: nil))
        XCTAssertFalse(FirstTour.isNew(prefs, savedBoard: UUID()))
        prefs.profile.restored = true
        XCTAssertFalse(FirstTour.isNew(prefs, savedBoard: nil))
        prefs.profile.restored = false
        prefs.profile.peripheral = UUID()
        XCTAssertFalse(FirstTour.isNew(prefs, savedBoard: nil))
    }

    @MainActor func testALongNameLeavesRoomForTheOtherButtons() {
        XCTAssertEqual(SavedPlaceButtons.short("Home"), "Home")
        XCTAssertEqual(SavedPlaceButtons.short("Twenty letters here."), "Twenty letters here.")
        XCTAssertEqual(SavedPlaceButtons.short("Civic Center Park on Sundays"), "Civic Center Park o…")
    }

    /// The help says what the code does, so a changed number changes here too.
    func testHelpMatchesTheNumbersItExplains() {
        XCTAssertEqual(RoadScore.graceMiles, 0.1)
        XCTAssertEqual(TripScore.easyWalk, 10)
        XCTAssertEqual(RouteQuality.order.compactMap { RoadScore.values[$0] }, [100, 92, 72, 52, 10, 0])
        let streets = HowTopic.streets.factors.map(\.text).joined(separator: " ")
        XCTAssertTrue(streets.contains("below 4"))
        for topic in HowTopic.allCases {
            XCTAssertEqual(Set(topic.factors.map(\.title)).count, topic.factors.count)
            XCTAssertLessThanOrEqual(topic.factors.map(\.text.count).max() ?? 0, 130, topic.title)
        }
    }

    @MainActor func testABuildCanCarryItsOwnBoardPictures() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appending(path: "BoardPictures"), withIntermediateDirectories: true)
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 6, height: 4)).image { $0.fill(CGRect(x: 0, y: 0, width: 6, height: 4)) }
        try XCTUnwrap(picture.pngData()).write(to: folder.appending(path: "BoardPictures/Board-mini-x-top.png"))
        XCTAssertNotNil(BoardPicture.carried("Board-mini-x-top", in: folder))
        XCTAssertNil(BoardPicture.carried("Board-mini-s-top", in: folder))
        XCTAssertNil(BoardPicture.carried("Board-mini-x-top", in: Bundle.main.bundleURL), "The public build has only our own drawings")
    }
}
