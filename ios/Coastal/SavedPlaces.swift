import CoreLocation
import Foundation

/// A place the rider named: home, work or anything else they go to often.
struct SavedPlace: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case home, work, other }

    static let nameLimit = 40, addressLimit = 200

    let id: UUID
    let kind: Kind
    let name: String
    /// Nil for a point chosen on the map or from the rider's location, which has no address.
    let address: String?
    let spot: Spot

    init(id: UUID = UUID(), kind: Kind, name: String = "", address: String? = nil, spot: Spot) {
        self.id = id
        self.kind = kind
        self.name = Self.fixedName(kind) ?? String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.nameLimit))
        self.address = address.map { String($0.prefix(Self.addressLimit)) }
        self.spot = spot
    }

    static func fixedName(_ kind: Kind) -> String? {
        switch kind {
        case .home: "Home"
        case .work: "Work"
        case .other: nil
        }
    }

    var valid: Bool {
        !name.isEmpty && (Self.fixedName(kind) ?? name) == name && name.count <= Self.nameLimit && (address?.count ?? 0) <= Self.addressLimit
            && CLLocationCoordinate2DIsValid(spot.coordinate)
    }
    var place: PlanPlace { PlanPlace(name: name, spot: spot) }
    var detail: String { address ?? "Point on the map" }
}

extension [SavedPlace] {
    /// Home, then Work, then the rest in the order they were added. There is one Home and one Work.
    private var arranged: [SavedPlace] {
        [first { $0.kind == .home }, first { $0.kind == .work }].compactMap(\.self) + filter { $0.kind == .other }
    }

    /// Saves a new place or the changed one, in its old position.
    func saving(_ place: SavedPlace) -> [SavedPlace] {
        var next = self
        if let index = next.firstIndex(where: { $0.id == place.id }) { next[index] = place } else { next.append(place) }
        if place.kind != .other { next.removeAll { $0.kind == place.kind && $0.id != place.id } }
        return next.arranged
    }

    /// What an import would add. Places already here stay as they are, and so do Home and Work.
    func missing(from imported: [SavedPlace]) -> [SavedPlace] {
        var known = self
        return imported.filter { place in
            guard !known.contains(where: { $0.id == place.id || (place.kind != .other && $0.kind == place.kind) }) else { return false }
            known.append(place)
            return true
        }
    }

    func adding(_ imported: [SavedPlace]) -> [SavedPlace] { (self + missing(from: imported)).arranged }

    func matching(_ text: String) -> [SavedPlace] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        return filter { $0.name.localizedCaseInsensitiveContains(text) || $0.address?.localizedCaseInsensitiveContains(text) == true }
    }
}

/// Kept until the rider deletes them, so unlike recent places they aren't in a cache iOS may empty.
struct SavedPlaceStore {
    enum Problem: Error { case full, invalid }

    let file: URL
    static let local = SavedPlaceStore(file: URL.applicationSupportDirectory.appending(path: "Plan/places.json"))
    /// More than anyone needs, and few enough that every export can be imported again.
    static let limit = 200

    /// One damaged place never hides the others. Throws when the file can't be read, so a locked iPhone is never
    /// taken for an empty list.
    func read() throws -> [SavedPlace] {
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        do { return try JSONDecoder().decode(SavedRecords<SavedPlace>.self, from: data).values.filter(\.valid) }
        // Nothing in it can be read, so it mustn't stop the rider from saving places again.
        catch is DecodingError { return [] }
    }

    func save(_ places: [SavedPlace]) throws {
        guard places.count <= Self.limit else { throw Problem.full }
        guard places.allSatisfy(\.valid) else { throw Problem.invalid }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(places).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func clear() throws { try RiderData.remove(file) }
}
