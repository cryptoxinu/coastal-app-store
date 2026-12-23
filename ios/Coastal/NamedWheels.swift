import Foundation

/// An early test version, before boards had models, knew a few wheels by name and saved that name with every ride.
/// This rewrites its settings in the first version's form, which `FirstGarage` then moves.
struct NamedWheels {
    private static let sizes = [
        "Boosted 105s": 105, "Orangatang Dad Bod": 105, "Orangatang Bee’s Knees": 90, "Orangatang Caguama": 85,
        "Lunar • Stock": 80, "Orangatang Kegel": 80
    ]
    /// Wheels that version paired with a larger pulley until the rider said otherwise.
    private static let largePulley: Set = ["Boosted 105s", "Orangatang Dad Bod", "Orangatang Caguama"]

    private let saved: [String: Any]
    private let paired: String?
    /// The checkpoint of a ride that version never got to save.
    private let unfinished: [String: Any]?
    var unfinishedID: UUID? { (unfinished?["id"] as? String).flatMap(UUID.init(uuidString:)) }

    /// Nil for every later format: only this one names a wheel beside its rides.
    init?(_ garage: Data, unfinished: Data? = nil, paired: UUID?) {
        guard let saved = (try? JSONSerialization.jsonObject(with: garage)) as? [String: Any],
              saved["wheel"] is String, saved["rides"] != nil, saved["version"] == nil else { return nil }
        self.saved = saved
        self.paired = paired?.uuidString
        self.unfinished = unfinished.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }

    /// An unfinished ride joins the others as interrupted.
    func firstGarage() throws -> Data {
        let shown = model(of: paired)
        var garage = saved.mapValues { renamed($0, on: shown) }
        let wheel = saved["wheel"] as? String ?? ""
        if let mm = saved["customMM"] as? Int ?? Self.sizes[wheel],
           let fitted = parts(mm: mm, teeth: pulley(for: wheel), on: shown) {
            garage["parts"] = fitted
            if saved["customMM"] == nil { garage["partsName"] = wheel }
        }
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
        if let unfinished, unfinishedID != nil, var ride = renamed(unfinished, on: shown) as? [String: Any],
           var rides = garage["rides"] as? [Any],
           !rides.contains(where: { ($0 as? [String: Any])?["id"] as? String == ride["id"] as? String }) {
            ride["interrupted"] = true
            rides.insert(ride, at: 0)
            garage["rides"] = rides
        }
        return try JSONSerialization.data(withJSONObject: garage)
    }

    /// What that board reported, or the shown board when it kept nothing about it. The same wheels cover the same
    /// distance on every model, so the last resort never changes a ride's miles.
    private func model(of source: String?) -> BoardModel {
        let board = source.map { String($0.prefix { $0 != "/" }) }
        for address in [board, paired].compactMap({ $0 }) {
            for records in ["controllerRecords", "mileage"] {
                let record = (saved[records] as? [String: Any])?[address] as? [String: Any]
                if let model = (record?["model"] as? Int).flatMap(BoardModel.init(rawValue:)) { return model }
            }
        }
        return .miniX
    }

    /// Rides, trip meters and learned trips each hold the wheels they were on, at different depths.
    private func renamed(_ value: Any, on model: BoardModel) -> Any {
        if let list = value as? [Any] { return list.map { renamed($0, on: model) } }
        guard let item = value as? [String: Any] else { return value }
        if let wheel = item["wheel"] as? String, let teeth = item["teeth"] as? Int, let calibration = item["calibration"] {
            guard let mm = item["customMM"] as? Int ?? Self.sizes[wheel] else { return value }
            var setup: [String: Any] = ["model": model.rawValue, "calibration": calibration]
            if let fitted = parts(mm: mm, teeth: teeth, on: model) { setup["parts"] = fitted }
            return setup
        }
        var own = model
        if let source = item["source"] as? String { own = self.model(of: source) }
        else if let reported = (item["model"] as? Int).flatMap(BoardModel.init(rawValue:)) { own = reported }
        return item.mapValues { renamed($0, on: own) }
    }

    private func parts(mm: Int, teeth: Int, on model: BoardModel) -> [String: Int]? {
        mm == model.wheelMM && teeth == model.pulleyTeeth ? nil : ["mm": mm, "teeth": teeth]
    }

    private func key(mm: Int, teeth: Int, on model: BoardModel) -> String {
        parts(mm: mm, teeth: teeth, on: model) == nil ? "stock-\(model.rawValue)" : "\(mm)mm-\(teeth)T"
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
        for (old, value) in values.sorted(by: { $0.key < $1.key }) {
            var fields = old.split(separator: "-").map(String.init)
            var size: Int?
            if let last = fields.last, last.hasSuffix("mm") {
                size = Int(last.dropLast(2))
                fields.removeLast()
            }
            guard let teeth = fields.popLast().flatMap({ Int($0) }),
                  let mm = size ?? Self.sizes[fields.joined(separator: "-")] else { continue }
            // Two names can be one size. The wheels on the board now win.
            let current = key(mm: mm, teeth: teeth, on: model)
            if result[current] == nil || fields.first == saved["wheel"] as? String { result[current] = value }
        }
        return result
    }

    private func rekeyed(change: [String: Any]) -> [String: Any] {
        guard let wheel = change["wheel"] as? String, let teeth = change["teeth"] as? Int,
              let mm = change["customMM"] as? Int ?? Self.sizes[wheel] else { return change }
        var moved = change
        moved["key"] = key(mm: mm, teeth: teeth, on: model(of: change["board"] as? String))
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
