import CoreBluetooth
import Foundation

/// Discovery hints only. Neither mode nor accessory authorization uses advertising data.
struct BoardAdvertisement {
    enum Source: String {
        case vehicle = "Board service"
        case remembered = "Remembered board"
        case name = "Name match only"
    }

    static let vehicle = "7DC55A86-C61F-11E5-9912-BA0BE0483C18"
    static let handheld = "F4C4772C-0056-11E6-8D22-5E5517507C66"
    static let remoteServices: Set<String> = [
        handheld,
        "AFC05DA0-0CD4-11E6-A148-3E1D05DEFE78"
    ]
    static let serialService = "DA2B84F1-6279-48DE-BDC0-AFBEA0226079"

    enum Exclusion: String {
        case v1, rev, remote, ignore

        var message: String? {
            switch self {
            case .v1: "First-generation Boosted board. Coastal can’t read this one."
            case .rev: "Boosted Rev. Coastal works with Boosted skateboards only."
            case .remote, .ignore: nil
            }
        }
    }

    static func exclusion(name: String, services: Set<String>) -> Exclusion? {
        let words = name.lowercased().split { !$0.isLetter }
        let compact = words.joined()
        if !services.isDisjoint(with: remoteServices) || words.contains("remote") ||
            compact.hasPrefix("boostedremote") || compact.hasPrefix("boostedrmt") { return .remote }
        if compact.hasPrefix("boostedrev") { return .rev }
        if words.contains("rev") { return .ignore }
        // The serial service alone also appears on unrelated BlueRadios devices.
        if services.contains(serialService) { return name.lowercased().hasPrefix("boosted") ? .v1 : .ignore }
        return nil
    }

    static func exclusion(_ ad: [String: Any], fallback: String?) -> Exclusion? {
        let services = advertisedServices(ad)
        return exclusion(name: ad[CBAdvertisementDataLocalNameKey] as? String ?? fallback ?? "", services: services)
            ?? exclusion(name: fallback ?? "", services: [])
    }

    static func hints(_ bytes: [UInt8]) -> (pairing: Bool, version: String)? {
        // Core Bluetooth may join the eight-byte record and the seven-byte scan response.
        guard bytes.count == 8 || bytes.count == 15, bytes[1] == 0,
              [0, 2].contains(bytes[0]), (1...2).contains(bytes[4]),
              bytes[2] < 100, bytes[3] < 100 else { return nil }
        return (bytes[0] == 2, bytes[2...4].reversed().map(String.init).joined(separator: "."))
    }

    static func advertisedServices(_ advertisement: [String: Any]) -> Set<String> {
        let keys = [CBAdvertisementDataServiceUUIDsKey, CBAdvertisementDataOverflowServiceUUIDsKey]
        return Set(keys.flatMap { advertisement[$0] as? [CBUUID] ?? [] }.map(\.uuidString))
    }

    let name: String
    let source: Source
    let pairingHint: Bool?
    let versionHint: String?

    var detail: String {
        var items = [source.rawValue]
        if pairingHint == true { items.append("Pairing signal") }
        if let versionHint { items.append("Advertised v" + versionHint) }
        return items.joined(separator: " · ")
    }

    init?(advertisement: [String: Any], fallback: String?, remembered: Bool = false) {
        self.init(name: advertisement[CBAdvertisementDataLocalNameKey] as? String ?? fallback ?? "",
                  services: Self.advertisedServices(advertisement),
                  manufacturer: Array(advertisement[CBAdvertisementDataManufacturerDataKey] as? Data ?? Data()),
                  connectable: (advertisement[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue,
                  remembered: remembered)
    }

    init?(name: String, services: Set<String>, manufacturer: [UInt8] = [],
          connectable: Bool? = nil, remembered: Bool = false) {
        let words = name.lowercased().split { !$0.isLetter }
        let compact = words.joined()
        guard connectable != false, Self.exclusion(name: name, services: services) == nil else { return nil }
        if services.contains(Self.vehicle) { source = .vehicle }
        else if remembered { source = .remembered }
        else if words.first == "boosted" || compact.hasPrefix("boostedboard") { source = .name }
        else { return nil }

        self.name = name.isEmpty ? "Boosted board" : String(name.prefix(48))
        let hints = source == .vehicle ? Self.hints(manufacturer) : nil
        pairingHint = hints?.pairing
        versionHint = hints?.version
    }
}
