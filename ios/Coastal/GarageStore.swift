import Foundation
import OSLog
import UIKit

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
    var restored = false
    var declinedMatches: Set<UUID> = []
    var reported: BoardModel?
    var fullChargeDismissed: Bool?
    /// The battery pack the rider checked against the 2017 recall, or "unknown" when the board didn't report it.
    var recallPack: String?
    var override: BoardModel?
    /// The rider has seen which model Coastal shows for it. Nil for a board saved by an earlier version.
    var checked: Bool?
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
        let stock = BoardModel.allCases.map { Setup(model: $0).key } + [Setup(model: nil).key]
        let keys = Set(ids.map(\.uuidString)).union(stock)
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
    private let customURL: URL?
    private let protectedDataAvailable: () -> Bool
    private(set) lazy var ridesURL: URL = {
        if let customURL { return customURL }
        if defaults === UserDefaults.standard { return URL.applicationSupportDirectory.appending(path: "Rides.json") }
        // Independent suites, including radio replay, never touch the rider's history.
        let file = defaults.string(forKey: "historyID").flatMap(UUID.init(uuidString:)) ?? UUID()
        defaults.set(file.uuidString, forKey: "historyID")
        return URL.applicationSupportDirectory.appending(path: "Rides-\(file).json")
    }()
    private let writeFile: (Data, URL) throws -> Void
    private var savedRevision: UUID?
    private(set) var settingsUnavailable = true
    private(set) var historyPending = false
    private(set) var blocked = false
    /// The phone hasn't opened its protected storage yet: before the first unlock, and for a moment on a first launch.
    /// Nothing is wrong, so nobody is told.
    private(set) var waiting = false
    private let log = Logger(subsystem: "Coastal", category: "Garage")
    private(set) var recoveryNeeded = false

    init(defaults: UserDefaults, ridesURL: URL? = nil, protectedDataAvailable: @escaping () -> Bool = { UIApplication.shared.isProtectedDataAvailable },
         writeFile: @escaping (Data, URL) throws -> Void = { data, url in
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }) {
        self.writeFile = writeFile
        self.defaults = defaults
        customURL = ridesURL
        self.protectedDataAvailable = protectedDataAvailable
    }

    /// Selecting a peripheral only moves the display and calibration scope. Trust stays in BoardSession.
    static func scope(_ prefs: inout Preferences, to id: UUID?) {
        if let existing = prefs.profiles.first(where: { $0.peripheral == id && (id != nil || $0.isDraft) }) {
            // An unpaired draft belongs only to the next new board. Choosing a saved board discards it.
            if id != nil {
                let drafts = prefs.profiles.filter(\.isDraft)
                prefs.profiles.removeAll { $0.isDraft }
                for draft in drafts {
                    if let photo = draft.look.photoID { BoardPhoto.remove(photo) }
                }
            }
            prefs.selected = existing.id
        } else if let id, prefs.profile.isDraft {
            prefs.profile.peripheral = id
            prefs.profile.checked = true
        } else {
            prefs.selected = UUID()
            if let id { prefs.profile = BoardProfile(id: prefs.selected, peripheral: id, checked: true) }
        }
    }

    private var needsMarker = false
    private var marker: URL? {
        if let customURL { return customURL.deletingLastPathComponent().appending(path: "Garage.open") }
        guard defaults === UserDefaults.standard else { return nil }
        return URL.applicationSupportDirectory.appending(path: "Garage.open")
    }

    // UIApplication reports a locked screen even after first unlock. A successful read
    // with this file protection class also lets the Watch launch us from a pocket.
    private func canOpen() -> Bool {
        guard let marker else { return protectedDataAvailable() }
        do {
            needsMarker = try Data(contentsOf: marker) != Data([1])
            return true
        } catch CocoaError.fileReadNoSuchFile {
            needsMarker = true
            // Upgrades have no marker yet. A previous history file is protected the same way.
            do {
                let history = try FileHandle(forReadingFrom: ridesURL)
                defer { try? history.close() }
                _ = try history.read(upToCount: 1)
                return true
            } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
                return protectedDataAvailable() || defaults.data(forKey: "garage") != nil
            } catch {
                // An unlocked phone can still have a damaged file. Let readHistory report it.
                return protectedDataAvailable()
            }
        } catch {
            log.error("First unlock marker unavailable, code \((error as NSError).code)")
            return protectedDataAvailable()
        }
    }

    private func markOpened() {
        guard needsMarker, let marker else { return }
        do {
            try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            log.error("First unlock marker not saved, code \((error as NSError).code)")
        }
    }

    func load(fallback: Preferences? = nil, at now: Date = .now) -> Preferences {
        // Only check when opening. After first authentication a recorded ride must still
        // checkpoint when the rider turns off the screen.
        waiting = !canOpen()
        guard !waiting else {
            settingsUnavailable = true
            blocked = true
            return Preferences()
        }
        blocked = false
        let copies = RecoveryCopies(history: ridesURL, now: now)
        do { try copies.prune(in: defaults) }
        catch { log.error("Could not expire recovery copies, code \((error as NSError).code)") }
        do {
            try finishStep(copies)
            try migrate(copies)
        } catch {
            // Nothing opens or saves over the original until both copies can be written. Reopening tries again.
            log.error("Saved data still needs moving, code \((error as NSError).code)")
            settingsUnavailable = true
            blocked = true
            return Preferences()
        }
        var prefs = fallback ?? Preferences()
        let data = defaults.data(forKey: "garage")
        if let data {
            do {
                let decoded = try JSONDecoder().decode(Preferences.self, from: data)
                guard decoded.valid else { throw CocoaError(.fileReadCorruptFile) }
                prefs = decoded
                if decoded.recovered {
                    recoveryNeeded = true
                    copies.keep(data, in: defaults)
                    log.error("Damaged garage entries set aside")
                }
            } catch Preferences.StorageError.newerVersion {
                blocked = true
                settingsUnavailable = true
                log.error("Garage requires a newer version of Coastal")
                return Preferences()
            } catch {
                recoveryNeeded = true
                log.error("Unreadable garage, code \((error as NSError).code)")
                copies.keep(data, in: defaults)
            }
        }
        if let rides = readHistory(at: now) {
            prefs.rides = rides
            // An old checkpoint names its wheels, so nothing else can read it. Its ride moved with the others.
            if let checkpoint = defaults.data(forKey: "inProgress").flatMap(NamedWheels.checkpoint),
               rides.contains(where: { $0.id == checkpoint }) { defaults.removeObject(forKey: "inProgress") }
        }
        // Before first unlock both protected history and defaults may be inaccessible.
        settingsUnavailable = blocked && data == nil
        if !blocked, !recoveryNeeded { markOpened() }
        savedRevision = historyPending ? nil : prefs.rideRevision
        return prefs
    }

    /// The first version's settings also held the rides. They stay in place, with a recovery copy beside them, until the
    /// history file and today's settings are both written and read back.
    private func migrate(_ copies: RecoveryCopies) throws {
        // Settings that version couldn't open may be all there is, or all that still opens.
        let garage = defaults.data(forKey: "garage"), undated = defaults.data(forKey: RecoveryCopies.undated)
        let saved = [garage, undated].compactMap { $0 }
        guard let data = saved.first(where: { !NamedWheels.unreadable($0) }) ?? saved.first else { return }
        let paired = defaults.string(forKey: "paired").flatMap(UUID.init(uuidString:))
        let named = NamedWheels(data, setAside: undated,
                                unfinished: defaults.data(forKey: "inProgress"), paired: paired)
        guard let first = FirstGarage(try named?.firstGarage() ?? data) else { return copies.adoptUndated(in: defaults) }
        copies.keep(data, in: defaults)
        let replaced = garage.map { $0 != data } ?? false
        if replaced, let garage { copies.keep(garage, in: defaults) }
        let moved: (prefs: Preferences, damaged: Bool)
        do { moved = try first.converted(paired: paired) }
        catch {
            // Never open today's settings from it: they would leave its rides out, and the next save would replace them.
            log.error("First garage unreadable, code \((error as NSError).code)")
            throw error
        }
        guard let stored = readHistory(at: copies.now) else { throw CocoaError(.fileReadUnknown) }
        var prefs = moved.prefs
        let ids = Set(prefs.rides.map(\.id))
        prefs.rides = (prefs.rides + stored.filter { !ids.contains($0.id) }).sorted { $0.start > $1.start }
        try commit(JSONEncoder().encode(prefs), rides: prefs.rides)
        // Opening now would read the old format again. The next opening finishes the move first.
        guard !unfinished else { throw CocoaError(.fileWriteUnknown) }
        copies.adoptUndated(in: defaults)
        if moved.damaged || replaced { recoveryNeeded = true }
    }

    /// History and settings that must change together: moving a board, an import and the first version's format.
    private struct Step: Codable {
        let settings, rides: Data
    }
    private var stepURL: URL { ridesURL.appendingPathExtension("next") }
    /// A step is saved in its file but not in place yet. The next save replaces that file with everything in memory,
    /// and a launch before then finishes it.
    private(set) var unfinished = false

    /// Both halves go into one file first. If Coastal is killed before both are in place, the next launch finishes from it.
    private func commit(_ settings: Data, rides: [Ride]) throws {
        let step = Step(settings: settings, rides: try JSONEncoder().encode(rides))
        try FileManager.default.createDirectory(at: ridesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try writeFile(encoder.encode(step), stepURL)
        do { try apply(step) }
        catch {
            if !unfinished, !mayHold(step.rides), (try? clearStep()) != nil {
                // Called off: everything on disk is still the old version. The next save writes the history again.
                historyPending = true
                savedRevision = nil
                throw error
            }
            // Its file can't be taken back without leaving half a change behind. It holds both halves, so this is saved.
            unfinished = true
            historyPending = false
            log.error("Step not in place yet, code \((error as NSError).code)")
        }
    }

    private func mayHold(_ rides: Data) -> Bool {
        do { return try Data(contentsOf: ridesURL) == rides }
        catch CocoaError.fileReadNoSuchFile { return false }
        catch { return true }
    }

    private func apply(_ step: Step) throws {
        try writeFile(step.rides, ridesURL)
        guard try Data(contentsOf: ridesURL) == step.rides else { throw CocoaError(.fileWriteUnknown) }
        defaults.set(step.settings, forKey: "garage")
        // The step's file may go only once the settings have left this process.
        defaults.synchronize()
        guard defaults.data(forKey: "garage") == step.settings else { throw CocoaError(.fileWriteUnknown) }
        historyPending = false
        unfinished = false
        do { try clearStep() }
        catch { log.error("Finished step not cleared, code \((error as NSError).code)") }
    }

    private func finishStep(_ copies: RecoveryCopies) throws {
        let data: Data
        do { data = try Data(contentsOf: stepURL) }
        catch CocoaError.fileReadNoSuchFile { return }
        let step: Step
        do { step = try PropertyListDecoder().decode(Step.self, from: data) }
        catch is DecodingError {
            try FileManager.default.moveItem(at: stepURL, to: copies.historyCopy)
            recoveryNeeded = true
            log.error("Unreadable step set aside")
            return
        }
        try apply(step)
        log.notice("Finished an interrupted change")
    }

    private func clearStep() throws {
        do { try FileManager.default.removeItem(at: stepURL) }
        catch CocoaError.fileNoSuchFile { return }
    }

    /// A checkpoint may have been restored while the file was locked. A completed ride on disk wins a tie.
    func retryHistory(in prefs: inout Preferences) {
        guard !settingsUnavailable, blocked, let stored = readHistory() else { return }
        blocked = false
        let ids = Set(stored.map(\.id))
        let pending = prefs.rides.filter { !ids.contains($0.id) }
        prefs.rides = pending + stored
        if pending.isEmpty && !historyPending { savedRevision = prefs.rideRevision }
    }

    private func readHistory(at now: Date = .now) -> [Ride]? {
        let backupURL = RecoveryCopies(history: ridesURL, now: now).historyCopy
        do {
            let data: Data
            do { data = try Data(contentsOf: ridesURL) }
            catch CocoaError.fileReadNoSuchFile { return [] }
            let history: History
            do {
                history = try JSONDecoder().decode(History.self, from: data)
            } catch is DecodingError {
                // The array itself is unreadable, so no individual entries can be recovered.
                try FileManager.default.moveItem(at: ridesURL, to: backupURL)
                recoveryNeeded = true
                log.error("Unreadable ride history set aside")
                return []
            }
            if history.damaged {
                // Keep the original intact until the recovered array has been written atomically.
                do {
                    try FileManager.default.copyItem(at: ridesURL, to: backupURL)
                } catch {
                    blocked = true
                    log.error("Could not back up the damaged history, code \((error as NSError).code)")
                    return history.rides
                }
                recoveryNeeded = true
                do { try writeHistory(history.rides) }
                catch { log.error("Recovered rides still need saving, code \((error as NSError).code)") }
                log.error("Damaged ride entries set aside")
            }
            return history.rides
        } catch {
            blocked = true
            log.error("Ride history unavailable, code \((error as NSError).code)")
            return nil
        }
    }

    private struct History: Decodable {
        var rides: [Ride] = []
        var damaged = false

        init(from decoder: Decoder) throws {
            let records = try SavedRecords<Ride>(from: decoder)
            var ids = Set<UUID>()
            rides = records.values.filter { $0.validSnapshot && ids.insert($0.id).inserted }
            damaged = records.damaged || rides.count != records.values.count
        }
    }

    private func writeHistory(_ rides: [Ride]) throws {
        historyPending = true
        try FileManager.default.createDirectory(at: ridesURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeFile(JSONEncoder().encode(rides), ridesURL)
        historyPending = false
    }

    func save(_ prefs: Preferences, requireHistory: Bool = false) throws {
        guard !settingsUnavailable, prefs.valid else { throw CocoaError(.fileWriteUnknown) }
        let settings = try JSONEncoder().encode(prefs)
        if unfinished || requireHistory && savedRevision != prefs.rideRevision {
            // A transfer, unlike a normal edit, cannot commit one side of a board/history change. Its file replaces an
            // earlier step's in one write, so an unfinished one is never dropped with only its history in place.
            guard !blocked, prefs.rides.allSatisfy(\.validSnapshot) else { throw CocoaError(.fileWriteUnknown) }
            try commit(settings, rides: prefs.rides)
            savedRevision = prefs.rideRevision
            return
        }
        // An earlier step's file must never be applied over newer changes.
        try clearStep()
        // Settings remain writable even if a ride must stay in its recovery checkpoint.
        defer { defaults.set(settings, forKey: "garage") }
        if savedRevision != prefs.rideRevision {
            guard !blocked, prefs.rides.allSatisfy(\.validSnapshot) else { throw CocoaError(.fileWriteUnknown) }
            try writeHistory(prefs.rides)
            savedRevision = prefs.rideRevision
        }
    }
}

extension Ride {
    var validSnapshot: Bool {
        startTicks <= ticks && setup.valid && (0...100).contains(initial)
            && (0...100).contains(remaining) && setup.factor.isFinite
    }
}

extension WheelSetup {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.saved(.name, default: "Wheels")
        mm = try c.decode(Int.self, forKey: .mm)
        teeth = try c.decode(Int.self, forKey: .teeth)
        color = try c.saved(.color, default: .charcoal)
    }
}

extension BoardProfile {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        peripheral = try c.decodeIfPresent(UUID.self, forKey: .peripheral)
        declinedMatches = try c.saved(.declinedMatches, default: [])
        restored = try c.saved(.restored, default: false) && peripheral == nil
        reported = try c.decodeIfPresent(BoardModel.self, forKey: .reported)
        fullChargeDismissed = try c.decodeIfPresent(Bool.self, forKey: .fullChargeDismissed)
        recallPack = try c.decodeIfPresent(String.self, forKey: .recallPack)
        override = try c.decodeIfPresent(BoardModel.self, forKey: .override)
        checked = try c.decodeIfPresent(Bool.self, forKey: .checked)
        name = try c.saved(.name, default: "")
        look = try c.saved(.look, default: .stock)
        underneath = try c.saved(.underneath, default: false)
        activeSetup = try c.decodeIfPresent(UUID.self, forKey: .activeSetup)
        reserve = try c.saved(.reserve, default: 15)
        tuning = try c.saved(.tuning, default: [:])
        startingRange = try c.saved(.startingRange, default: [:])
    }
}
