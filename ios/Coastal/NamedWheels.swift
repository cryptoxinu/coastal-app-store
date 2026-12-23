import Foundation

/// An early test version, before boards had models, knew a few wheels by name and saved that name with every ride.
/// This rewrites its settings in the first version's form, which `FirstGarage` then moves.
struct NamedWheels {
    private static let sizes = [
        "Boosted 105s": 105, "Orangatang Dad Bod": 105, "Orangatang Bee’s Knees": 90, "Orangatang Caguama": 85,
        stockWheels: 80, "Orangatang Kegel": 80
    ]
    private static let stockWheels = "Lunar • Stock"
    /// Wheels that version paired with a larger pulley until the rider said otherwise.
    private static let largePulley: Set = ["Boosted 105s", "Orangatang Dad Bod", "Orangatang Caguama"]

    private enum Fit {
        case stock, parts(mm: Int, teeth: Int, name: String)

        var value: [String: Any]? {
            guard case let .parts(mm, teeth, name) = self else { return nil }
            return ["mm": mm, "teeth": teeth, "name": name]
        }
        func key(on model: BoardModel) -> String {
            guard case let .parts(mm, teeth, name) = self else { return "stock-\(model.rawValue)" }
            return "\(mm)mm-\(teeth)T \(name)"
        }
    }

    private let saved: [String: Any]
    private let paired: String?
    private let setAside, unfinished: [String: Any]?
    /// That version fitted the same wheels to every board. They count as stock only if it knew one model, sold on them:
    /// otherwise a board could turn out to be one sold on other wheels.
    private let stock: Bool

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Nil for every later format: only this one names a wheel beside its rides. `setAside` is settings it couldn't open
    /// and kept, and `unfinished` the checkpoint of a ride it never got to save. Their rides join the others.
    init?(_ garage: Data, setAside: Data? = nil, unfinished: Data? = nil, paired: UUID?) {
        guard let saved = Self.object(garage), saved["wheel"] is String, saved["rides"] != nil, saved["version"] == nil else { return nil }
        self.saved = saved
        self.paired = paired?.uuidString
        self.setAside = setAside.flatMap(Self.object)
        self.unfinished = unfinished.flatMap { Self.checkpoint($0) == nil ? nil : Self.object($0) }
        let boards = ["controllerRecords", "mileage"].flatMap { (saved[$0] as? [String: Any] ?? [:]).values }
        let models = Set(boards.compactMap { Self.reported($0) })
        stock = models.count == 1 && models.first?.wheelMM == 80
    }

    /// Settings without rides that aren't today's hold nothing to open.
    static func unreadable(_ garage: Data) -> Bool {
        guard let saved = object(garage) else { return true }
        return saved["version"] == nil && !(saved["rides"] is [Any])
    }

    /// The ride in a checkpoint from that version, nil for a later one.
    static func checkpoint(_ data: Data) -> UUID? {
        guard let ride = object(data), (ride["setup"] as? [String: Any])?["wheel"] is String else { return nil }
        return (ride["id"] as? String).flatMap(UUID.init(uuidString:))
    }

    func firstGarage() throws -> Data {
        let shown = model(of: paired)
        var garage = saved.mapValues { renamed($0, on: shown) }
        let wheel = saved["wheel"] as? String ?? ""
        garage["parts"] = nil
        if let fitted = self.fit(wheel, teeth: pulley(for: wheel), custom: saved["customMM"] as? Int)?.value { garage["parts"] = fitted }
        if let tuning = saved["tuning"] as? [String: Any] { garage["tuning"] = rekeyed(tuning, on: shown) }
        if let modes = saved["baselineModes"] as? [String: Any] { garage["baselineModes"] = rekeyed(modes, on: shown) }
        if let ranges = saved["baselines"] as? [String: Any] { garage["baselines"] = rekeyed(chosen(ranges), on: shown) }
        if var boards = saved["boardTuning"] as? [String: Any] {
            for (board, tuning) in boards {
                if let tuning = tuning as? [String: Any] { boards[board] = rekeyed(tuning, on: model(of: board)) }
            }
            garage["boardTuning"] = boards
        }
        if let changes = saved["calibrationHistory"] as? [[String: Any]] {
            garage["calibrationHistory"] = changes.map { rekeyed(change: $0) }
        }
        if let records = saved["controllerRecords"] as? [String: Any] {
            garage["models"] = records.compactMapValues { ($0 as? [String: Any])?["model"] as? Int }
            // It left out what a controller didn't answer. Such a record vouches for nothing, so that board is read again.
            garage["controllerRecords"] = records.filter { _, value in
                let record = value as? [String: Any]
                return record?["motorVersionBytes"] is [Any] && record?["escVersionBytes"] is [Any]
            }
            if let paired, let model = Self.reported(records[paired]) { garage["board"] = model.rawValue }
        }
        garage["rides"] = rides(shown)
        return try JSONSerialization.data(withJSONObject: garage)
    }

