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
