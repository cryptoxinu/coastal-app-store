import Foundation

/// The first version kept rides, wheels and calibration together in the "garage" settings, for whichever board was
/// shown. This reads that format once and gives it today's shape: a profile per board, a named setup for each pair of
/// fitted parts, and the rides for their own file.
struct FirstGarage {
    /// Each part is read on its own: one damaged setting must not take the rides with it.
    private struct Saved: Decodable {
        private enum CodingKeys: String, CodingKey {
            case board, boardOverride, dashboard, tuning, baselines, boardTuning, baselineModes, reserve, calibrationDismissed, rides, models
        }
        private enum LookKeys: String, CodingKey { case title, underneath }
        let board, boardOverride: BoardModel?
        let title: String?
        let underneath: Bool?
        let tuning, baselines: [String: Double]?
        let boardTuning: [String: [String: Double]]?
        let baselineModes: [String: Int]?
        let reserve: Int?
        let calibrationDismissed: Date?
        let rides: SavedRecords<Ride>?
        /// From `NamedWheels`: what each board said it was, even if its record can't vouch for it.
        let models: [String: Int]?
        let damaged: Bool

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            var damaged = false
            func part<Key, T: Decodable>(_ key: Key, in container: KeyedDecodingContainer<Key>?) -> T? {
                do { return try container?.decodeIfPresent(T.self, forKey: key) } catch {
                    damaged = true
                    return nil
                }
            }
            board = part(.board, in: c)
            boardOverride = part(.boardOverride, in: c)
            var look: KeyedDecodingContainer<LookKeys>?
            if c.contains(.dashboard) {
                do { look = try c.nestedContainer(keyedBy: LookKeys.self, forKey: .dashboard) } catch { damaged = true }
            }
            title = part(.title, in: look)
            underneath = part(.underneath, in: look)
            tuning = part(.tuning, in: c)
            baselines = part(.baselines, in: c)
            boardTuning = part(.boardTuning, in: c)
            baselineModes = part(.baselineModes, in: c)
            reserve = part(.reserve, in: c)
            calibrationDismissed = part(.calibrationDismissed, in: c)
            rides = part(.rides, in: c)
            models = part(.models, in: c)
            self.damaged = damaged
        }
    }

    private let original: [String: Any]

    /// Nil for today's format, which has a version and never holds rides.
    init?(_ data: Data) {
        guard let original = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              original["rides"] != nil, original["version"] == nil else { return nil }
        self.original = original
    }

    /// `NamedWheels` also names them, because its version kept wheels of one size apart.
    private struct Fitted: Hashable {
        let parts: Parts
        let name: String?

        init?(_ value: Any?) {
            guard let value = value as? [String: Any], let mm = value["mm"] as? Int, let teeth = value["teeth"] as? Int else { return nil }
            parts = Parts(mm: mm, teeth: teeth)
            name = value["name"] as? String
        }

        /// "90mm-66T", then the name if there is one.
        init?(key: String) {
            let fields = key.split(separator: " ", maxSplits: 1)
            let sizes = (fields.first ?? "").split { !$0.isNumber }.compactMap { Int($0) }
            guard sizes.count == 2, fields[0] == "\(sizes[0])mm-\(sizes[1])T" else { return nil }
            parts = Parts(mm: sizes[0], teeth: sizes[1])
            name = fields.count == 2 ? String(fields[1]) : nil
        }
    }

    /// `paired` is the board the settings were for. `damaged` means an entry couldn't be read.
    func converted(paired: UUID?) throws -> (prefs: Preferences, damaged: Bool) {
        let fitted = Fitted(original["parts"])
        let fittedName = (original["partsName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var setups: [Fitted: WheelSetup] = [:]
        func setup(_ wheels: Fitted) -> WheelSetup? {
            if let known = setups[wheels] { return known }
            let parts = wheels.parts
            let size = wheels == fitted && !fittedName.isEmpty ? String(fittedName.prefix(32)) : "\(parts.mm) mm · \(parts.teeth)T"
            let made = WheelSetup(name: wheels.name ?? size, mm: parts.mm, teeth: parts.teeth, color: .charcoal)
            guard made.valid else { return nil }
            setups[wheels] = made
            return made
        }
        // Parts used to be known by size, "90mm-66T". Stock keys haven't changed.
        func key(_ old: String) -> String? {
            if BoardModel.allCases.contains(where: { Setup(model: $0).key == old }) { return old }
            return Fitted(key: old).flatMap { setup($0) }?.id.uuidString
        }
        func keyed<T>(_ values: [String: T]) -> [String: T] {
            Dictionary(values.compactMap { old, value in key(old).map { ($0, value) } }) { first, _ in first }
        }
        // Every saved ride, trip and odometer mark on fitted parts now names its setup.
        func named(_ value: Any) -> Any {
            if let list = value as? [Any] { return list.map { named($0) } }
            guard var item = value as? [String: Any] else { return value }
            for (field, inner) in item { item[field] = named(inner) }
            if item["model"] != nil, item["calibration"] is NSNumber, let wheels = Fitted(item["parts"]), let id = setup(wheels)?.id {
                item["id"] = id.uuidString
            }
            return item
        }

        var moved = original
        for (field, value) in original { moved[field] = named(value) }
        if let changes = original["calibrationHistory"] as? [[String: Any]] {
            // A change without a board is the shared one each board already has its own copy of.
            moved["calibrationHistory"] = changes.compactMap { change -> [String: Any]? in
                guard change["board"] is String, let old = change["key"] as? String, let current = key(old) else { return nil }
                var change = change
                change["key"] = current
                return change
            }
        }
        let data = try JSONSerialization.data(withJSONObject: moved)
        let old = try JSONDecoder().decode(Saved.self, from: data)
        var damaged = old.damaged
        var prefs = Preferences()
        do { prefs = try JSONDecoder().decode(Preferences.self, from: data) } catch { damaged = true }
        var ids = Set<UUID>()
        let rides = old.rides?.values ?? []
        prefs.rides = rides.filter { $0.validSnapshot && ids.insert($0.id).inserted }
        if prefs.recovered || old.rides?.damaged == true || !rides.allSatisfy(\.validSnapshot) { damaged = true }

        func profile(_ address: UUID?) -> BoardProfile {
            let shown = address == paired, record = address?.uuidString ?? ""
            var board = BoardProfile(id: UUID(), peripheral: address)
            board.reported = (prefs.controllerRecords[record]?.model ?? prefs.mileage?[record]?.model ?? old.models?[record]).flatMap(BoardModel.init(rawValue:))
            if shown {
                board.reported = old.board ?? board.reported
                board.override = old.boardOverride
                board.name = String((old.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
            }
            board.underneath = old.underneath ?? false
            board.activeSetup = fitted.flatMap { setup($0) }?.id
            board.reserve = min(50, max(0, old.reserve ?? 15))
            // Before each board had its own calibration, one was shared.
            let tuning = address == nil || old.boardTuning == nil ? old.tuning : old.boardTuning?[record]
            board.tuning = keyed(tuning ?? [:]).filter { (0.6...1.5).contains($0.value) }
            let modes = keyed(old.baselineModes ?? [:])
            for (key, miles) in keyed(old.baselines ?? [:]) where miles.isFinite {
                board.startingRange[key] = ChosenRange(
                    miles: min(Preferences.chosenMiles.upperBound, max(Preferences.chosenMiles.lowerBound, miles)),
                    mode: min(Preferences.chosenModes.upperBound, max(Preferences.chosenModes.lowerBound, modes[key] ?? 2)))
            }
            return board
        }
        var saved = Set<String>(prefs.controllerRecords.keys)
        if let models = old.models { saved.formUnion(models.keys) }
        if let mileage = prefs.mileage { saved.formUnion(mileage.keys) }
        if let calibration = prefs.calibration { saved.formUnion(calibration.chains.keys) }
        if let dismissals = prefs.calibrationDismissals { saved.formUnion(dismissals.keys) }
        if let tuning = old.boardTuning { saved.formUnion(tuning.keys) }
        var others = Set(saved.compactMap { UUID(uuidString: $0) })
        if let paired { others.remove(paired) }
        let remembered = others.sorted { $0.uuidString < $1.uuidString }.map { profile($0) }
        prefs.profiles = [profile(paired)] + remembered
        prefs.selected = prefs.profiles[0].id
        let bySize = setups.values.sorted { ($0.mm, $0.teeth, $0.name) < ($1.mm, $1.teeth, $1.name) }
        let current = fitted.flatMap { setup($0) }?.id
        prefs.setups = bySize.filter { $0.id == current } + bySize.filter { $0.id != current }
        if let date = old.calibrationDismissed {
            for address in prefs.profiles.compactMap(\.peripheral?.uuidString) where prefs.calibrationDismissals?[address] == nil {
                prefs.calibrationDismissals = (prefs.calibrationDismissals ?? [:]).merging([address: date]) { mine, _ in mine }
            }
        }
        guard prefs.valid else {
            // The rides still move, to the paired board with nothing else on it.
            var plain = Preferences()
            plain.rides = prefs.rides
            plain.profile = BoardProfile(id: plain.selected, peripheral: paired)
            return (plain, true)
        }
        return (prefs, damaged)
    }
}