    private func rides(_ shown: BoardModel) -> Any {
        guard var rides = saved["rides"] as? [Any] else { return saved["rides"] ?? [Any]() }
        // The first readable copy of a ride wins, so a finished one comes before its checkpoint and one with a field
        // missing, which would open with that field's default, comes last.
        rides += setAside?["rides"] as? [Any] ?? []
        if var unfinished {
            unfinished["interrupted"] = true
            rides.append(unfinished)
        }
        return (rides.filter(Self.complete) + rides.filter { !Self.complete($0) }).map { renamed($0, on: shown) }
    }

    private static func complete(_ ride: Any) -> Bool {
        let ride = ride as? [String: Any] ?? [:]
        return ["end", "source", "ticks", "remaining", "peak", "interrupted", "gpsReliable", "clean"].allSatisfy { ride[$0] != nil }
    }

    private static func reported(_ record: Any?) -> BoardModel? {
        ((record as? [String: Any])?["model"] as? Int).flatMap(BoardModel.init(rawValue:))
    }

    /// What that board reported, or the shown board when it kept nothing about it. The same wheels cover the same
    /// distance on every model, so the last resort never changes a ride's miles.
    private func model(of source: String?) -> BoardModel {
        let board = source.map { String($0.prefix { $0 != "/" }) }
        for address in [board, paired].compactMap({ $0 }) {
            for records in ["controllerRecords", "mileage"] {
                if let model = Self.reported((saved[records] as? [String: Any])?[address]) { return model }
            }
        }
        return .miniX
    }

    /// Nil for a wheel that version didn't know.
    private func fit(_ wheel: String, teeth: Int, custom: Int?) -> Fit? {
        // Each wheel kept its own calibration at a custom size, so the name keeps them apart.
        if let custom { return .parts(mm: custom, teeth: teeth, name: "\(wheel) \(custom) mm") }
        guard let mm = Self.sizes[wheel] else { return nil }
        return stock && wheel == Self.stockWheels && teeth == 56 ? .stock : .parts(mm: mm, teeth: teeth, name: wheel)
    }

    /// Rides, trip meters and learned trips each hold the wheels they were on, at different depths.
    private func renamed(_ value: Any, on model: BoardModel) -> Any {
        if let list = value as? [Any] { return list.map { renamed($0, on: model) } }
        guard let item = value as? [String: Any] else { return value }
        if let wheel = item["wheel"] as? String, let teeth = item["teeth"] as? Int, let calibration = item["calibration"] {
            guard let fit = self.fit(wheel, teeth: teeth, custom: item["customMM"] as? Int) else { return value }
            var setup: [String: Any] = ["model": model.rawValue, "calibration": calibration]
            if let parts = fit.value { setup["parts"] = parts }
            return setup
        }
        var own = model
        if let source = item["source"] as? String { own = self.model(of: source) }
        else if let reported = Self.reported(item) { own = reported }
        var moved = item.mapValues { renamed($0, on: own) }
        // A ride also shows the name its wheels had that day.
        if item["startTicks"] != nil, let name = ((moved["setup"] as? [String: Any])?["parts"] as? [String: Any])?["name"] {
            moved["setupName"] = name
        }
        return moved
    }

    /// Swift saves a dictionary with these keys as one list: wheel, teeth, wheel, teeth.
    private func pulley(for wheel: String) -> Int {
        let list = saved["pulleys"] as? [Any] ?? []
        for index in stride(from: 0, to: list.count - 1, by: 2) where list[index] as? String == wheel {
            if let teeth = list[index + 1] as? Int { return teeth }
        }
        return Self.largePulley.contains(wheel) ? 68 : 56
    }

    /// Wheels used to be keyed "Name-68", or "Name-68-97mm" with another size.
    private func rekeyed(_ values: [String: Any], on model: BoardModel) -> [String: Any] {
        var result: [String: Any] = [:]
        for (old, value) in values {
            var fields = old.split(separator: "-").map(String.init)
            var custom: Int?
            if let last = fields.last, last.hasSuffix("mm") {
                custom = Int(last.dropLast(2))
                fields.removeLast()
            }
            guard let teeth = fields.popLast().flatMap({ Int($0) }),
                  let fit = self.fit(fields.joined(separator: "-"), teeth: teeth, custom: custom) else { continue }
            result[fit.key(on: model)] = value
        }
        return result
    }

    private func rekeyed(change: [String: Any]) -> [String: Any] {
        guard let wheel = change["wheel"] as? String, let teeth = change["teeth"] as? Int,
              let fit = self.fit(wheel, teeth: teeth, custom: change["customMM"] as? Int) else { return change }
        var moved = change
        moved["key"] = fit.key(on: model(of: change["board"] as? String))
        return moved
    }

    /// Before a range was kept with its mode, the control's own default meant nobody had chosen one.
    private func chosen(_ ranges: [String: Any]) -> [String: Any] {
        let modes = saved["baselineModes"] as? [String: Any] ?? [:]
        return ranges.filter { key, miles in
            let untouched: Double = key.hasPrefix("Boosted 105s-") ? 7 : 8
            return modes[key] != nil || miles as? Double != untouched
        }
    }
}
