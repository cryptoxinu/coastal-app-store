import Foundation
import CoreLocation

/// A small local cache. Caches are excluded from device backups and may be purged by iOS.
struct RecentPlaces {
    let file: URL
    static let local = RecentPlaces(file: URL.cachesDirectory.appending(path: "Plan/recent.json"))

    func read() throws -> [PlanPlace] {
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        let places = try JSONDecoder().decode([PlanPlace].self, from: data)
        var seen: Set<Spot> = []
        return Array(places.filter {
            !$0.isHere && !$0.name.isEmpty && CLLocationCoordinate2DIsValid($0.spot.coordinate) && seen.insert($0.spot).inserted
        }.prefix(8))
    }

    func save(_ places: [PlanPlace]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(places).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func clear() throws {
        do { try FileManager.default.removeItem(at: file) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { return }
    }
}
