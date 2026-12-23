import Foundation

/// Rides the rider deleted, remembered until nothing of theirs can come back: a copy kept before the history was
/// saved, files left by a kill during the deletion, or heart rate the Watch sends later. Only which ride, and when.
struct DeletedRides {
    static let key = "deletedRides"
    /// As long as heart rate from the Watch may still arrive.
    static let keptFor: TimeInterval = 2 * 86400

    struct Entry: Codable, Equatable {
        let id: UUID
        let start, end: Date
    }

    let defaults: UserDefaults

    var entries: [Entry] {
        defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// Before the deletion itself, so a kill at any point after this still finishes it.
    func add(_ ride: Ride) {
        store(entries.filter { $0.id != ride.id } + [Entry(id: ride.id, start: ride.start, end: ride.end)])
    }

    func remove(_ id: UUID) { store(entries.filter { $0.id != id }) }

    private func store(_ entries: [Entry]) {
        if entries.isEmpty { defaults.removeObject(forKey: Self.key) }
        else if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.key) }
        defaults.synchronize()
    }
}
