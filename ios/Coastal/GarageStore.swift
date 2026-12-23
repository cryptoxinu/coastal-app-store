import Foundation
import OSLog

enum WheelColor: String, Codable, CaseIterable, Sendable {
    case charcoal, orange, ivory, crimson, blue, teal, violet, yellow
}

struct WheelSetup: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    init(id: UUID = UUID(), name: String, mm: Int, teeth: Int, color: WheelColor) {
        self.id = id
        self.name = name
        self.mm = mm
        self.teeth = teeth
        self.color = color
    }

    var name: String
    var mm: Int
    var teeth: Int
    var color: WheelColor

    var parts: Parts { Parts(mm: mm, teeth: teeth) }
    var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 32
            && (60...130).contains(mm) && (40...100).contains(teeth)
    }
}

enum BoardFinish: String, Codable, Sendable { case orangeCamo }

enum BoardLook: Codable, Equatable, Sendable {
    case stock, finish(BoardFinish), photo(UUID)

    var photoID: UUID? {
        if case let .photo(id) = self { return id }
        return nil
    }
}

struct BoardProfile: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var peripheral: UUID?
    var reported: BoardModel?
    var override: BoardModel?
    var name = ""
    var look = BoardLook.stock
    var underneath = false
    var activeSetup: UUID?
    var reserve = 15
    var tuning: [String: Double] = [:]
    var startingRange: [String: ChosenRange] = [:]

    var model: BoardModel? { override ?? reported }
    var title: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? model?.name ?? "Boosted board" : String(trimmed.prefix(32))
    }

    mutating func clear(_ key: String) {
        tuning[key] = nil
        startingRange[key] = nil
    }
}

extension Preferences {
    var profile: BoardProfile {
        get { profiles.first { $0.id == selected } ?? BoardProfile(id: selected) }
        set {
            if let index = profiles.firstIndex(where: { $0.id == newValue.id }) {
                profiles[index] = newValue
            } else { profiles.append(newValue) }
        }
    }

    var tuningBoard: String? { profile.peripheral?.uuidString }
    var shownModel: BoardModel? { profile.model }
    var boardName: String { profile.title }
    var reserve: Int {
        get { profile.reserve }
        set { profile.reserve = newValue }
    }

    mutating func setModel(_ model: BoardModel?, reported: Bool) {
        let before = shownModel
        if reported { profile.reported = model } else { profile.override = model }
        guard before != shownModel else { return }
        profile.clear("stock")
        let board = tuningBoard
        calibrationHistory?.removeAll { $0.board == board && $0.key == "stock" }
        if case .finish = profile.look, shownModel?.shape != .mini { profile.look = .stock }
    }

    var activeSetup: WheelSetup? { setups.first { $0.id == profile.activeSetup } }

    func setup(for item: WheelSetup?) -> Setup {
        var result = Setup(model: shownModel, parts: item?.parts, id: item?.id)
        result.calibration = profile.tuning[result.key] ?? 1
        return result
    }

    var setup: Setup {
        get { setup(for: activeSetup) }
        set {
            guard setup.sameParts(as: newValue) else { return }
            profile.tuning[newValue.key] = newValue.calibration
        }
    }

    var setupTitle: String { activeSetup.map { $0.name + " · " + setup.detail } ?? setup.title }

    mutating func saveSetup(_ item: WheelSetup, select: Bool = true) {
        guard item.valid else { return }
        if let index = setups.firstIndex(where: { $0.id == item.id }) {
            if setups[index].parts != item.parts { resetSetup(item.id, removing: false) }
            setups[index] = item
        } else { setups.append(item) }
        if select { profile.activeSetup = item.id }
    }

    mutating func deleteSetup(_ id: UUID) {
        resetSetup(id, removing: true)
        setups.removeAll { $0.id == id }
    }

    private mutating func resetSetup(_ id: UUID, removing: Bool) {
        for index in profiles.indices {
            profiles[index].clear(id.uuidString)
            if removing && profiles[index].activeSetup == id { profiles[index].activeSetup = nil }
        }
        calibrationHistory?.removeAll { $0.key == id.uuidString }
    }

    var chosenRange: ChosenRange? { profile.startingRange[setup.key] }
    mutating func choose(_ range: ChosenRange?) {
        let key = setup.key
        profile.startingRange[key] = range.map {
            ChosenRange(miles: min(Self.chosenMiles.upperBound, max(Self.chosenMiles.lowerBound, $0.miles)),
                        mode: min(Self.chosenModes.upperBound, max(Self.chosenModes.lowerBound, $0.mode)))
        }
    }

