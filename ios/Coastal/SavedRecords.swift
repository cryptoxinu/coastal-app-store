import Foundation

/// Advance the container before decoding each record. A damaged element must not
/// hide its neighbors or leave the decoder stuck at the same index.
struct SavedRecords<Element: Decodable>: Decodable {
    var values: [Element] = []
    var damaged = false

    init(from decoder: Decoder) throws {
        var records = try decoder.unkeyedContainer()
        while !records.isAtEnd {
            let next = try records.superDecoder()
            do { values.append(try Element(from: next)) }
            catch is DecodingError { damaged = true }
        }
    }
}

extension KeyedDecodingContainer {
    func saved<T: Decodable>(_ key: Key, default fallback: @autoclosure () -> T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback()
    }

    func samples<T: Decodable>(_ key: Key, damaged: inout Bool) throws -> [T] {
        guard let records = try decodeIfPresent(SavedRecords<T>.self, forKey: key) else { return [] }
        if records.damaged { damaged = true }
        return records.values
    }
}

/// The timestamp belongs to the recovery copy, not the last ride in it. Copying
/// an old file preserves its modification date and could otherwise expire it today.
struct RecoveryCopies {
    private static let lifetime: TimeInterval = 30 * 86400
    private static let keyPrefix = "garageBackup-"
    let history: URL
    let now: Date

    private var suffix: String { "\(Int(now.timeIntervalSince1970))-\(UUID())" }
    var historyCopy: URL { history.appendingPathExtension("unreadable-" + suffix) }

    func keep(_ original: Data, in defaults: UserDefaults) {
        guard !defaults.dictionaryRepresentation().contains(where: {
            $0.key.hasPrefix(Self.keyPrefix) && $0.value as? Data == original
        }) else { return }
        defaults.set(original, forKey: Self.keyPrefix + suffix)
    }

    /// Copies an early test version kept without a date, so they'd never expire or go with deleted rides.
    static let undated = "garageBackup"

    func adoptUndated(in defaults: UserDefaults) {
        let recovered = "garageBackupRecovered", since = defaults.object(forKey: recovered + "At") as? Date
        for (key, date) in [(Self.undated, now), (recovered, since ?? now)] {
            guard let data = defaults.data(forKey: key) else { continue }
            RecoveryCopies(history: history, now: date).keep(data, in: defaults)
            defaults.removeObject(forKey: key)
        }
        defaults.removeObject(forKey: recovered + "At")
    }

    private func expired(_ name: String) -> Bool {
        let fields = name.split(separator: "-", maxSplits: 1)
        guard fields.count == 2, let seconds = Int(fields[0]), UUID(uuidString: String(fields[1])) != nil else { return false }
        return now.timeIntervalSince1970 - Double(seconds) >= Self.lifetime
    }

    func prune(in defaults: UserDefaults) throws {
        // Undated legacy copies get a full recovery window from the first upgrade.
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(Self.keyPrefix) {
            let name = String(key.dropFirst(Self.keyPrefix.count))
            if UUID(uuidString: name) != nil {
                defaults.set(value, forKey: Self.keyPrefix + suffix)
                defaults.removeObject(forKey: key)
            } else if expired(name) {
                defaults.removeObject(forKey: key)
            }
        }
        let directory = history.deletingLastPathComponent()
        let prefix = history.lastPathComponent + ".unreadable-"
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) }
        catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile { return }
        for file in files where file.lastPathComponent.hasPrefix(prefix) {
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let name = String(file.lastPathComponent.dropFirst(prefix.count))
            if UUID(uuidString: name) != nil { try FileManager.default.moveItem(at: file, to: historyCopy) }
            else if expired(name) { try FileManager.default.removeItem(at: file) }
        }
    }
}
