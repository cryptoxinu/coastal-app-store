import CoreBluetooth
import Observation
import UIKit

/// A short-lived foreground scan. No board session, peripheral storage or connection requests.
@MainActor @Observable
final class RemoteScanner: NSObject {
    enum State: Equatable {
        case idle, scanning, pairing, ended, unavailable
    }

    private(set) var state = State.idle
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    /// The 15 second limit is still running.
    var waiting: Bool { timeout != nil }

    func start() {
        guard UIApplication.shared.applicationState == .active, central == nil else { return }
        timeout?.cancel()
        state = .scanning
        central = CBCentralManager(delegate: self, queue: .main)
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.stop(.ended)
        }
    }

    func stop(_ result: State = .idle) {
        timeout?.cancel()
        timeout = nil
        if central?.isScanning == true { central?.stopScan() }
        central = nil
        state = result
    }

    static func pairingSignal(services: Set<String>, manufacturer: [UInt8]) -> Bool {
        services.contains(BoardAdvertisement.handheld) && !services.contains(BoardAdvertisement.vehicle)
            && BoardAdvertisement.hints(manufacturer)?.pairing == true
    }
}

extension RemoteScanner: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ manager: CBCentralManager) {
        guard manager === central else { return }
        guard UIApplication.shared.applicationState == .active else { stop(); return }
        switch manager.state {
        case .poweredOn:
            manager.scanForPeripherals(withServices: [CBUUID(string: BoardAdvertisement.handheld)])
        case .unknown, .resetting: break
        default: stop(.unavailable)
        }
    }

    func centralManager(_ manager: CBCentralManager, didDiscover device: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard manager === central, UIApplication.shared.applicationState == .active,
              let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              Self.pairingSignal(services: BoardAdvertisement.advertisedServices(advertisementData),
                                 manufacturer: Array(data)) else { return }
        manager.stopScan()
        central = nil
        state = .pairing
    }
}