    var valid: Bool {
        let ids = Set(setups.map(\.id))
        let keys = Set(ids.map(\.uuidString)).union(["stock"])
        let boards = profiles.compactMap(\.peripheral)
        let photos = profiles.compactMap { $0.look.photoID }
        return ids.count == setups.count && setups.allSatisfy(\.valid)
            && Set(profiles.map(\.id)).count == profiles.count
            && Set(boards).count == boards.count && Set(photos).count == photos.count
            && profiles.allSatisfy { board in
                (0...50).contains(board.reserve) && board.name.count <= 32
                    && (board.activeSetup.map(ids.contains) ?? true)
                    && board.tuning.allSatisfy { keys.contains($0.key) && (0.6...1.5).contains($0.value) }
                    && board.startingRange.allSatisfy {
                        keys.contains($0.key) && Self.chosenMiles.contains($0.value.miles) && Self.chosenModes.contains($0.value.mode)
                    }
            }
    }
}

@MainActor
final class GarageStore {
    private let defaults: UserDefaults
    let ridesURL: URL
    private var savedRevision: UUID?
    private var blocked = false
    private let log = Logger(subsystem: "Coastal", category: "Garage")
    private(set) var recoveryNeeded = false

    init(defaults: UserDefaults, ridesURL: URL? = nil) {
        self.defaults = defaults
        // Independent defaults suites (including radio replay) must never touch the rider's history.
        let file = defaults.string(forKey: "historyID").flatMap(UUID.init(uuidString:)) ?? UUID()
        self.ridesURL = ridesURL ?? URL.applicationSupportDirectory
            .appending(path: defaults === UserDefaults.standard ? "Rides.json" : "Rides-\(file).json")
        if defaults !== UserDefaults.standard { defaults.set(file.uuidString, forKey: "historyID") }
    }

    /// Selecting a peripheral only moves the display and calibration scope. Trust stays in BoardSession.
    static func scope(_ prefs: inout Preferences, to id: UUID?) {
        if let existing = prefs.profiles.first(where: { $0.peripheral == id }) {
            prefs.selected = existing.id
        } else if let id, prefs.profile.peripheral == nil {
            prefs.profile.peripheral = id
        } else {
            prefs.selected = UUID()
            if let id { prefs.profile = BoardProfile(id: prefs.selected, peripheral: id) }
        }
    }

    func load() -> Preferences {
        var prefs = Preferences()
        if let data = defaults.data(forKey: "garage") {
            do {
                let decoded = try JSONDecoder().decode(Preferences.self, from: data)
                guard decoded.valid else { throw CocoaError(.fileReadCorruptFile) }
                prefs = decoded
            } catch {
                recoveryNeeded = true
                log.error("Unreadable garage, code \((error as NSError).code)")
                defaults.set(data, forKey: "garageBackup-\(UUID())")
            }
        }
        do {
            let data = try Data(contentsOf: ridesURL)
            let rides = try JSONDecoder().decode([Ride].self, from: data)
            guard rides.allSatisfy(\.validSnapshot), Set(rides.map(\.id)).count == rides.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
            prefs.rides = rides
        } catch CocoaError.fileReadNoSuchFile {
            // No ride recorded yet.
        } catch {
            recoveryNeeded = true
            log.error("Unreadable history, code \((error as NSError).code)")
            do {
                try FileManager.default.moveItem(at: ridesURL, to: ridesURL.appendingPathExtension("unreadable-\(UUID())"))
            } catch {
                blocked = true
                log.error("History could not be set aside, code \((error as NSError).code)")
            }
        }
        savedRevision = prefs.rideRevision
        return prefs
    }

    func save(_ prefs: Preferences) throws {
        guard prefs.valid else { throw CocoaError(.fileWriteUnknown) }
        let settings = try JSONEncoder().encode(prefs)
        if savedRevision != prefs.rideRevision {
            guard !blocked, prefs.rides.allSatisfy(\.validSnapshot) else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.createDirectory(at: ridesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(prefs.rides).write(to: ridesURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            savedRevision = prefs.rideRevision
        }
        defaults.set(settings, forKey: "garage")
    }
}

extension Ride {
    var validSnapshot: Bool {
        startTicks <= ticks && setup.valid && (0...100).contains(initial)
            && (0...100).contains(remaining) && setup.factor.isFinite
    }
}
