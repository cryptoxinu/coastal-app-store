import CoreBluetooth
import CoreLocation
import Observation
import OSLog
import UIKit

enum Link: Equatable {
    case offline, scanning, connecting, live, demo
}

struct Nearby: Identifiable {
    let id: UUID
    let match: BoardAdvertisement
    var name: String { match.name }
    let rssi: Int?
    var systemConnected = false
}

/// Rain, snow or ice near a ride's start, for Board to show.
struct RideWeatherNote: Equatable, Sendable {
    let text: String
    let symbol: String
}

/// What the start check found: the temperature the ride keeps, and a note when the weather needs one.
struct RideStartWeather: Equatable, Sendable {
    var celsius: Double?
    var note: RideWeatherNote?
}

/// Board's note for the ride it was found for.
struct StartNote: Equatable, Sendable {
    let ride: UUID
    let note: RideWeatherNote
}

/// Where a ride's weather comes from. Coastal's is `StartWeather.Source`: Core Location's cached fix and the shared
/// forecast. It never starts location services or asks for permission. Each call answers once, possibly later.
@MainActor protocol RideWeatherSource {
    /// The weather where the rider is as a ride starts. `fetch` allows one forecast request. `fix` is the ride's own
    /// GPS fix; nil uses Core Location's cached one.
    func start(at now: Date, fetch: Bool, from fix: CLLocation?, found: @escaping @MainActor (RideStartWeather?) -> Void)
    /// The temperature during `start...end` from a forecast already fetched. Never fetches. `here` needs a recent
    /// fix near that forecast, so a trip planned in another city says nothing.
    func temperature(from start: Date, to end: Date, at now: Date, here: Bool, found: @escaping @MainActor (Double?) -> Void)
}

extension RideWeatherSource {
    /// The start lookup at Core Location's cached fix.
    func start(at now: Date, fetch: Bool, found: @escaping @MainActor (RideStartWeather?) -> Void) {
        start(at: now, fetch: fetch, from: nil, found: found)
    }
}

/// One more start lookup from the ride's own GPS (Release 20 M5). Core Location's cached fix is often missing or
/// older than 15 minutes when a ride starts, though ride GPS finds a precise one seconds later. When the start
/// lookup gives no temperature, the ride's first fix within 2 minutes of the start and 100 m accuracy is used once.
struct StartFixRetry {
    static let window: TimeInterval = 120
    static let worstAccuracy: CLLocationAccuracy = 100
    let ride: UUID
    let start: Date
    /// The start lookup hasn't answered yet. A fix that arrives meanwhile waits for it.
    var waiting = true
    var fix: CLLocation?

    /// The first fix good enough to say where the ride started.
    func usable(_ fixes: [CLLocation]) -> CLLocation? {
        fixes.first { fix in
            (0...Self.worstAccuracy).contains(fix.horizontalAccuracy) && fix.timestamp >= start
                && fix.timestamp.timeIntervalSince(start) <= Self.window
        }
    }
}

/// Owns the one board link. `ensureConnection()` is the only way to the saved board, and
/// `closeLink()` the only way off it. Neither ever writes a setting or changes the rider's preference.
@MainActor @Observable
final class BoardSession: NSObject {
    // MARK: Link state

    private(set) var phase = LinkPhase.idle {
        didSet { syncClock() }
    }
    private var waitingSince: Date?
    private(set) var longWait = false
    var state: Link { phase.link }
    var stage: ConnectionStage { phase.stage }
    private(set) var hold = ReconnectHold.none
    private(set) var failure: LinkFailure?
    /// The technical reason for the last failure. Shown only in Advanced and the shared report.
    private(set) var failureDetail: String?
    private(set) var linkID = UUID()
    private(set) var savedID: UUID? {
        didSet {
            guard savedID != oldValue else { return }
            boardCheckLater = false
            if garageOpened { GarageStore.scope(&prefs, to: savedID) }
        }
    }
    /// A field that still hasn't arrived after Coastal tried again on its own.
    private(set) var missingReading: Field?
    private(set) var firstConnection = false
    var discoveryComplete: Bool {
        state == .live && discoveryPending.isEmpty && !identityDiscoveryFailed && !refreshingServices
    }
    /// The rider tapped Unlock. True until the next link is verified or fails.
    private(set) var unlocking = false
    /// Two lost pairings in a row usually mean iOS still holds the old one.
    private(set) var forgetDeviceFirst = false
    private(set) var refreshingServices = false
    private(set) var lastReading: LastReading?

    private var linkBoard: UUID?
    private var linkRecord: ControllerRecord?
    private var identityConfirmed = false
    private var identityDeadline: Date?
    private var identityRetried = false
    private var relinkUsed = false
    private var asked = false
    private var autoConnectOff = false
    private(set) var pairingRemoved = false
    private var retryAt: Date?
    private var ladder = RetryLadder()
    private var evidence = PairingEvidence()
    private var pairingFailures = 0
    /// The board `pairingFailures` counts for. Another board's refusal starts its own count.
    private var pairingTarget: UUID?
    private var background = false {
        didSet { syncClock() }
    }
    private var inactive = false {
        didSet { syncClock() }
    }
    private var inactiveSince: Date?
    private var releaseAt: Date?

    // MARK: Readings

    private(set) var board = Snapshot()
    private(set) var chargeHistory = ChargeHistory()
    private(set) var discovered: Set<Field> = []
    private(set) var access: [Field: FieldAccess] = [:]
    private(set) var unsupportedBoards: [String] = []
    private var excludedDevices: Set<UUID> = []
    private(set) var nearby: [Nearby] = []
    private(set) var boardScan: BoardScan?
    private(set) var scanIssue: ScanIssue?
    var controlScreen = false
    /// The Beams sheet is open. Opening it reads each Beams setting once.
    var lightingScreen = false {
        didSet {
            guard lightingScreen != oldValue else { return }
            beamsSettingsRead = []
            readBeamsSettings()
        }
    }
    var inspecting = false {
        didSet { updateSubscriptions() }
    }

    // MARK: Commands and rides

    private var command: BoardCommand?
    var pending: Field? { command?.field }
    /// Counts settings the board confirmed, for a success haptic.
    private(set) var confirmations = 0
    // Earlier builds counted any Beams change. Only a confirmed power tap qualifies now.
    private var confirmedLights: Set<String> = []
    private(set) var active: Ride? {
        didSet { syncClock() }
    }
    /// Set while a recording has no usable link. The ride continues if the same board returns in time.
    private(set) var rideGap: Date?
    private(set) var rideRequest: Date? {
        didSet { syncClock() }
    }
    /// The board a waiting ride request is for. Choosing another board withdraws the request.
    @ObservationIgnored private var rideRequestBoard: UUID?
    /// The pending start came from the Watch, so only the Watch may withdraw it.
    private var watchStart = false
    /// When the Watch sent the start that is pending or recording, so a late withdrawal ends that ride and no other.
    @ObservationIgnored var watchStartSent: Date?
    /// When the last start taken back on the Watch was sent. Messages can arrive out of order, so that start may
    /// still come and must not begin a ride.
    @ObservationIgnored var withdrawnWatchStart: Date?
    /// The recording ride came from that Watch start.
    @ObservationIgnored private(set) var rideFromWatch = false
    /// The ride before it went on after a gap with no answer from the battery. If another battery answers later, the
    /// ride goes back to this.
    private var unconfirmedPack: Ride?
    /// One low odometer sample after a gap is dropped. A second one ends the ride.
    private var rideOdometerSuspect = false
    /// Why the last ride request ended without a ride, for the Watch that asked.
    @ObservationIgnored private var rideNotice: (text: String, at: Date)?
    private var reserveAlert = RideReserveAlert()
    private var rideRefresh = RideRefresh()
    /// A finished ride is only in its recovery copy: the last save of the history failed.
    private(set) var archivePending = false
    private var missedReserve: Int?
    private var mileageCursor = MileageCursor()
    private var boundary: BoundaryRequest?

    /// A modal alert, only for lost data or a board change that wasn't confirmed. Everything routine goes in `notice`.
    var message: SessionAlert?
    var notice: String?
    /// The ride that just ended, for the card on Board. Partial rides carry the reason here.
    var finished: FinishedRide?
    /// The charge that crossed the rider's reserve during this ride, for the banner while riding.
    private(set) var reserveWarning: Int?
    var prefs = Preferences() {
        didSet { if state != .demo, garageOpened { save() } }
    }
    let gps: RideGPS
    let routes: RouteRecorder
    @ObservationIgnored var onWatchPacket: ((WatchPacket) -> Void)?
    /// Called with a board's record key when the rider forgets it, for what Plan learned about the board
    /// (`forgetsPlanLearning(in:)`). It lives in Plan's files, which RadioReplay doesn't build.
    @ObservationIgnored var onForget: ((String) -> Void)?
    /// Called with the old and new record keys when a board moves to a new controller, for the same learning.
    @ObservationIgnored var onTransfer: ((String, String) -> Void)?
    /// A backup's files are being written. No second import and no deletion may start meanwhile.
    var importing = false
    /// Looks up the weather when a ride starts and when a passive trip is saved. Nil looks up nothing.
    @ObservationIgnored var weather: (any RideWeatherSource)?
    /// The start check's note for the recording ride, for Board.
    private(set) var startNote: StartNote?
    /// The last temperature a forecast gave for where the rider is, so Board's range counts the cold as Plan's does.
    private var outside: (celsius: Double, at: Date)?
    @ObservationIgnored private var startFixRetry: StartFixRetry?

    // Background delegate callbacks may arrive without a SwiftUI render pass.
    private func publishReadings() {
        guard !demo else { return }
        onWatchPacket?(watchPacket(at: clock()))
    }
    private let garage: GarageStore
    private let defaults: UserDefaults
    private let logger = Logger(subsystem: "Coastal", category: "Session")
    /// One clock for every deadline and sample, so tests can move time without sleeping.
    @ObservationIgnored var clock: () -> Date = { .now }
    @ObservationIgnored private var manager: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var closing: ClosingLink?
    /// The board the rider picked from a scan. It takes priority over the saved one until it connects or fails.
    @ObservationIgnored private var chosen: CBPeripheral?
    @ObservationIgnored private var candidates: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var chars: [Field: CBCharacteristic] = [:]
    @ObservationIgnored private var reads = ReadSchedule()
    @ObservationIgnored private var speedRead = SpeedRead()
    @ObservationIgnored private var services = BoardServices()
    @ObservationIgnored private var switching = Set<Field>()
    /// Beams settings already read for this opening of the sheet. They are never polled.
    @ObservationIgnored private var beamsSettingsRead = Set<Field>()
    private var initialReads = InitialReads()
    @ObservationIgnored var passiveLink = PassiveLink()
    /// The last range model and what it was built from. Never observed: views read it while rendering.
    @ObservationIgnored var rangeCache: (inputs: RangeInputs, model: RangeModel)?
    /// How many times the range model was fitted, for tests.
    @ObservationIgnored var rangeFits = 0
    private var discoveryPending = Set<String>()
    private var identityDiscoveryFailed = false
    @ObservationIgnored private var scanWanted = false
    /// The rider left Coastal while choosing a board. Coming back looks again instead of picking the saved one.
    @ObservationIgnored private var choosing = false
    private var lookup = false
    @ObservationIgnored private var releaseTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var rideRequestTask: Task<Void, Never>?
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var tripKeepsRunning = false
    /// Tests drive `tick()` themselves.
    @ObservationIgnored var runsClock = true {
        didSet { syncClock() }
    }
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    /// Privacy always describes the rider’s garage, even while the demo is showing.
    var riderPreferences: Preferences { savedPrefs ?? prefs }
    /// The saved board comes from an earlier version, which never asked which model it is. Coastal doesn't connect
    /// on its own until the rider has seen it. A ride started from the Watch comes first.
    var needsBoardCheck: Bool {
        garageOpened && !demo && !boardCheckLater && state != .live && canSwitchBoard && savedID != nil && !boardSeen
    }

    private var boardSeen: Bool { prefs.profile.checked == true }
    private var boardCheckLater = false

    /// The rider wants to look around first. Nothing connects until they tap Connect, which shows the check again.
    func checkBoardLater() { boardCheckLater = true }

    func boardChecked() {
        prefs.profile.checked = true
        connect()
    }

    var riderDataUnavailable: Bool { !garageOpened || garage.blocked }
    func retireStorage() {
        garageOpened = false
        archivePending = false
        onWatchPacket = nil
        savedPrefs = nil
        prefs = Preferences()
    }

    @ObservationIgnored private var savedPrefs: Preferences?
    @ObservationIgnored private var garageOpened = false
    @ObservationIgnored private var demoTick = 0
    @ObservationIgnored private var persisted = Date.distantPast
    @ObservationIgnored private var disconnecting = false

    static let grace: TimeInterval = 30
    static let unlockWait: TimeInterval = 25
    private static let rideGapLimit: TimeInterval = 600
    private let restoresRides: Bool
    private var recovery: RideRecovery? { didSet { syncClock() } }
    @ObservationIgnored private var restoredPeripherals: [CBPeripheral]?
    private var recoveryLink = false
    private static let interruptionLimit: TimeInterval = 60
    private static let healthyAfter: TimeInterval = 30
    private static let settingsFields: [Field] = [.model, .modeCount, .firmware, .battery, .motorID, .motorFirmware]

    init(defaults: UserDefaults = .standard, gps: RideGPS = RideGPS(), routes: RouteRecorder = RouteRecorder(),
         restoresRides: Bool = false, ridesURL: URL? = nil,
         protectedDataAvailable: @escaping () -> Bool = { UIApplication.shared.isProtectedDataAvailable }) {
        self.restoresRides = restoresRides
        garage = GarageStore(defaults: defaults, ridesURL: ridesURL, protectedDataAvailable: protectedDataAvailable)
        self.defaults = defaults
        self.gps = gps
        self.routes = routes
        super.init()
        gps.isForeground = { [weak self] in self?.background == false }
        gps.onUpdate = { [weak self] in
            guard let self, self.active != nil else { return }
            let fixes = self.gps.takeFixes()
            self.noteStartFix(fixes)
            self.routes.ingest(fixes, board: self.board, setup: self.prefs.setup, at: self.clock())
            self.publishReadings()
        }
        openGarage()
    }

    var historyUnavailable: Bool { !demo && garage.blocked }

    private static let historyAlert = SessionAlert(title: "Ride history unavailable",
        text: "Unlock this iPhone, then reopen Coastal.")
    private static let recoveryAlert = SessionAlert(title: "Couldn’t open all saved data",
        text: "The original is kept for recovery.")

    private func openGarage() {
        let fallback = garage.settingsUnavailable ? prefs : nil
        garageOpened = false
        let loaded = garage.load(fallback: fallback)
        guard !garage.settingsUnavailable else {
            if !garage.waiting { message = Self.historyAlert }
            return
        }
        prefs = loaded
        savedID = defaults.string(forKey: "paired").flatMap(UUID.init(uuidString:))
        for flag in BoardFlag.allCases {
            if let old = defaults.string(forKey: flag.rawValue), let id = UUID(uuidString: old) {
                setFlag(flag, for: id, true)
            }
        }
        if let savedID { loadConnectionSettings(for: savedID) }
        confirmedLights = Set(defaults.stringArray(forKey: "confirmedBeamsPower") ?? []).intersection(prefs.controllerRecords.keys)
        lastReading = defaults.data(forKey: "lastReading")
            .flatMap { try? JSONDecoder().decode(LastReading.self, from: $0) }
            .flatMap { $0.board == savedID && (0...100).contains($0.battery) ? $0 : nil }
        if prefs.profile.peripheral != savedID { GarageStore.scope(&prefs, to: savedID) }
        if garage.blocked { message = Self.historyAlert }
        else if garage.recoveryNeeded { message = Self.recoveryAlert }
        else if message == Self.historyAlert { message = nil }
        garageOpened = true
        // A ride killed mid-recording left a journal of checkpoints. Its route and log are rebuilt before anything shows.
        routes.recoverInterrupted()
        finishDeletions()
        if let data = defaults.data(forKey: "inProgress") {
            do {
                let decoder = JSONDecoder()
                let ride = try decoder.decode(Ride.self, from: data)
                guard ride.validSnapshot else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                // It had ended. Only its place in the history was missing.
                if defaults.bool(forKey: Self.endedKey) { archive(ride); return }
                if restoresRides, !garage.blocked, !garage.recoveryNeeded, manager == nil, hold != .pairing,
                   CBCentralManager.authorization == .allowedAlways,
                   let savedID, let baseline, !prefs.rides.contains(where: { $0.id == ride.id }),
                   let candidate = RideRecovery(ride: ride, boardID: savedID, record: baseline,
                                                now: clock(), gapLimit: Self.rideGapLimit) {
                    // Only the app's cold launch waits for Core Bluetooth. An ordinary launch
                    // has no restored peripheral and archives at the first state callback.
                    background = UIApplication.shared.applicationState != .active
                    recovery = candidate
                    phase = .waiting(retryAt: nil)
                    if background { beginBackgroundTask() }
                    prepare()
                } else { archiveInterrupted(ride) }
            } catch {
                logger.error("Ride recovery failed: \(error.localizedDescription)")
                message = SessionAlert(title: "Last ride not restored", text: "Its saved copy couldn’t be read.")
            }
        }
    }

    /// Set with "inProgress" once that ride has ended.
    private static let endedKey = "inProgressEnded"

    var deletions: DeletedRides { DeletedRides(defaults: defaults) }

    /// Something of a deleted ride couldn't be removed at launch. Tried again when the rider comes back.
    @ObservationIgnored private var deletionUnfinished = false
    private static let deletionLeftAlert = SessionAlert(
        title: "Deleted ride data remains", text: "Some is still on this iPhone. Unlock it, then reopen Coastal.")

    /// Heart rate the Watch sent, once, while its file couldn't be written. Kept here until it can.
    @ObservationIgnored var heldHeartRate: [WatchHeartRate] = []

    /// Finishes what a kill interrupted, before the checkpoint could bring a deleted ride back.
    private func finishDeletions() {
        let entries = deletions.entries
        guard !entries.isEmpty else {
            deletionUnfinished = false
            return
        }
        // Even with the history locked: archived now, the ride would be merged back once it opens.
        if let data = defaults.data(forKey: "inProgress"), let checkpoint = try? JSONDecoder().decode(Ride.self, from: data),
           entries.contains(where: { $0.id == checkpoint.id }) {
            defaults.removeObject(forKey: "inProgress")
            defaults.removeObject(forKey: Self.endedKey)
        }
        guard !garage.blocked else { return }
        let forgotten = forgetWaitingHeartRate(store: routes.store)
        deletionUnfinished = !forgotten
        let saved = Set(prefs.rides.map(\.id))
        for ride in entries {
            // The deletion itself was never saved, or a backup brought the ride back.
            guard !saved.contains(ride.id) else { deletions.remove(ride.id); continue }
            guard routes.delete(ride.id) else { deletionUnfinished = true; continue }
            if forgotten, clock().timeIntervalSince(ride.end) >= DeletedRides.keptFor { deletions.remove(ride.id) }
        }
        if deletionUnfinished { message = Self.deletionLeftAlert }
        else if message == Self.deletionLeftAlert { message = nil }
    }

    private func archiveInterrupted(_ checkpoint: Ride) {
        var ride = checkpoint
        ride.interrupted = true
        archive(ride)
    }

    private func archive(_ ride: Ride) {
        if !prefs.rides.contains(where: { $0.id == ride.id }) { prefs.rides.insert(ride, at: 0) }
        archivePending = true
        save()
    }

    private func abandonRecovery() {
        guard let recovery else { return }
        self.recovery = nil
        chosen = nil
        endBackgroundTask()
        archiveInterrupted(recovery.ride)
    }

    // MARK: Who needs the link

    /// Each key used to hold just one identifier. Migrate even when that board isn't selected.
    private enum BoardFlag: String, CaseIterable {
        case autoConnectOff, pairingLost, pairingRemoved
        /// The saved board answered with another motor's ID, and the rider hasn't settled it yet.
        case motorSwapped
    }

    private func hasFlag(_ flag: BoardFlag, for id: UUID) -> Bool {
        defaults.stringArray(forKey: flag.rawValue)?.contains(id.uuidString) == true
    }

    private func setFlag(_ flag: BoardFlag, for id: UUID, _ enabled: Bool) {
        var ids = Set(defaults.stringArray(forKey: flag.rawValue) ?? [])
        if enabled { ids.insert(id.uuidString) } else { ids.remove(id.uuidString) }
        if ids.isEmpty { defaults.removeObject(forKey: flag.rawValue) }
        else { defaults.set(ids.sorted(), forKey: flag.rawValue) }
    }

    private func loadConnectionSettings(for id: UUID) {
        autoConnectOff = hasFlag(.autoConnectOff, for: id)
        pairingRemoved = hasFlag(.pairingRemoved, for: id)
        hold = hasFlag(.pairingLost, for: id) ? .pairing : (autoConnectOff ? .disconnected : .none)
        forgetDeviceFirst = pairingRemoved && pairingTarget == id && pairingFailures > 1
    }

    /// On by default once a board is saved. Closing a link never changes it.
    var autoConnect: Bool {
        get { savedID != nil && !autoConnectOff }
        set {
            guard !demo, let savedID else { return }
            autoConnectOff = !newValue
            setFlag(.autoConnectOff, for: savedID, autoConnectOff)
            if newValue {
                if hold == .disconnected { hold = .none }
                ensureConnection()
            } else {
                // A pending connect stays with iOS until cancelled. Live links and explicit requests stay.
                if state != .live, !asked, !rideNeedsLink, chosen == nil {
                    closeLink()
                    phase = .idle
                }
            }
        }
    }

    private var rideNeedsLink: Bool { active != nil || rideRequest != nil || recovery != nil }
    private var mayHoldLink: Bool { !background || rideNeedsLink }
    /// Reads wait while iOS covers the app, for example with its pairing sheet.
    private var mayRead: Bool { rideNeedsLink || (!inactive && !background) }

    var needsClock: Bool {
        if demo { return active != nil && !background }
        return rideNeedsLink || readingBack || (state != .offline && !background && !inactive)
    }

    /// A change was sent and only its read-back remains. Nothing more is ever written, so the read-back may finish
    /// while Control Center, Notification Center, a call banner or Siri covers Coastal. Never in the background.
    private var readingBack: Bool { command?.sent == true && !background }

    /// Scanning for the saved identifier because iOS no longer knows the board.
    var lookingUpSavedBoard: Bool { state == .scanning && lookup }

    /// iOS puts its pairing sheet over the app while the first protected read waits.
    var waitingForPairing: Bool {
        guard inactive, !background else { return false }
        switch phase {
        case .services, .fields: return true
        default: return false
        }
    }

    // MARK: The saved board

    private var wantsLink: Bool {
        guard garageOpened, !demo, mayHoldLink else { return false }
        if chosen != nil { return true }
        // A list on screen is the rider's to answer. Only a ride goes ahead of it.
        if !nearby.isEmpty, !rideNeedsLink { return false }
        return savedID != nil && hold == .none && (boardSeen && (autoConnect || asked) || rideNeedsLink)
    }

    /// A ride, or a request for one, that ends leaves no connection behind that nothing else wants.
    private func dropUnwantedLink() {
        if background { releaseLink(); return }
        guard !wantsLink else { return }
        if state == .connecting || lookingUpSavedBoard { closeLink() }
        ensureConnection()
    }

    /// Safe to call from anywhere. It only ever issues a connection request.
    func ensureConnection() {
        if recovery != nil && (chosen == nil || closing != nil) { return }
        switch phase {
        case .idle, .waiting: break
        default: return
        }
        guard wantsLink else {
            if phase != .idle { phase = .idle }
            return
        }
        guard let manager else {
            phase = .waiting(retryAt: nil)
            prepare()
            return
        }
        guard manager.state == .poweredOn else {
            scanIssue = ScanIssue(state: manager.state)
            phase = scanIssue == nil ? .waiting(retryAt: nil) : .idle
            return
        }
        let now = clock()
        var overdue = false
        if let closing {
            guard closing.finished(at: now) else {
                phase = .waiting(retryAt: closing.deadline)
                return
            }
            overdue = closing.device.state != .disconnected
            self.closing = nil
        }
        if let retryAt, retryAt > now {
            phase = .waiting(retryAt: retryAt)
            if background { retryInBackground(after: retryAt.timeIntervalSince(now)) }
            return
        }
        retryAt = nil
        if let chosen {
            connect(chosen, deadline: chosen.identifier == savedID && hold != .pairing ? nil : now + 25,
                    overdue: overdue)
        } else if let savedID, let device = savedPeripheral(savedID, from: manager) {
            // An Unlock reconnect shows a parked dashboard, so it can't wait forever.
            connect(device, deadline: unlocking ? now + Self.unlockWait : nil, overdue: overdue)
        } else if !background {
            // iOS no longer knows this board. Look for its identifier once.
            lookup = true
            startScan(manager)
        } else {
            phase = .waiting(retryAt: nil)
        }
    }

    private func savedPeripheral(_ id: UUID, from manager: CBCentralManager) -> CBPeripheral? {
        manager.retrievePeripherals(withIdentifiers: [id]).first { $0.identifier == id }
            ?? manager.retrieveConnectedPeripherals(withServices: [CBUUID(string: Field.vehicle)])
                .first { $0.identifier == id }
    }

    private func connect(_ device: CBPeripheral, deadline: Date?, overdue: Bool) {
        guard let manager else { return }
        if let excluded = BoardAdvertisement.exclusion(name: device.name ?? "", services: []) {
            phase = .idle
            chosen = nil
            failure = .unsupported
            abandonRecovery()
            unsupportedBoards = [excluded.message].compactMap { $0 }
            return
        }
        // A ride can go ahead of a list the rider was still looking at.
        if !nearby.isEmpty { endDiscovery() }
        recoveryLink = recovery != nil
        linkRecord = recoveryLink ? nil : prefs.controllerRecords[device.identifier.uuidString]
        linkBoard = device.identifier
        peripheral = device
        device.delegate = self
        waitingSince = clock()
        phase = .connecting(deadline: deadline)
        switch ConnectionStart(device.state, fromSystemList: true) {
        case .wait: break
        case .busy where !overdue:
            peripheral = nil
            closing = ClosingLink(device: device, deadline: clock() + 5)
            phase = .waiting(retryAt: closing?.deadline)
        default:
            // This request has no timeout. iOS completes it when the board appears.
            manager.connect(device)
        }
    }

    /// The app clock may be suspended mid-ride, so hold the process until the request is with iOS.
    private func retryInBackground(after delay: TimeInterval) {
        beginBackgroundTask()
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.retryNow()
        }
    }

    private func retryNow() {
        retryTask?.cancel()
        retryTask = nil
        guard background, rideNeedsLink else { return }
        retryAt = nil
        ensureConnection()
        if rideRequest == nil { endBackgroundTask() }
    }

    /// The rider's Connect, Reconnect or Try again.
    func connect() {
        guard !demo, savedID != nil, hold != .pairing, active == nil else { return }
        guard boardSeen || rideNeedsLink else {
            boardCheckLater = false
            return
        }
        // Connect means the saved board, so a list left from an earlier search goes.
        if phase == .idle, !nearby.isEmpty { endDiscovery() }
        hold = .none
        asked = true
        failure = nil
        retryAt = nil
        ladder.reset()
        ensureConnection()
    }

    /// A reported model and saved peripheral are enough to request readings. This never
    /// grants a controller record, a subscription or permission to change a setting.
    private var hasRideProfile: Bool {
        guard let savedID else { return false }
        return hasBaseline(for: savedID) || (prefs.profile.peripheral == savedID && prefs.profile.reported != nil)
    }

    /// Coastal can reach the selected board to record a ride, even from the background.
    var canConnectForRide: Bool {
        guard !demo, active == nil, rideRequest == nil, !archivePending, recovery == nil, hasRideProfile else { return false }
        return (hold == .none || hold == .disconnected) && scanIssue == nil
    }

    /// Request fresh ride readings from the saved board. Returns false if Coastal can’t try.
    @discardableResult
    func startRideWhenConnected() -> Bool {
        guard canConnectForRide, pending == nil, boundary == nil else { return false }
        let wait: TimeInterval = background ? 25 : 45
        rideRequest = clock() + wait
        rideRequestBoard = savedID
        rideNotice = nil
        if hold == .disconnected { hold = .none }
        releaseAt = nil
        releaseTask?.cancel()
        if background { beginBackgroundTask() }
        rideRequestTask?.cancel()
        rideRequestTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(wait)) } catch { return }
            self?.cancelRideRequest("Couldn’t reach your board. No ride started.", watch: "No ride. Board didn’t answer")
        }
        if state == .live {
            startRequestedRide(at: clock())
            poll(at: clock())
        } else {
            ensureConnection()
        }
        return true
    }

    /// A Watch start without a live link, or with one in the background. Read-only, and allowed in
    /// the background because a ride needs it. Returns nil when a ride already exists, or a
    /// visible live link can take the normal ride button path.
    func startRideFromWatch() -> WatchCommandReply? {
        guard !demo, active == nil else { return nil }
        if rideRequest != nil { return .connecting }
        if !background && chargingNow { return .refused("No ride. Board is charging") }
        // In the background the grace period may end first, and only a ride request keeps reading.
        guard state != .live || background else { return nil }
        guard startRideWhenConnected() else { return .refused(rideConnectionProblem) }
        // A start can end at once, for example on a charging board. The reply then says why, because
        // the Watch ignores a notice packet that arrives before the reply.
        guard active != nil || rideRequest != nil || boundary?.purpose == .start else {
            return .refused(watchRideNotice(at: clock()) ?? rideConnectionProblem)
        }
        watchStart = rideRequest != nil || boundary?.purpose == .start
        return .connecting
    }

    /// A visible live link starts through the ride boundary. Remember that the Watch asked.
    func watchRequestedBoundary() {
        watchStart = boundary?.purpose == .start
    }

    /// A start boundary ends without a ride. If the Watch asked for it, say why.
    private func dropStartBoundary(watch notice: String) {
        guard boundary?.purpose == .start else { return }
        boundary = nil
        if watchStart, rideRequest == nil {
            watchStart = false
            tellWatch(notice)
        }
    }

    /// One short line for the Watch.
    private var rideConnectionProblem: String {
        guard savedID != nil else { return "Pair your board on iPhone" }
        switch hold {
        case .pairing: return "Pair again on iPhone"
        case .changed: return "Review board on iPhone"
        case .none, .disconnected: break
        }
        if scanIssue == .off { return "Turn on iPhone Bluetooth" }
        if scanIssue == .permission { return "Allow Bluetooth on iPhone" }
        if !hasRideProfile { return "Connect once on iPhone" }
        return "Open Coastal on iPhone"
    }

    private func startRequestedRide(at now: Date) {
        if rideRequest != nil, savedID != rideRequestBoard { withdrawForOtherBoard(); return }
        guard rideRequest != nil, active == nil, boundary == nil, state == .live,
              let savedID, linkBoard == savedID, let model = board.model, mileageAllowed, !boardChanged,
              baseline != nil || prefs.profile.reported == model,
              board.fresh(.battery, at: now, seconds: 35), board.fresh(.charging, at: now, seconds: 25) else { return }
        if board.isCharging == true {
            cancelRideRequest("Unplug the charger. No ride started.", watch: "No ride. Board is charging")
            return
        }
        requestBoundary(.start)
    }

    private func withdrawForOtherBoard() {
        cancelRideRequest("You chose another board. No ride started.", watch: "No ride. Another board was chosen")
    }

    /// Withdraws a waiting ride request, tells the Watch why and lets a background link go.
    /// A start boundary already in flight is withdrawn too, so a late reply can't record.
    private func cancelRideRequest(_ reason: String?, watch: String) {
        guard rideRequest != nil else { return }
        if boundary?.purpose == .start { boundary = nil }
        endRideRequest()
        if let reason { notice = reason }
        tellWatch(watch)
        dropUnwantedLink()
    }

    /// The Watch only sees the iPhone through packets, so a failed start must send one.
    private func tellWatch(_ notice: String) {
        rideNotice = (notice, clock())
        publishReadings()
    }

    /// The rider ended the Watch workout before the iPhone ride began. Returns true if a
    /// pending start was withdrawn. A ride already recording ends through the normal finish.
    func cancelRideFromWatch(sent: Date? = nil) -> Bool {
        guard !demo, active == nil, watchStart, sent == nil || sent == watchStartSent,
              rideRequest != nil || boundary?.purpose == .start else { return false }
        if boundary?.purpose == .start { boundary = nil }
        if rideRequest != nil { endRideRequest() }
        watchStart = false
        rideNotice = nil
        notice = "Ride cancelled on Apple Watch."
        publishReadings()
        dropUnwantedLink()
        return true
    }

    /// Shown on the Watch for a minute after a failed start.
    func watchRideNotice(at now: Date) -> String? {
        guard let rideNotice, now.timeIntervalSince(rideNotice.at) < 60 else { return nil }
        return rideNotice.text
    }

    private func endRideRequest() {
        rideRequest = nil
        rideRequestBoard = nil
        if boundary?.purpose != .start { watchStart = false }
        rideRequestTask?.cancel()
        rideRequestTask = nil
        if active != nil || !background { endBackgroundTask() }
    }

    // MARK: App lifecycle

    func retryRideStorage() {
        guard !demo else { return }
        if garage.settingsUnavailable {
            openGarage()
        } else if garage.blocked {
            garage.retryHistory(in: &prefs)
            guard !garage.blocked else { return }
            finishDeletions()
            if message == Self.historyAlert { message = nil }
            if garage.recoveryNeeded { message = Self.recoveryAlert }
        } else {
            if archivePending || garage.historyPending { save() }
            if deletionUnfinished { finishDeletions() }
        }
    }

    func becameActive() {
        retryRideStorage()
        let now = clock()
        let returning = background
        let away = inactiveSince.map { now.timeIntervalSince($0) } ?? 0
        let expired = releaseAt.map { now >= $0 } ?? false
        inactive = false
        background = false
        inactiveSince = nil
        releaseAt = nil
        releaseTask?.cancel()
        releaseTask = nil
        retryTask?.cancel()
        retryTask = nil
        endBackgroundTask()
        guard !demo else { return }
        relinkUsed = false
        // Disconnect lasts until the rider taps Connect or opens Coastal again.
        if returning, hold == .disconnected { hold = .none }
        if expired, active == nil, peripheral != nil { closeLink() }
        // Pause response deadlines only. Never move a sample or command timestamp.
        let pause = min(Self.interruptionLimit, max(0, away))
        if pause > 0 {
            phase = phase.postponed(by: pause)
            identityDeadline = identityDeadline.map { $0 + pause }
            reads.postpone(by: pause, now: now)
        }
        board.expireTelemetry(at: now, parked: active == nil)
        switch phase {
        case .services: discoverIfReady()
        case .fields, .live:
            if let peripheral, peripheral.state == .connected {
                requestInitialReadings(peripheral)
                evaluateLink(at: now)
            }
        default: break
        }
        showMissedReserve()
        // Core Location starts only in the foreground. A ride begun in the background gets GPS now.
        if let active, prefs.useGPS { gps.resume(rideStart: active.start) }
        updateSubscriptions()
        // The old list is stale, so a rider who was choosing gets a new one.
        let wasChoosing = choosing
        choosing = false
        if wasChoosing, peripheral == nil, !rideNeedsLink { scan() } else { ensureConnection() }
    }

    func resignedActive() {
        guard !inactive else { return }
        // The last packet while the readings still count as live.
        if !background, state == .live {
            rememberReading()
            publishReadings()
        }
        inactive = true
        guard !demo else { return }
        inactiveSince = clock()
        commitPassive()
        // A tap not yet sent stops with "No change sent". A sent one keeps its read-back (see `readingBack`).
        if let command, !command.sent { stopCommand() }
        if boundary?.purpose == .restartTrip { boundary = nil }
        if rideRequest == nil { dropStartBoundary(watch: "No ride. Keep Coastal open to start") }
        guard state == .live, active == nil, rideRequest == nil else { return }
        // Controls need a new speed reading after any absence.
        board.ingest(.speed, [], at: clock())
        speedRead = SpeedRead()
        if reads.finish(.speed), let speed = chars[.speed] {
            services.retire(.speed, characteristic: speed, at: clock())
            initialReads.received(.speed)
        }
    }

    func enteredBackground(at now: Date? = nil) {
        guard !background else { return }
        let now = now ?? clock()
        rememberReading()
        resignedActive()
        // A read-back can't finish in the background: the change is unconfirmed, as before build 20.
        if command != nil { stopCommand() }
        background = true
        // Unlock happens on a later visible link. The dashboard must not wait for it in the background.
        unlocking = false
        guard !demo else { return }
        updateSubscriptions()
        if rideNeedsLink {
            checkpoint()
            publishReadings()
            // Start the background read chain now, in case no read is in flight.
            if active != nil { pollInBackground(at: now) }
            // The app clock stops soon, so a retry it was waiting for needs time of its own.
            if case .waiting(let retry?) = phase { retryInBackground(after: max(0, retry.timeIntervalSince(now))) }
            return
        }
        asked = false
        choosing = !lookup && (scanWanted || !nearby.isEmpty)
        scanWanted = false
        guard state == .live else {
            // A pending request would reconnect a parked board behind the rider's back.
            chosen = nil
            closeLink()
            return
        }
        releaseAt = now + Self.grace
        beginBackgroundTask()
        releaseTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(Self.grace)) } catch { return }
            self?.releaseLink()
        }
    }

    /// Let go of a parked board in the background. No request, read or timer stays behind.
    func releaseLink() {
        guard background, !rideNeedsLink, !demo else { return }
        releaseAt = nil
        releaseTask?.cancel()
        releaseTask = nil
        chosen = nil
        closeLink()
        if closing == nil { endBackgroundTask() }
    }

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Board link") { [weak self] in
            MainActor.assumeIsolated {
                if self?.recovery != nil { self?.closeLink() }
                self?.releaseLink()
                self?.retryNow()
                self?.endBackgroundTask()
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    private func rememberReading() {
        guard state == .live, !boardChanged, let id = linkBoard, id == savedID,
              let battery = board.byte(.battery), let date = board.dates[.battery] else { return }
        // The source only once a readable pack ID has settled, so a pending one never looks like another pack.
        let reading = LastReading(board: id, battery: battery, miles: board.stockMiles ?? lastMileage?.total, date: date,
                                  mode: board.selection, source: board.packIDSettled(access: access) ? source : nil,
                                  pack: board.estimatedPack, capacity: board.capacityCount)
        guard reading != lastReading else { return }
        lastReading = reading
        do { defaults.set(try JSONEncoder().encode(reading), forKey: "lastReading") }
        catch { logger.error("Could not save the last reading: \(error.localizedDescription)") }
    }

    // MARK: Trust

    var demo: Bool { state == .demo }
    var connected: Bool { state == .live || demo }
    var limited: Bool { state == .live && !board.hasLiveCharge(at: clock()) }
    var source: String { demo ? "demo" : (savedID?.uuidString ?? "unknown") + "/" + board.trainingPackID }
    /// The board this phone keeps records, rides and calibration under: the saved board, or the demo.
    var recordKey: String? { demo ? "demo" : savedID?.uuidString }
    /// The key Plan keeps this board's trip checks under. The demo has none.
    var checkBoard: String? { demo ? nil : savedID?.uuidString }
    /// This board's battery checks from finished planned trips, oldest first, as Plan reads them.
    var tripChecks: [TripCheck] { TripCheckStore.checks(for: checkBoard, in: defaults) }
    var identityReady: Bool {
        demo || (state == .live && !identityDiscoveryFailed && discoveryPending.isEmpty && board.identityReady(access: access))
    }
    var baseline: ControllerRecord? { recordKey.flatMap { prefs.controllerRecords[$0] } }
    func hasBaseline(for id: UUID) -> Bool { prefs.controllerRecords[id.uuidString] != nil }

    /// Recomputed from the current readings on every use, so a gap or a change locks at once.
    var trust: LinkTrust {
        guard !recoveryLink, state == .live, identityReady, board.hasLiveCharge(at: clock()), hold != .changed,
              let id = linkBoard, id == savedID, let baseline, baseline == ControllerRecord(board) else { return .inspection }
        return linkRecord == baseline ? .verified : .recorded
    }
    var recordMatches: Bool { demo || trust != .inspection }

    #if targetEnvironment(simulator)
    /// Only the simulator can supply fixtures. A device always uses the reviewed list.
    var simulatedControlTests: [BoardControlTest]?
    #endif

    private func tested(_ field: Field) -> Bool {
        guard Field.settable.contains(field), discovered.contains(field),
              board.model != nil, board.knownBeamsFirmware else { return false }
        #if DEBUG && COASTAL_BOARD_TEST
        return true
        #else
        #if targetEnvironment(simulator)
        let tests = simulatedControlTests ?? BoardControlTest.reviewed
        #else
        let tests = BoardControlTest.reviewed
        #endif
        return tests.contains { $0.covers(board, field: field) }
        #endif
    }

    var writable: Set<Field> {
        guard demo || trust.settingsAllowed else { return [] }
        if demo { return discovered.filter(\.beams) }
        // A Beams setting may offer only a write without response. Its read-back is then the proof.
        return Set(access.filter { field, flags in
            tested(field) && flags.readable && (field.beams || field == .mode) && (flags.acknowledgedWrite || field.beams && flags.unacknowledgedWrite)
        }.keys)
    }

    /// Battery data isn't part of the identity, so losing it never stops a recording.
    private var mileageAllowed: Bool {
        guard !demo, let baseline else { return true }
        return identityConfirmed && hold != .changed && !baseline.conflicts(with: board)
    }

    var canSaveBaseline: Bool {
        guard baseline == nil, active == nil, pending == nil, !awaitingMileage,
              (board.byte(.modeCount) ?? 0) >= 3 else { return false }
        return demo || (state == .live && !limited && identityReady && linkBoard == savedID && !inactive && !background)
    }

    /// The record is a comparison stored on this phone. It can't unlock the link it came from.
    func saveBaseline() {
        guard canSaveBaseline, let key = recordKey, let record = ControllerRecord(board) else { return }
        prefs.controllerRecords[key] = record
        identityConfirmed = true
    }

    var boardChanged: Bool { hold == .changed }

    var boardDifferences: [String] {
        guard let baseline, let record = ControllerRecord(board) else { return [] }
        return baseline.differences(from: record)
    }

    var canUseNewDetails: Bool {
        boardChanged && state == .live && identityReady && !limited && (board.byte(.modeCount) ?? 0) >= 3 &&
            active == nil && pending == nil && !awaitingMileage
    }

    /// The rider reviewed the differences. This link stays read-only, like any link that saves a record.
    func useNewDetails(on link: UUID) {
        guard link == linkID, canUseNewDetails, let key = recordKey, let record = ControllerRecord(board) else { return }
        forgetLightConfirmation(key)
        if let old = prefs.controllerRecords[key], old.differentMotor(from: record) {
            // Another controller has its own odometer. The trip can't carry on from the old one's.
            prefs.mileage?[key] = nil
            mileageCursor = MileageCursor()
        }
        prefs.controllerRecords[key] = record
        if let savedID { setFlag(.motorSwapped, for: savedID, false) }
        linkRecord = nil
        identityConfirmed = true
        hold = .none
        noteModel()
        updateSubscriptions()
    }

    /// Remembers the reported model for display and distance scaling. A ride keeps the setup it started with.
    private func noteModel() {
        guard state == .live, active == nil, let id = linkBoard, id == savedID,
              prefs.profile.peripheral == id, !boardChanged, baseline?.conflicts(with: board) != true,
              let model = board.model, prefs.profile.reported != model else { return }
        prefs.setModel(model, reported: true)
    }

    func removeBaseline() {
        guard let key = recordKey, active == nil, pending == nil else { return }
        // Without the old record, the next link can't tell that the controller is another one. The board may be off by now.
        let swapped = !demo && savedID.map { hasFlag(.motorSwapped, for: $0) } == true
        if !demo { disconnect() }
        forgetLightConfirmation(key)
        prefs.controllerRecords[key] = nil
        guard swapped, let savedID else { return }
        prefs.mileage?[key] = nil
        setFlag(.motorSwapped, for: savedID, false)
    }

    /// Kept on disk, so removing the board's details later still ends the old motor's distance.
    private func noteMotor(swapped: Bool) {
        guard !demo, let id = linkBoard, id == savedID, hasFlag(.motorSwapped, for: id) != swapped else { return }
        setFlag(.motorSwapped, for: id, swapped)
    }

    private func forgetLightConfirmation(_ key: String) {
        guard confirmedLights.remove(key) != nil else { return }
        defaults.set(Array(confirmedLights), forKey: "confirmedBeamsPower")
    }

    var canUnlock: Bool {
        trust == .recorded && active == nil && pending == nil && !awaitingMileage && !inactive && !background &&
            Field.settable.contains { tested($0) }
    }

    /// Once per board: end the link that saved the record and come back on one that can be checked against it.
    func unlockControls(on link: UUID) {
        guard link == linkID, canUnlock else { return }
        unlocking = true
        relink()
    }

    /// Miles left above the reserve in the current mode, from the same model the planner uses.
    var rangeEstimate: RangeEstimate? { rangeEstimate(for: board.selection) }

    /// Pass `model` when asking for several modes, so it's built once.
    func rangeEstimate(for mode: Int?, model: RangeModel? = nil) -> RangeEstimate? {
        guard connected, !boardChanged, prefs.shownModel != nil, let mode, board.modeValues.contains(mode), let charge = board.byte(.battery) else { return nil }
        return (model ?? rangeModel).range(mode: mode, charge: charge, reserve: prefs.reserve, celsius: outsideNow)
    }

    /// Recent clean rides in the current mode, oldest first, for the efficiency chart.
    var rangeTrend: [Ride] {
        guard let mode = board.selection else { return [] }
        return Ride.rangeTrend(prefs.rides, source: source, setup: prefs.setup, mode: mode)
    }

    @discardableResult
    private func save() -> Bool {
        do {
            try garage.save(prefs)
            rideArchived()
            return true
        } catch {
            logger.error("Ride storage failed: \(error.localizedDescription)")
            if garage.blocked {
                message = Self.historyAlert
            } else if archivePending || garage.historyPending {
                message = SessionAlert(title: "Ride not saved", text: "Reopen Coastal before the next ride.")
            } else {
                message = SessionAlert(title: "Changes not saved", text: "Check iPhone storage, then try again.")
            }
            return false
        }
    }

    /// The history on disk is up to date, so the finished ride's own copy can go. Left behind, it would bring back a
    /// ride the rider then deleted.
    private func rideArchived() {
        guard archivePending else { return }
        defaults.removeObject(forKey: "inProgress")
        defaults.removeObject(forKey: Self.endedKey)
        archivePending = false
        rideNotice = nil
    }

    var lastMileage: Mileage? { recordKey.flatMap { prefs.mileage?[$0] } }
    var currentMileage: Mileage? {
        guard connected, demo || (board.fresh(.odometer, at: clock(), seconds: Snapshot.odometerLimit(parked: active == nil)) &&
              mileageAllowed) else { return nil }
        return Mileage(board, previous: mileageCursor.latest ?? lastMileage)
    }
    var recordedMiles: Double {
        guard let key = recordKey else { return 0 }
        return prefs.rides.filter { $0.source == key || $0.source.hasPrefix(key + "/") }.reduce(0) { $0 + $1.miles }
    }
    /// Returns false when a sample looks wrong. One bad sample is dropped and read again.
    @discardableResult
    private func saveMileage(restart: Bool = false, force: Bool = false) -> Bool {
        guard var reading = currentMileage, let key = recordKey else { return true }
        if restart { reading.restartTrip(setup: prefs.setup) } else { reading.adopt(prefs.setup) }
        guard mileageCursor.accept(reading, saved: lastMileage) else {
            board.ingest(.odometer, [], at: clock())
            access[.odometer]?.invalid = true
            active?.clean = false
            reads.retryNow(.odometer)
            return false
        }
        if !restart, !force, let lastMileage, lastMileage.discontinuity == reading.discontinuity,
           lastMileage.originSetup == reading.originSetup, reading.date.timeIntervalSince(lastMileage.date) < 60 { return true }
        var stored = prefs.mileage ?? [:]
        stored[key] = reading
        prefs.mileage = stored
        return true
    }

    var chargingNow: Bool {
        state == .live && board.isCharging == true && board.fresh(.charging, at: clock(), seconds: 25)
    }

    var awaitingMileage: Bool { boundary != nil }
    func requestBoundary(_ purpose: MileageBoundary) {
        // A new start must not carry the reason an earlier one failed.
        if purpose == .start { rideNotice = nil }
        if purpose == .finish, active != nil, !connected {
            endRide(interrupted: true)
            finished?.note = "The board was disconnected."
            return
        }
        guard mileageAllowed || purpose == .finish else {
            notice = "Waiting for the board…"
            return
        }
        guard connected, boundary == nil, pending == nil, (purpose == .finish) == (active != nil) else { return }
        if demo { finishBoundary(purpose); return }
        if purpose == .start && chargingNow { failChargerCheck(); return }
        guard let peripheral, let c = chars[.odometer], c.properties.contains(.read),
              access[.odometer]?.timedOut != true, !services.isDraining(.odometer, c) else {
            if purpose == .finish {
                endRide(interrupted: true)
                finished?.note = "No final mileage reading."
            } else if rideRequest != nil {
                cancelRideRequest("No odometer reading. No ride started.", watch: "No ride. No mileage reading")
            } else {
                notice = "No odometer reading. Reconnect and try again."
                tellWatch("No ride. No mileage reading")
            }
            return
        }
        let waiting = reads.isPending(.odometer)
        boundary = BoundaryRequest(purpose: purpose, deadline: clock() + 6, waitingForEarlierRead: waiting,
                                   waitingForSilence: purpose == .finish && c.isNotifying)
        if boundary?.waitingForSilence == true { updateSubscriptions() }
        else if !waiting { read(.odometer, c, peripheral) }
    }

    private func finishBoundary(_ purpose: MileageBoundary) {
        boundary = nil
        saveMileage(restart: purpose == .restartTrip, force: true)
        switch purpose {
        case .start: beginRide()
        case .finish: endRide()
        case .restartTrip: break
        }
        updateSubscriptions()
    }

    private func failChargerCheck() {
        boundary = nil
        if chargingNow {
            rideNotStarted("Unplug to start a ride", watch: "No ride. Board is charging")
        } else {
            rideNotStarted("Couldn’t check the charger. Try again.", watch: "No ride. Check charger")
        }
        updateSubscriptions()
    }

    private func failBoundary() {
        if boundary?.chargerCheck != nil { failChargerCheck(); return }
        let purpose = boundary?.purpose
        boundary = nil
        switch purpose {
        case .finish:
            endRide(interrupted: true)
            finished?.note = "No final mileage reading."
        case .start where rideRequest != nil:
            cancelRideRequest("No odometer reading. No ride started.", watch: "No ride. No mileage reading")
        case .start:
            watchStart = false
            notice = "No odometer reading. Nothing changed."
            tellWatch("No ride. No mileage reading")
        default: notice = "No odometer reading. Nothing changed."
        }
        updateSubscriptions()
    }

    func beginRide() {
        guard demo || garageOpened else {
            message = Self.historyAlert
            return
        }
        guard demo || !archivePending else {
            message = SessionAlert(title: "Last ride not saved", text: "Check iPhone storage before the next ride.")
            rideNotStarted(nil, watch: "No ride. Check iPhone")
            return
        }
        let now = clock()
        guard connected, active == nil, pending == nil, demo || mileageAllowed, demo || (
            board.fresh(.battery, at: now, seconds: 35) && board.fresh(.charging, at: now, seconds: 25) &&
                board.fresh(.odometer, at: now, seconds: 10)
        ), var ride = Ride(board: board, source: source, setup: prefs.setup, at: now) else {
            if board.isCharging == true {
                rideNotStarted("Unplug to start a ride", watch: "No ride. Board is charging")
            } else {
                rideNotStarted("Readings not ready. Try again.", watch: "No ride. Readings not ready")
            }
            return
        }
        rideFromWatch = watchStart
        watchStart = false
        unconfirmedPack = nil
        ride.setupName = prefs.activeSetup?.name
        active = ride
        startNote = nil
        startFixRetry = !demo && prefs.useGPS ? StartFixRetry(ride: ride.id, start: ride.start) : nil
        checkStartWeather(ride.id, at: now)
        // After `active`, so a background start also hands back its background task.
        if rideRequest != nil { endRideRequest() }
        rideGap = nil
        rideOdometerSuspect = false
        rideRefresh = RideRefresh()
        reserveAlert = RideReserveAlert()
        reserveWarning = nil
        finished = nil
        // Apple: starting location updates in the background fails. A Watch start with the phone
        // locked records the board now and gets GPS when Coastal is next opened.
        if !demo && prefs.useGPS { gps.start(at: ride.start, foreground: !background) }
        if !demo { routes.begin(ride.id, at: ride.start, mapping: prefs.useGPS && prefs.keepRoutes) }
        checkpoint()
        checkReserve()
        updateSubscriptions()
        publishReadings()
    }

    /// Marks the recording ride as a skate leg of a planned trip, so Rides can group the legs.
    /// Only the saved ride changes. Nothing is sent to the board, and rides still start and end
    /// only through `requestBoundary`. A ride already tagged keeps its trip.
    func tagActiveRide(trip: UUID) {
        guard active != nil, active?.tripID == nil else { return }
        active?.tripID = trip
        checkpoint()
    }

    /// Every failed start reaches the Watch, which only learns through packets.
    private func rideNotStarted(_ reason: String?, watch: String) {
        if rideRequest != nil {
            cancelRideRequest(reason, watch: watch)
        } else {
            if let reason { notice = reason }
            watchStart = false
            tellWatch(watch)
        }
    }

    private func checkReserve() {
        guard !demo, state == .live, active != nil, prefs.reserveAlerts == true,
              let percent = reserveAlert.observe(charge: board.byte(.battery), reserve: prefs.reserve) else { return }
        reserveWarning = percent
        if !background && UIApplication.shared.applicationState == .active { return }
        Task {
            do { try await RideReserveAlert.notify(percent) }
            catch {
                logger.error("Reserve notification unavailable.")
                missedReserve = percent
                showMissedReserve()
            }
        }
    }

    private func showMissedReserve() {
        guard !background, let percent = missedReserve, !demo else { return }
        missedReserve = nil
        notice = "Battery reached \(percent)%. Notifications for Coastal are off."
    }

    private func checkpoint() {
        guard !demo, let active else { return }
        do {
            defaults.set(try JSONEncoder().encode(active), forKey: "inProgress")
            persisted = clock()
            routes.checkpoint(at: persisted)
        } catch {
            logger.error("Could not checkpoint ride: \(error.localizedDescription)")
            message = SessionAlert(title: "Ride not backed up", text: "Keep Coastal open or this ride may be lost.")
        }
    }

    /// A missing battery or charging value only keeps the ride out of range estimates.
    private func rideSample(_ ride: Ride) -> Snapshot {
        var sample = board
        if sample.byte(.battery) == nil { sample.ingest(.battery, [UInt8(clamping: ride.remaining)], at: clock()) }
        if sample.byte(.charging) == nil { sample.ingest(.charging, [0], at: clock()) }
        return sample
    }

    /// Every start path ends in `beginRide`: Board's button, the Watch, Plan and a background ride request. One
    /// lookup per ride. The demo never goes online. Plan may also give its planned temperature; the first one stays.
    private func checkStartWeather(_ ride: UUID, at now: Date, from fix: CLLocation? = nil) {
        weather?.start(at: now, fetch: !demo, from: fix) { [weak self] found in
            self?.startWeatherFound(found, ride: ride)
            if fix == nil { self?.startLookupAnswered(ride: ride) }
        }
    }

    /// After the start lookup: a ride still without a temperature uses its own first GPS fix, at once if it came already.
    private func startLookupAnswered(ride: UUID) {
        guard var retry = startFixRetry, retry.ride == ride, retry.waiting else { return }
        guard active?.id == ride, active?.celsius == nil else { startFixRetry = nil; return }
        guard let fix = retry.fix else {
            retry.waiting = false
            startFixRetry = retry
            return
        }
        startFixRetry = nil
        checkStartWeather(ride, at: clock(), from: fix)
    }

    /// Ride GPS fixes, for a start that found no temperature. Used once, then forgotten.
    private func noteStartFix(_ fixes: [CLLocation]) {
        guard var retry = startFixRetry, retry.fix == nil else { return }
        guard let active, active.id == retry.ride, active.celsius == nil,
              clock().timeIntervalSince(retry.start) <= StartFixRetry.window + 60 else { startFixRetry = nil; return }
        guard let fix = retry.usable(fixes) else { return }
        guard retry.waiting else {
            startFixRetry = nil
            checkStartWeather(retry.ride, at: clock(), from: fix)
            return
        }
        retry.fix = fix
        startFixRetry = retry
    }

    /// The temperature now, while the forecast it came from still says something about it.
    var outsideNow: Double? {
        outside.flatMap { (0...Self.outsideLasts).contains(clock().timeIntervalSince($0.at)) ? $0.celsius : nil }
    }
    static let outsideLasts: TimeInterval = 3600

    /// From a forecast Coastal already has for near here. It never causes a request.
    func checkOutside() {
        guard !demo else { return }
        let now = clock()
        weather?.temperature(from: now, to: now, at: now, here: true) { [weak self] celsius in
            if let celsius { self?.noteOutside(celsius) }
        }
    }

    private func noteOutside(_ celsius: Double) {
        guard !demo, Ride.temperatures.contains(celsius) else { return }
        outside = (celsius, clock())
    }

    /// Kept only while that ride is still the one recording.
    func startWeatherFound(_ found: RideStartWeather?, ride: UUID) {
        guard let found, active?.id == ride else { return }
        if let celsius = found.celsius { noteOutside(celsius) }
        if let celsius = found.celsius { noteTemperature(celsius, ride: ride) }
        if let note = found.note { startNote = StartNote(ride: ride, note: note) }
    }

    /// A passive trip gets the temperature of a forecast Coastal already has. It never causes a request.
    func checkTripWeather(_ trip: CalibrationTrip) {
        weather?.temperature(from: trip.start, to: trip.end, at: clock(), here: false) { [weak self] celsius in
            if let celsius { self?.noteTemperature(celsius, trip: trip) }
        }
    }

    /// Only the trip as it was saved, and only once.
    func noteTemperature(_ celsius: Double, trip: CalibrationTrip) {
        guard !demo, trip.celsius == nil, Ride.temperatures.contains(celsius), var store = prefs.calibration,
              let index = store.trips.firstIndex(of: trip) else { return }
        store.trips[index].celsius = celsius
        prefs.calibration = store
    }

    /// The weather the recording ride started in, from a forecast. Only the ride it was looked up for, and only once.
    func noteTemperature(_ celsius: Double, ride: UUID) {
        guard active?.id == ride, active?.celsius == nil, Ride.temperatures.contains(celsius) else { return }
        active?.celsius = celsius
        checkpoint()
    }

    /// `rejected` means the current readings failed a check, such as another pack, charging or a
    /// lower odometer. The ride then keeps its last accepted ticks, charge, peak and end.
    func endRide(interrupted: Bool = false, rejected: Bool = false) {
        guard var ride = active else { return }
        let now = clock()
        boundary = nil
        startFixRetry = nil
        if !demo && (!board.fresh(.battery, at: now, seconds: 35) || !board.fresh(.charging, at: now, seconds: 25) ||
                     !board.fresh(.odometer, at: now, seconds: 10) || source != ride.source) {
            ride.clean = false
        }
        if rejected && !demo {
            ride.interrupted = true
            ride.clean = false
        } else {
            ride.finish(demo ? board : rideSample(ride), at: now, interrupted: interrupted || rideGap != nil)
        }
        if !demo { keepFinished(ride) }
        finished = FinishedRide(id: ride.id, note: ride.interrupted && !interrupted ? "Incomplete final readings." : nil)
        if gps.tracking {
            // A distance that misses the ride's start would read as a wrong one.
            ride.gpsMiles = gps.hasFix && !gps.partial ? gps.miles : nil
            ride.gpsReliable = gps.coversRide(ending: now)
            gps.stop()
        }
        if let check = routes.finish(ride) { ride.gpsCheck = check }
        if !demo, routes.writeFailed { notice = "Route may be incomplete." }
        if !demo { keepFinished(ride) }
        unconfirmedPack = nil
        rideFromWatch = false
        prefs.rides.insert(ride, at: 0)
        active = nil
        // The Watch was told the ride is being saved, so it must also hear that it wasn't.
        if archivePending { rideNotice = (Self.notSavedNotice, clock()) }
        rideGap = nil
        if !disconnecting { publishReadings() }
        guard !demo, !disconnecting else { return }
        updateSubscriptions()
        dropUnwantedLink()
    }

    /// Before the route files and the history, so a crash or a full disk at any point after this keeps the ride.
    /// The flag goes first: a kill between the two then leaves the last checkpoint as a finished ride, never a
    /// finished ride that could resume.
    private func keepFinished(_ ride: Ride) {
        archivePending = true
        guard let data = try? JSONEncoder().encode(ride) else { return }
        defaults.set(true, forKey: Self.endedKey)
        defaults.set(data, forKey: "inProgress")
    }

    static let notSavedNotice = "Ride not saved yet. Check iPhone"

    /// A simulated board with stock parts. The demo has its own temporary profile.
    func preview(model: BoardModel = .miniX) {
        guard garageOpened, !demo, !connected else { return }
        closeLink()
        scanIssue = nil
        failure = nil
        savedPrefs = prefs
        phase = .demo
        // The Watch settings stay the rider's: Demo mustn't turn trip workouts back on.
        var preview = Preferences()
        preview.watchDashboard = prefs.watchDashboard
        preview.metric = prefs.metric
        preview.profile.reported = model
        prefs = preview
        board = .demo
        board.ingest(.model, [UInt8(model.rawValue)])
        board.ingest(.modeCount, [UInt8(model.modeCount)])
        board.ingest(.name, Array(model.shortName.utf8))
        discovered = Set(board.values.keys)
        demoTick = 0
        for day in [1, 3, 5] {
            let start = Date.now.addingTimeInterval(-Double(day * 86400))
            if var ride = Ride(board: board, source: source, setup: prefs.setup, at: start) {
                ride.end = start.addingTimeInterval(Double(1260 + day * 56))
                ride.ticks += UInt32(60000 + day * 4000)
                ride.remaining -= 36 + day * 2
                let log = DemoRoute.log(for: ride)
                ride.peak = (log.board.compactMap(\.stockMPH).max() ?? 0) * ride.setup.factor
                ride.gpsCheck = GPSCalibration.check(log, ride: ride)
                prefs.rides.append(ride)
            }
        }
    }

    // MARK: Finding a board

    func candidateHints(_ item: Nearby) -> [String] {
        var hints: [String] = []
        if prefs.profiles.contains(where: { $0.peripheral == item.id }) { hints.append("Saved") }
        if item.match.pairingHint == true { hints.append("Ready to pair") }
        return hints
    }

    func scan() {
        guard garageOpened, !demo, !background, !connected, active == nil else { return }
        cancelRideRequest(nil, watch: "No ride. iPhone is looking for boards")
        closeLink()
        chosen = nil
        if hold != .pairing { hold = .none }
        if let savedID { pairingRemoved = hasFlag(.pairingRemoved, for: savedID) }
        failure = nil
        scanWanted = true
        phase = .scanning(deadline: clock() + 45)
        prepare()
    }

    private func prepare() {
        if let manager { centralManagerDidUpdateState(manager) }
        else {
            let options = [CBCentralManagerOptionRestoreIdentifierKey: "Coastal.Ride"]
            manager = CBCentralManager(delegate: self, queue: .main, options: options)
        }
    }

    private func startScan(_ central: CBCentralManager) {
        let scan = BoardScan(start: clock())
        unsupportedBoards = []
        excludedDevices = []
        boardScan = scan
        phase = .scanning(deadline: scan.deadline)
        if !lookup {
            // Another app can hold the system link while a board stops advertising.
            // A system result is only a candidate. The rider must still select it.
            for device in central.retrieveConnectedPeripherals(withServices: [CBUUID(string: Field.vehicle)]) {
                guard let match = BoardAdvertisement(name: device.name ?? "", services: [Field.vehicle]) else { continue }
                addCandidate(device, match: match, rssi: nil, systemConnected: true)
            }
        }
        central.scanForPeripherals(withServices: nil)
    }

    private func scanEnded() {
        let found = !nearby.isEmpty
        let wasLookup = lookup
        if manager?.isScanning == true { manager?.stopScan() }
        scanWanted = false
        lookup = false
        boardScan = nil
        phase = .idle
        guard !found else { return }
        failure = .notFound
        // An empty scan never replaces the saved board. iOS keeps waiting for it.
        if !wasLookup { ensureConnection() }
    }

    /// The rider picked this board.
    func pair(_ id: UUID) {
        guard !demo, !background, !connected, active == nil, let selected = candidates[id], selected.identifier == id else {
            guard state == .scanning || state == .offline, !demo else { return }
            // The choice is gone. Clear the stale list so the failure shows.
            endDiscovery()
            phase = .idle
            failure = .notFound
            return
        }
        if rideRequest != nil, id != rideRequestBoard { withdrawForOtherBoard() }
        endDiscovery()
        phase = .idle
        failure = nil
        retryAt = nil
        ladder.reset()
        evidence.reset()
        asked = true
        chosen = selected
        ensureConnection()
    }

    func cancelConnection() {
        guard !demo, state == .scanning || state == .connecting || !nearby.isEmpty, active == nil else { return }
        if !lookup, state == .scanning || !nearby.isEmpty {
            endDiscovery()
            phase = .idle
            return
        }
        disconnect()
    }

    private func endDiscovery() {
        if manager?.isScanning == true { manager?.stopScan() }
        scanWanted = false
        lookup = false
        boardScan = nil
        unsupportedBoards = []
        excludedDevices = []
        nearby.removeAll()
        candidates.removeAll()
    }

    #if DEBUG && targetEnvironment(simulator)
    func simulateModelReply(_ model: BoardModel, id: UUID) {
        linkBoard = id
        phase = .fields(deadline: clock() + 20)
        board.ingest(.model, [UInt8(model.rawValue)])
        // Exercise the persistence guard even if a callback tries to remember the model too early.
        noteModel()
        evaluateLink(at: clock())
    }

    /// The app under test can open real Bluetooth on its own when the simulator is slow. A simulated board replaces it.
    private func leaveRadio() {
        precondition(peripheral == nil, "A real board is connected")
        manager?.delegate = nil
        manager = nil
        phase = .idle
    }

    /// `saved` uses a record from an earlier link, if there is one, exactly like a real connection.
    /// `silent` fields are offered by the controller but never answer.
    func simulateConnection(board: Snapshot, id: UUID, silent: Set<Field> = []) {
        leaveRadio()
        firstConnection = isNewBoard(id)
        savedID = id
        linkBoard = id
        linkRecord = prefs.controllerRecords[id.uuidString]
        self.board = board
        discovered = silent.union(board.values.keys)
        phase = .live(since: clock())
        evaluateLink(at: clock())
    }

    /// A saved, trusted board without a radio.
    func simulateSavedBoard(_ id: UUID, lostPairing: Bool = false) {
        leaveRadio()
        savedID = id
        prefs.controllerRecords[id.uuidString] = ControllerRecord(.demo)
        guard lostPairing else { return }
        linkBoard = id
        linkEnded(error: NSError(domain: CBErrorDomain, code: CBError.Code.peerRemovedPairingInformation.rawValue))
    }

    /// The saved board is out of range, so the request stays pending.
    func simulateLooking() {
        leaveRadio()
        if savedID == nil { savedID = UUID() }
        phase = .connecting(deadline: nil)
    }

    func simulateFoundBoard() {
        guard state == .offline, manager == nil,
              let match = BoardAdvertisement(name: "Demo board", services: [Field.vehicle]) else { return }
        nearby = [Nearby(id: UUID(), match: match, rssi: -60)]
    }
    #endif

    // MARK: Opening and closing a link

    private func beginDiscovery(_ device: CBPeripheral) {
        guard device === peripheral, device.state == .connected, case .connecting = phase else { return }
        guard mayHoldLink else { closeLink(); return }
        phase = .services(deadline: clock() + 20)
        discoverIfReady()
    }

    private func discoverIfReady() {
        guard case .services = phase, mayRead, let device = peripheral, device.state == .connected,
              manager?.state == .poweredOn, services.start() else { return }
        device.discoverServices(BoardServices.supported.map { CBUUID(string: $0) })
    }

    private func isNewBoard(_ id: UUID) -> Bool {
        !hasBaseline(for: id) && !prefs.profiles.contains { $0.peripheral == id && $0.reported != nil }
    }

    private func goLive(at now: Date, incomplete: Bool = false) {
        guard let id = linkBoard else { return }
        firstConnection = isNewBoard(id)
        waitingSince = nil
        longWait = false
        phase = .live(since: now)
        identityDeadline = incomplete ? now : now + 20
        refreshingServices = false
        nearby = []
        failure = nil
        failureDetail = nil
        chosen = nil
        asked = true
        pairingFailures = 0
        forgetDeviceFirst = false
        if hold == .pairing || hold == .changed && id != savedID { hold = .none }
        if savedID != id || hasFlag(.pairingLost, for: id) {
            notice = "Connected. Turn on the remote."
        }
        pairingRemoved = false
        setFlag(.pairingLost, for: id, false)
        setFlag(.pairingRemoved, for: id, false)
        if savedID != id {
            finished = nil
            savedID = id
            autoConnectOff = hasFlag(.autoConnectOff, for: id)
            lastReading = nil
        }
        defaults.set(id.uuidString, forKey: "paired")
    }

    private func checkRestoredRide(at now: Date) {
        guard let recovery, case .fields = phase else { return }
        guard now < recovery.deadline, linkBoard == recovery.boardID, savedID == linkBoard,
              baseline == recovery.record, !identityDiscoveryFailed, !recovery.record.conflicts(with: board),
              board.isCharging != true else { closeLink(); return }
        guard discoveryPending.isEmpty, board.identityReady(access: access),
              board.values[.packID] != nil, board.isCharging != nil, board.ticks != nil, board.byte(.battery) != nil else { return }
        guard let ride = recovery.resume(on: board, at: now), ride.ticks >= (lastMileage?.ticks ?? 0),
              routes.resume(ride, mapping: prefs.useGPS && prefs.keepRoutes) else { closeLink(); return }
        self.recovery = nil
        active = ride
        goLive(at: now)
        evaluateLink(at: now)
        saveMileage(force: true)
        checkpoint()
        if prefs.useGPS { gps.start(at: ride.start, foreground: !background) }
        publishReadings()
        if background { pollInBackground(at: now) }
        endBackgroundTask()
    }

    /// Runs after every reading. It decides what this link has proved so far.
    private func evaluateLink(at now: Date) {
        guard recovery == nil else { return }
        if case .fields = phase, board.canShowDashboard(at: now) { goLive(at: now) }
        guard state == .live else { return }
        // The ID alone settles this, whatever else has arrived.
        if let baseline, baseline.motorID != "—", board.values[.motorID] != nil {
            noteMotor(swapped: board.display(.motorID) != baseline.motorID)
        }
        if let baseline, baseline.conflicts(with: board) {
            hold = .changed
            identityConfirmed = false
            unlocking = false
            if command != nil { stopCommand() }
            if rideRequest != nil {
                cancelRideRequest("The board changed. No ride started.", watch: "No ride. Review board on iPhone")
                return
            }
        } else if identityReady, let baseline, baseline == ControllerRecord(board) {
            // A single corrupted reading can look like another board. A full match clears it.
            if hold == .changed { hold = .none }
            identityConfirmed = true
        } else if canSaveBaseline, (board.byte(.modeCount) ?? 0) >= 3 {
            saveBaseline()
        }
        noteModel()
        if trust == .verified { unlocking = false }
        updateSubscriptions()
    }

    private func clearLink() {
        firstConnection = false
        abandonRecovery()
        recoveryLink = false
        waitingSince = nil
        longWait = false
        linkBoard = nil
        linkRecord = nil
        services = BoardServices()
        refreshingServices = false
        peripheral?.delegate = nil
        peripheral = nil
        clearReadings()
        phase = .idle
        publishReadings()
    }

    private func clearReadings() {
        identityConfirmed = false
        identityDeadline = nil
        identityRetried = false
        missingReading = nil
        identityDiscoveryFailed = false
        discoveryPending = []
        initialReads = InitialReads()
        passiveLink = PassiveLink()
        speedRead = SpeedRead()
        reads = ReadSchedule()
        switching = []
        beamsSettingsRead = []
        mileageCursor = MileageCursor()
        boundary = nil
        command = nil
        linkID = UUID()
        board = Snapshot()
        chargeHistory = ChargeHistory()
        chars = [:]
        discovered = []
        access = [:]
    }

    /// Ends the link and nothing else. A recording waits for the same board to come back.
    private func closeLink() {
        guard !disconnecting, !demo else { return }
        disconnecting = true
        defer { disconnecting = false }
        rememberReading()
        saveMileage(force: true)
        commitPassive()
        if let command {
            if command.sent { message = Self.unconfirmed(command) }
            else { notice = "Disconnected. No change sent." }
        }
        if rideRequest == nil { dropStartBoundary(watch: "No ride. Board disconnected") }
        if active != nil {
            if boundary?.purpose == .finish {
                endRide(interrupted: true)
                finished?.note = "No final mileage reading."
            } else {
                active?.clean = false
                rideGap = rideGap ?? clock()
                rideRefresh = RideRefresh()
                checkpoint()
            }
        }
        endDiscovery()
        let device = peripheral
        clearLink()
        if let device, device.state != .disconnected, let manager, manager.state == .poweredOn {
            // Cancelling is asynchronous, and the callback may never come.
            closing = ClosingLink(device: device, deadline: clock() + 5)
            manager.cancelPeripheralConnection(device)
        }
    }

    /// Start over on a fresh link. Any tap made on the old one is gone.
    private func relink() {
        asked = true
        closeLink()
        ensureConnection()
    }

    /// A link or an attempt ended without the rider asking.
    private func linkEnded(_ reason: LinkFailure = .noReply, error: Error? = nil, detail: String? = nil) {
        let now = clock()
        let target = linkBoard
        let saved = target != nil && target == savedID
        let step = [detail ?? Self.name(phase), error.map { ($0 as NSError).domain + " \(($0 as NSError).code)" }]
        if case .live(let since) = phase, now.timeIntervalSince(since) > Self.healthyAfter {
            ladder.reset()
            evidence.reset()
        }
        let needsHelp = reason == .pairing || evidence.observe(error)
        closeLink()
        chosen = nil
        // Never leave a parked "checking" dashboard waiting on a link that ended.
        unlocking = false
        failureDetail = step.compactMap { $0 }.joined(separator: " · ")
        if reason == .unsupported {
            evidence.reset()
            failure = .unsupported
            forgetDeviceFirst = false
            if saved {
                if hold == .none { hold = .disconnected }
                cancelRideRequest(nil, watch: "No ride. Board not supported")
                if active != nil {
                    endRide(interrupted: true)
                    finished?.note = "Board not supported."
                }
            }
            return
        }
        if needsHelp {
            evidence.reset()
            pairingRemoved = error.flatMap(PairingIssue.init) == .removed
            if pairingTarget != target { pairingFailures = 0 }
            pairingTarget = target
            pairingFailures = pairingRemoved ? pairingFailures + 1 : 0
            forgetDeviceFirst = pairingFailures > 1
            failure = .pairing
            // In the background this also ends the task that held the process for the request.
            cancelRideRequest(nil, watch: "No ride. Pair again on iPhone")
            if let target, saved || prefs.profiles.contains(where: { $0.peripheral == target }) {
                setFlag(.pairingLost, for: target, true)
                setFlag(.pairingRemoved, for: target, pairingRemoved)
            }
            guard saved else { return }
            hold = .pairing
            if active != nil {
                endRide(interrupted: true)
                finished?.note = pairingRemoved ? "Pairing was lost." : "Couldn’t confirm the pairing."
            }
            return
        }
        guard saved, hold == .none else {
            failure = reason
            return
        }
        let delay = ladder.next()
        retryAt = delay > 0 ? now + delay : nil
        ensureConnection()
    }

    private static func name(_ phase: LinkPhase) -> String {
        switch phase {
        case .idle: "Offline"
        case .scanning: "Looking for boards"
        case .waiting, .connecting: "Connecting"
        case .services: "Checking services"
        case .fields: "Reading board details"
        case .live: "Reading board data"
        case .demo: "Demo"
        }
    }

    /// Restore and transfer save the history and the settings as one step before showing either.
    func installGarage(_ candidate: Preferences) throws {
        guard garageOpened, !demo, !garage.blocked, !archivePending, canSwitchBoard else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try keep(candidate)
    }

    private func keep(_ candidate: Preferences) throws {
        try garage.save(candidate, requireHistory: true)
        garageOpened = false
        prefs = candidate
        garageOpened = true
        rideArchived()
    }

    /// Shows a deletion only once it's on disk. Unlike a restore it may run beside a recording ride.
    func keepDeletion(_ candidate: Preferences, of ride: Ride) -> Bool {
        guard !historyUnavailable else { return false }
        guard !demo else { prefs = candidate; return true }
        deletions.add(ride)
        do {
            try keep(candidate)
            return true
        } catch {
            logger.error("Deletion not saved, code \((error as NSError).code)")
            deletions.remove(ride.id)
            return false
        }
    }

    @discardableResult
    func transferBoard(_ id: UUID, on link: UUID) -> Bool {
        guard link == linkID, canTransfer, let address = savedID, linkBoard == address,
              let previous = transferCandidates.first(where: { $0.id == id }) else { return false }
        var moved = prefs
        moved.moveHistory(from: previous, to: address)
        do { try installGarage(moved) }
        catch {
            logger.error("Board transfer failed, code \((error as NSError).code)")
            message = SessionAlert(title: "Board not moved", text: "Nothing changed. Try again.")
            return false
        }
        linkRecord = nil
        identityConfirmed = false
        forgetLightConfirmation(previous.historyKey)
        forgetLightConfirmation(address.uuidString)
        TripCheckStore.move(from: previous.historyKey, to: address.uuidString, in: defaults)
        onTransfer?(previous.historyKey, address.uuidString)
        updateSubscriptions()
        publishReadings()
        return true
    }

    var canSwitchBoard: Bool { active == nil && !awaitingMileage && pending == nil && rideRequest == nil && recovery == nil }

    /// Close the old link before displaying a different saved board. Connection still goes through ensureConnection.
    func selectBoard(_ id: UUID) {
        guard garageOpened, !demo, canSwitchBoard, id != savedID, prefs.profiles.contains(where: { $0.peripheral == id }) else { return }
        disconnect()
        lastReading = nil
        finished = nil
        defaults.removeObject(forKey: "lastReading")
        savedID = id
        defaults.set(id.uuidString, forKey: "paired")
        loadConnectionSettings(for: id)
        publishReadings()
        ensureConnection()
    }

    /// The rider's Disconnect, the end of the demo, or Forget board.
    func disconnect(forget: Bool = false) {
        guard garageOpened, !disconnecting else { return }
        if demo {
            if let photo = prefs.profile.look.photoID { BoardPhoto.remove(photo) }
            if let savedPrefs { prefs = savedPrefs; self.savedPrefs = nil }
            active = nil
            clearLink()
            retryRideStorage()
            ensureConnection()
            return
        }
        notice = nil
        endRide(interrupted: true)
        cancelRideRequest(nil, watch: "No ride. Disconnected on iPhone")
        chosen = nil
        closeLink()
        asked = false
        unlocking = false
        failure = nil
        failureDetail = nil
        retryAt = nil
        ladder.reset()
        evidence.reset()
        if savedID != nil, hold != .pairing { hold = .disconnected }
        if forget {
            if let key = savedID?.uuidString {
                if let savedID { for flag in BoardFlag.allCases { setFlag(flag, for: savedID, false) } }
                prefs.controllerRecords[key] = nil
                // Everything passive calibration learned from this board.
                prefs.calibration?.forget(board: key)
                prefs.calibrationDismissals?[key] = nil
                prefs.calibrationHistory?.removeAll { $0.board == key }
                prefs.mileage?[key] = nil
                let photo = prefs.profile.look.photoID
                let forgotten = prefs.selected
                prefs.profiles = prefs.profiles.filter { $0.peripheral != savedID }.map { profile in
                    var kept = profile
                    kept.declinedMatches.remove(forgotten)
                    return kept
                }
                if let photo { BoardPhoto.remove(photo) }
                // Board reads the band from these checks, so they go even where Plan isn't running.
                TripCheckStore.forget(key, in: defaults)
                onForget?(key)
                forgetLightConfirmation(key)
            }
            savedID = nil
            hold = .none
            lastReading = nil
            autoConnectOff = false
            pairingFailures = 0
            forgetDeviceFirst = false
            pairingRemoved = false
            for key in ["paired", "autoBoard", "lastReading"] { defaults.removeObject(forKey: key) }
            // The packet now reports no saved board, so the Watch drops the old board's readings.
            publishReadings()
        }
    }

    // MARK: Clock

    var clockRunning: Bool { clockTask != nil }

    /// The 1 Hz clock belongs to the session, not to a view: a process the Watch launched, or one
    /// whose scene iOS disconnected in the background, has no SwiftUI view to run it. It runs only
    /// while `needsClock` holds, so a parked app in the background keeps no timer.
    private func syncClock() {
        guard runsClock, needsClock else {
            clockTask?.cancel()
            clockTask = nil
            return
        }
        guard clockTask == nil else { return }
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard !Task.isCancelled else { return }
                guard let self, self.runsClock, self.needsClock else {
                    self?.clockTask = nil
                    return
                }
                self.tick()
            }
        }
    }

    func tick(at time: Date? = nil) {
        let now = time ?? clock()
        if let recovery, now >= recovery.deadline { closeLink(); return }
        if let waitingSince, now.timeIntervalSince(waitingSince) >= 20 { longWait = true }
        if demo {
            if let active {
                demoTick += 1
                let count = (board.ticks ?? 0) + 75
                board.ingest(.odometer, withUnsafeBytes(of: count.littleEndian) { Array($0) })
                board.ingest(.speed, [0x28, 0x0a])
                if demoTick % 24 == 0 { board.ingest(.battery, [UInt8(max(0, active.remaining - 1))]) }
                self.active?.observe(board, at: .now)
            } else { board.ingest(.speed, [0,0]) }
            return
        }
        if let rideGap, now.timeIntervalSince(rideGap) > Self.rideGapLimit {
            endRide(interrupted: true, rejected: true)
            finished?.note = "The board didn’t come back."
        }
        // The request task covers a suspended clock. This covers a clock that runs.
        if let rideRequest, rideRequest <= now {
            cancelRideRequest("Couldn’t reach your board. No ride started.", watch: "No ride. Board didn’t answer")
        }
        if let boundary, boundary.deadline <= now { failBoundary() }
        guard mayRead || readingBack else { return }
        if let command, command.deadline <= now {
            stopCommand(ControlRefusal(command.field, notice: "The board didn’t answer. Try again.", detail: "no reply within the deadline"))
            return
        }
        if case .beams(var transaction)? = command?.work, transaction.recheckDue(at: now) {
            transaction.recheck()
            command?.work = .beams(transaction)
            advanceLights(transaction)
        }
        guard mayRead else { return }
        switch phase {
        case .idle where rideNeedsLink: ensureConnection()
        case .waiting(let retryAt) where retryAt.map({ $0 <= now }) ?? true: ensureConnection()
        case .scanning(let deadline) where deadline <= now: scanEnded()
        case .connecting(let deadline?) where deadline <= now: linkEnded(.noReply)
        case .services(let deadline) where deadline <= now: linkEnded(.noReply)
        case .fields(let deadline) where deadline <= now:
            if recovery != nil { closeLink(); return }
            // The board answered, so show what it has instead of starting over.
            if board.model == nil { linkEnded(.noReply) } else { goLive(at: now, incomplete: true); evaluateLink(at: now) }
        default: break
        }
        guard case .live(let since) = phase else { return }
        board.expireTelemetry(at: now, parked: active == nil)
        stopCommandIfLocked(at: now)
        guard reconcileRide(at: now) else { return }
        updateSubscriptions()
        poll(at: now)
        readBeamsSettings()
        guard checkStalledReads(at: now) else { return }
        checkIdentity(at: now)
        if missingReading == nil, now.timeIntervalSince(since) > Self.healthyAfter {
            ladder.reset()
            evidence.reset()
            relinkUsed = false
        }
    }

    private func poll(at now: Date) {
        guard state == .live, mayRead, pending == nil, let peripheral, peripheral.state == .connected else { return }
        // A waiting ride request keeps battery and charging current, even in the background.
        let policy = PollPolicy(recording: rideNeedsLink, background: background,
                                lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, inspecting: inspecting,
                                controlScreen: controlScreen, lightingScreen: lightingScreen)
        for field in [Field.speed, .odometer, .battery, .charging, .mode, .modeCount, .lights, .power] {
            guard let c = chars[field], c.properties.contains(.read), reads.mayStart(field, at: now),
                  !services.isDraining(field, c), let period = policy.interval(field) else { continue }
            let due: Bool
            if field == .mode && !background {
                due = board.dates[field].map { now.timeIntervalSince($0) >= period || now < $0 } ?? true
            } else if access[field]?.subscribed == true {
                due = !board.fresh(field, at: now, seconds: policy.silentInterval(field) ?? period)
            } else if field == .speed {
                due = speedRead.pollDue(at: now, period: period)
            } else {
                due = !board.fresh(field, at: now, seconds: period)
            }
            if due { read(field, c, peripheral) }
        }
    }

    /// One read of each Beams setting per opening of the sheet, so it never shows an old value as current.
    /// Foreground and parked only: a ride can keep the link open in the background.
    private func readBeamsSettings() {
        guard lightingScreen, !background, active == nil, state == .live, mayRead, pending == nil,
              let peripheral, peripheral.state == .connected else { return }
        let now = clock()
        for field in [Field.brightness, .startup, .pattern] where !beamsSettingsRead.contains(field) {
            guard let c = chars[field], c.properties.contains(.read), !c.isNotifying,
                  reads.mayStart(field, at: now), !services.isDraining(field, c) else { continue }
            beamsSettingsRead.insert(field)
            read(field, c, peripheral)
        }
    }

    /// Returns false when the ride or the link ended.
    private func reconcileRide(at now: Date) -> Bool {
        guard active != nil, rideGap == nil else { return state == .live }
        switch rideRefresh.evaluate(ready: board.ticks != nil && mileageAllowed, at: now) {
        case .current, .waiting: return true
        case .refresh:
            active?.clean = false
            checkpoint()
            for field in [Field.odometer, .speed, .charging, .battery, .modeCount] where board.values[field] == nil {
                reads.retryNow(field)
            }
            return true
        case .interrupted:
            rideRefresh = RideRefresh()
            guard !relinkUsed else {
                rideGap = now
                return true
            }
            relinkUsed = true
            relink()
            return false
        }
    }

    /// A missing reply leaves its handle ambiguous, so a live value can only recover on a new link.
    /// Coastal does that once by itself. Returns false when the link was replaced.
    private func checkStalledReads(at now: Date) -> Bool {
        let stalled = reads.stalled(at: now)
        for field in stalled where access[field]?.timedOut != true {
            access[field]?.timedOut = true
            board.ingest(field, [], at: now)
        }
        guard let field = stalledReading(at: now, among: stalled) else { return true }
        if active != nil, field != .speed, field != .odometer { return true }
        if !relinkUsed {
            relinkUsed = true
            relink()
            return false
        }
        missingReading = field
        return true
    }

    private func stalledReading(at now: Date, among stalled: [Field]? = nil) -> Field? {
        (stalled ?? reads.stalled(at: now)).first { ($0.live || $0.beams || $0 == .modeCount) && $0 != .power }
            ?? services.stalledDrain(chars, at: now)
    }

    private func missingIdentity(at now: Date) -> Field? {
        Self.settingsFields.first { field in
            switch field {
            case .motorID, .motorFirmware: return board.values[field] == nil && access[field]?.readable == true
            case .battery: return !board.hasLiveCharge(at: now)
            default: return board.values[field] == nil
            }
        }
    }

    private func checkIdentity(at now: Date) {
        guard hold != .changed, let field = missingIdentity(at: now) else {
            if stalledReading(at: now) == nil { missingReading = nil }
            identityRetried = false
            identityDeadline = nil
            return
        }
        guard let deadline = identityDeadline else { identityDeadline = now + 20; return }
        guard now >= deadline else { return }
        if identityRetried {
            missingReading = field
        } else {
            identityRetried = true
            identityDeadline = now + 6
            readMissingIdentity(at: now)
        }
    }

    /// Identity values don't change on a link, so a late reply is as good as a new one.
    private func readMissingIdentity(at now: Date) {
        guard let peripheral, peripheral.state == .connected else { return }
        for field in Self.settingsFields + [.packID] where board.values[field] == nil && !field.live && field != .modeCount {
            guard let c = chars[field], c.properties.contains(.read) else { continue }
            reads.finish(field)
            access[field]?.timedOut = false
            read(field, c, peripheral)
        }
        for field in [Field.battery, .modeCount] { reads.retryNow(field) }
        poll(at: now)
    }

    func refreshReadings() {
        guard state == .live, active == nil, pending == nil, boundary == nil, !inactive, !background else { return }
        let now = clock()
        missingReading = nil
        // A characteristic discovery that never called back leaves nothing to re-read on this link.
        guard peripheral?.state == .connected, manager?.state == .poweredOn, !identityDiscoveryFailed,
              discoveryPending.isEmpty, stalledReading(at: now) == nil else { relink(); return }
        identityRetried = true
        identityDeadline = now + 6
        readMissingIdentity(at: now)
    }

    private func updateSubscriptions() {
        guard state == .live, let peripheral, peripheral.state == .connected else { return }
        let plan = SubscriptionPlan(trust: trust, recording: active != nil, background: background, inspecting: inspecting,
                                    lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        for (field, c) in chars where access[field]?.updates == true && !switching.contains(field) {
            var wanted = plan.wants(field, readable: c.properties.contains(.read)) && access[field]?.subscriptionFailed != true
            // A brief battery gap must not stop a ride's updates.
            if active != nil, identityConfirmed, c.isNotifying { wanted = true }
            // The final reading must be a reply, so odometer notifications stay off for the whole finish.
            if field == .odometer, boundary?.waitingForSilence == true || boundary?.purpose == .finish { wanted = false }
            guard c.isNotifying != wanted else { continue }
            switching.insert(field)
            peripheral.setNotifyValue(wanted, for: c)
        }
    }

    private func read(_ field: Field, _ c: CBCharacteristic, _ device: CBPeripheral) {
        let now = clock()
        reads.begin(field, at: now)
        if field == .speed { speedRead.begin(at: now) }
        device.readValue(for: c)
    }

    // MARK: Controls

    /// Why a control is locked, in the order a rider can act on it. Nil means ready.
    func controlLock(for field: Field, at time: Date) -> ControlLock? {
        if active != nil { return .riding }
        if awaitingMileage { return .checking }
        if demo { return nil }
        guard state == .live else { return unlocking ? .checking : .offline }
        if boardChanged { return .changed }
        if let count = board.byte(.modeCount), count < 3 { return .modes(count) }
        if let count = board.modeOutsideCount { return .modeOutside(count) }
        if board.values[.firmware] != nil, !board.knownBeamsFirmware { return .firmware(board.display(.firmware)) }
        if inactive || background { return .checking }
        if missingReading != nil { return .missing }
        if board.values[.firmware] != nil && !tested(field) { return .untested(field) }
        if field.beams && board.isCharging == true { return .charging }
        switch trust {
        case .inspection: return .checking
        case .recorded: return .unlock
        case .verified: break
        }
        guard writable.contains(field) else { return .unavailable }
        if board.isCharging == true { return .charging }
        if let speed = board.rawSpeed, speed != 0 { return .moving }
        if field == .mode {
            guard [3, 4, 6].contains(board.byte(.model)) else { return .unavailable }
            return modeFieldsAvailable && board.modeBlocker(baseline: baseline, at: time) == nil ? nil : .checking
        }
        guard board.values[.lights] == nil || board.byte(field) == nil || board.permits(field, [0]) else { return .unavailable }
        return canChangeLights(at: time) ? nil : .checking
    }

    var lightChecksAvailable: Bool { demo || (writable.contains(.lights) && ready([.speed, .charging, .lights])) }
    var modeFieldsAvailable: Bool { demo || (writable.contains(.mode) && ready(Field.allCases.filter(\.requiresModeRead))) }

    private func ready(_ fields: [Field]) -> Bool {
        fields.allSatisfy { chars[$0]?.properties.contains(.read) == true && chars[$0]?.isNotifying == false }
    }

    private func controlsAllowed(at time: Date) -> Bool {
        state == .live && trust.settingsAllowed && hold == .none && missingReading == nil &&
            !inactive && !background && !rideNeedsLink && !awaitingMileage
    }

    func canChangeLights(at time: Date) -> Bool {
        guard pending == nil else { return false }
        if demo { return active == nil && !awaitingMileage }
        return controlsAllowed(at: time) && lightChecksAvailable && board.canUseBeams(at: time) && board.permits(.lights, [0])
    }

    /// Only the power switch can remember a previous confirmation.
    var lightsNeedConfirmation: Bool { !demo && !(recordKey.map(confirmedLights.contains) ?? false) }

    func needsLightConfirmation(_ field: Field) -> Bool {
        !demo && (field != .lights || lightsNeedConfirmation)
    }

    /// One tap, one change. `link` is the link the rider was looking at.
    func change(_ field: Field, to value: Int, on link: UUID, confirmed: Bool = false) {
        if let refusal = beamsRefusal(field, to: value, on: link) { showRefusal(refusal); return }
        guard board.byte(field) != value, let byte = UInt8(exactly: value) else { return }
        notice = nil
        if demo { board.ingest(field, [byte]); confirmations += 1; return }
        guard tested(field), confirmed || !needsLightConfirmation(field) else { return }
        let now = clock()
        guard let transaction = BeamsTransaction(field, target: byte, board: board, baseline: baseline, at: now) else {
            showRefusal(ControlRefusal(field, notice: "No change sent. Try again.", detail: "transaction refused"))
            return
        }
        command = BoardCommand(work: .beams(transaction), link: link, deadline: now + 8,
                               draining: Set([Field.lights, field, .speed, .charging]).intersection(reads.pending))
        advanceCommand()
    }

    /// Why a Beams change can't start, checked in the same order as `change` and `BeamsTransaction`.
    /// Nil means the tap may go ahead. Each reason is the real one, never a generic "try again".
    func beamsRefusal(_ field: Field, to value: Int, on link: UUID) -> ControlRefusal? {
        func refuse(_ notice: String, _ detail: String) -> ControlRefusal { ControlRefusal(field, notice: notice, detail: detail) }
        guard field.beams, let target = UInt8(exactly: value) else { return refuse("\(field.label) can’t be set to that.", "target \(value)") }
        guard link == linkID else { return refuse("The board reconnected. Try again.", "tap from an earlier link") }
        if pending != nil { return refuse("Wait for the last change to finish.", "command pending") }
        let now = clock()
        if let lock = controlLock(for: field, at: now), ![.checking, .charging, .moving, .unavailable].contains(lock) {
            return refuse(lock.text.hasSuffix(".") ? lock.text : lock.text + ".", "locked: \(lock)")
        }
        if demo {
            return board.permits(field, [target]) ? nil : refuse(BeamsBlocker.unsupportedValue(field).notice, "target \(value)")
        }
        if active != nil || awaitingMileage { return refuse("Checking the board. Try again.", "ride or mileage check running") }
        // An unverified link has no writable fields at all. That says nothing about this board's properties.
        guard trust.settingsAllowed else { return refuse("Checking the board. Try again.", "link not verified") }
        if !writable.contains(field) {
            guard let flags = access[field] else { return refuse("\(field.label) isn’t on this board.", "not discovered") }
            guard flags.readable else { return refuse("\(field.label) can’t be read on this board.", "properties: \(flags.properties)") }
            return refuse("\(field.label) can’t be changed on this board.", "properties: \(flags.properties)")
        }
        guard manager?.state == .poweredOn, let peripheral, peripheral.state == .connected else { return refuse("Not connected.", "radio not ready") }
        // Pulling down Notification or Control Center makes Coastal inactive while the board stays connected.
        guard radioReady else { return refuse("No change sent. Try again.", "app not active") }
        // Every Beams change is checked against the power switch, so it needs one too.
        if field != .lights, !writable.contains(.lights) {
            return refuse("Beams can’t be changed on this board.", "lights properties: \(access[.lights]?.properties ?? "none")")
        }
        guard lightChecksAvailable, let c = chars[field], !c.isNotifying else {
            return refuse("Checking the board. Try again.", "a required reading isn’t readable on request")
        }
        if let blocker = board.beamsBlocker(field, target: target, at: now) {
            if case .unread(field) = blocker { requestBeamsRead(field) }
            return refuse(blocker.notice, blocker.detail)
        }
        guard canChangeLights(at: now) else { return refuse("Checking the board. Try again.", "controls not allowed yet") }
        return nil
    }

    /// The rider tapped a setting Coastal has no reading for. Read it once more, on request only.
    private func requestBeamsRead(_ field: Field) {
        beamsSettingsRead.remove(field)
        reads.retryNow(field)
        readBeamsSettings()
    }

    func showRefusal(_ refusal: ControlRefusal) {
        notice = refusal.notice
        failureDetail = refusal.detail
        logger.notice("No Beams change sent: \(refusal.detail, privacy: .public)")
    }

    /// Every mode change needs the rider's confirmation. `confirmed` is that answer.
    func selectMode(_ target: Int, on link: UUID, from original: Int, count: Int, confirmed: Bool) {
        guard confirmed, linkID == link, board.selection == original, board.modeNames.count == count,
              board.modeValues.contains(target), target != original, pending == nil,
              controlLock(for: .mode, at: clock()) == nil else {
            notice = "No change sent. Check the mode and try again."
            return
        }
        notice = nil
        if demo {
            board.ingest(.mode, [UInt8(target)])
            confirmations += 1
            return
        }
        let now = clock()
        guard tested(.mode), controlsAllowed(at: now), radioReady, let request = ModeRequest(board, target: target, baseline: baseline, at: now) else {
            notice = "No change sent. Check the mode and try again."
            return
        }
        command = BoardCommand(work: .mode(ModeTransaction(request)), link: link, deadline: now + 6,
                               draining: reads.pending.filter(\.requiresModeRead))
        advanceCommand()
    }

    private var radioReady: Bool { manager?.state == .poweredOn && UIApplication.shared.applicationState == .active }

    private static func unconfirmed(_ command: BoardCommand) -> SessionAlert {
        command.field == .mode ? SessionAlert(title: "Mode change unconfirmed", text: "Check the remote before riding.")
            : SessionAlert(title: "Beams change unconfirmed", text: "Check the lights before riding.")
    }

    /// A tap that hasn't been sent ends as soon as controls lock or one of its own readings lapses,
    /// even while earlier reads drain and even if a late reply would restore them. Both call sites
    /// expire telemetry first. A sent command already ends unconfirmed through `commandDevice()`.
    private func stopCommandIfLocked(at now: Date) {
        guard let command, !command.sent else { return }
        guard !controlsAllowed(at: now) || !command.stillReady(board, at: now) else { return }
        stopCommand()
    }

    /// Nothing sent: stay connected and say why. Something sent without proof: warn and start over on a new link.
    private func stopCommand(_ reason: ControlRefusal? = nil) {
        guard let command else { return }
        if command.sent { relink(); return }
        self.command = nil
        guard case .beams(let transaction) = command.work else {
            notice = "No change sent. Try again when the board is stopped."
            return
        }
        let field = transaction.field
        let changed = board.byte(field) != transaction.original
            ? ControlRefusal(field, notice: "\(field.label) changed during the check. Try again.", detail: "value changed before the write")
            : ControlRefusal(field, notice: "Beams changed during the check. Try again.", detail: "lights changed before the write")
        showRefusal(reason ?? beamsRefusal(field, to: Int(transaction.target), on: command.link) ?? changed)
    }

    /// The exact characteristic on the current link, with no reply or notification that could be mistaken for proof.
    private func commandHandle(_ field: Field, on device: CBPeripheral) -> CBCharacteristic? {
        guard let c = chars[field], c.service?.peripheral === device, c.service?.uuid.uuidString == field.service,
              c.uuid.uuidString == field.uuid, !c.isNotifying, c.properties.contains(.read),
              !reads.isPending(field) else { return nil }
        return c
    }

    private func advanceCommand() {
        guard let command, command.draining.isEmpty else { return }
        switch command.work {
        case .beams(let transaction): advanceLights(transaction)
        case .mode: advanceMode(.read(.modeCount))
        }
    }

    private func commandDevice() -> CBPeripheral? {
        let now = clock()
        guard let command, command.link == linkID, command.deadline > now,
              readingBack ? readBackAllowed : controlsAllowed(at: now) && radioReady,
              let peripheral, peripheral.state == .connected, peripheral.identifier == savedID else { return nil }
        return peripheral
    }

    /// `controlsAllowed` and `radioReady` for a sent change's read-back: everything but the foreground, since
    /// covering Coastal for a moment doesn't change the board. Nothing is written after the send.
    private var readBackAllowed: Bool {
        state == .live && trust.settingsAllowed && hold == .none && missingReading == nil && !background &&
            !rideNeedsLink && !awaitingMileage && manager?.state == .poweredOn
    }

    private func advanceLights(_ current: BeamsTransaction) {
        guard let device = commandDevice() else { stopCommand(); return }
        var transaction = current
        switch transaction.action {
        case .read(let field):
            guard let c = commandHandle(field, on: device) else {
                stopCommand(ControlRefusal(transaction.field, notice: "Couldn’t read \(field.label). Try again.",
                                           detail: "\(field.label.lowercased()) can’t be read on request"))
                return
            }
            read(field, c, device)
        case .recheck: break
        case .write(let field, let byte):
            guard field == pending, field.beams, byte == transaction.target, command?.sent == false,
                  let c = commandHandle(field, on: device), let type = writeType(for: field, c),
                  board.canUseBeams(at: clock()), board.permits(field, [byte]) else {
                stopCommand()
                return
            }
            // Apple: a write without response may be dropped while this is false.
            if type == .withoutResponse, !device.canSendWriteWithoutResponse {
                stopCommand(ControlRefusal(field, notice: "Board busy. Try again.", detail: "write queue full"))
                return
            }
            let sentAt = clock()
            guard transaction.markSent(acknowledged: type == .withResponse, at: sentAt) else { stopCommand(); return }
            command?.work = .beams(transaction)
            command?.sent = true
            if type == .withoutResponse, let deadline = command?.deadline {
                command?.deadline = max(deadline, sentAt + BeamsTransaction.readBackWindow)
            }
            guard send(byte, to: field, c, device, type: type) else { return }
            if field == .lights, let recordKey, confirmedLights.insert(recordKey).inserted {
                defaults.set(Array(confirmedLights), forKey: "confirmedBeamsPower")
            }
            if type == .withoutResponse {
                // No callback follows a write without response. Only the read-back can confirm it.
                transaction.acknowledge()
                command?.work = .beams(transaction)
                advanceLights(transaction)
            }
        case .stop: stopCommand()
        case .confirmed: commandConfirmed()
        }
    }

    private func advanceMode(_ action: ModeTransaction.Action) {
        guard let device = commandDevice(), case .mode(let transaction)? = command?.work,
              baseline == transaction.request.record else { stopCommand(); return }
        switch action {
        case .ignore: break
        case .stop: stopCommand()
        case .read(let field):
            guard field.requiresModeRead, let c = commandHandle(field, on: device) else { stopCommand(); return }
            read(field, c, device)
        case .write(let target):
            guard transaction.step == .writing, transaction.request.target == target, command?.sent == false,
                  transaction.request.matches(board, at: clock()), modeFieldsAvailable,
                  let c = commandHandle(.mode, on: device), c.properties.contains(.write) else {
                stopCommand()
                return
            }
            command?.sent = true
            _ = send(target, to: .mode, c, device, type: .withResponse)
        case .confirmed: commandConfirmed()
        }
    }

    /// With response whenever the characteristic offers it. Without response only for a Beams setting
    /// that offers nothing else, and then a matching read-back is still required.
    private func writeType(for field: Field, _ c: CBCharacteristic) -> CBCharacteristicWriteType? {
        if c.properties.contains(.write) { return .withResponse }
        if field.beams, c.properties.contains(.writeWithoutResponse) { return .withoutResponse }
        return nil
    }

    /// The only place Coastal writes to a board. Everything outside the allowlist stays read-only.
    private func send(_ byte: UInt8, to field: Field, _ c: CBCharacteristic, _ device: CBPeripheral,
                      type: CBCharacteristicWriteType) -> Bool {
        guard Field.settable.contains(field), c.uuid.uuidString == field.uuid, type == .withResponse || field.beams else {
            assertionFailure("Blocked a write to \(field.label)")
            return false
        }
        guard tested(field) else {
            command = nil
            notice = ControlLock.untested(field).text
            return false
        }
        device.writeValue(Data([byte]), for: c, type: type)
        return true
    }

    private func commandConfirmed() {
        command = nil
        notice = nil
        if failureDetail?.hasPrefix("Beams · ") == true { failureDetail = nil }
        confirmations += 1
    }

    /// Why a reply couldn't count as evidence for a Beams check. Mode commands keep their own message.
    private func replyRefusal(_ field: Field, _ command: BoardCommand, _ reply: Bool, _ valid: Bool) -> ControlRefusal? {
        guard command.field.beams else { return nil }
        if !reply {
            return ControlRefusal(command.field, notice: "Check interrupted. Try again.",
                                  detail: "\(field.label.lowercased()) notified instead of replying")
        }
        if !valid {
            let why = access[field]?.readFailed == true ? "read failed" : "unexpected data"
            return ControlRefusal(command.field, notice: "Couldn’t read \(field.label). Try again.", detail: "\(field.label.lowercased()) \(why)")
        }
        return nil
    }

    /// Feeds a reply to the running command. Only replies requested after the tap count as evidence.
    private func commandReceived(_ field: Field, requested: Bool, notifying: Bool, valid: Bool, at now: Date) {
        guard let command else { return }
        if !command.draining.isEmpty {
            guard command.draining.contains(field) else { return }
            guard requested, !notifying, valid, recordMatches else { stopCommand(replyRefusal(field, command, requested && !notifying, valid)); return }
            self.command?.draining.remove(field)
            if case .mode(let transaction) = command.work, !transaction.request.matches(board, at: now) { stopCommand(); return }
            advanceCommand()
            return
        }
        switch command.work {
        case .mode(var transaction):
            guard field.requiresModeRead || Self.settingsFields.contains(field) else { return }
            // Core Bluetooth delivers replies and notifications through one callback. Only a reply
            // to a read made after the tap counts as evidence, as for Beams.
            guard requested else {
                if field.requiresModeRead { stopCommand() }
                return
            }
            guard !notifying, valid else { stopCommand(); return }
            let action = transaction.receive(field, board, at: now)
            self.command?.work = .mode(transaction)
            advanceMode(action)
        case .beams(var transaction):
            guard transaction.action == .read(field) else { return }
            guard requested, !notifying, valid else { stopCommand(replyRefusal(field, command, requested && !notifying, valid)); return }
            transaction.receive(field, board: board, at: now)
            self.command?.work = .beams(transaction)
            advanceLights(transaction)
        }
    }
}

extension BoardSession: @preconcurrency CBCentralManagerDelegate {
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard central === manager else { return }
        restoredPeripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
    }

    /// A restored connection can have old notifications and outstanding requests. Wait for
    /// its close before discovering fresh handles. Never adopt a parked scan or connection.
    private func handleRestoration(_ central: CBCentralManager) {
        let peers = restoredPeripherals ?? []
        restoredPeripherals = nil
        if central.isScanning { central.stopScan() }
        if let recovery, recovery.boardID == savedID, clock() < recovery.deadline,
           peers.count == 1, let device = peers.first, device.identifier == recovery.boardID,
           device.state == .connected || device.state == .connecting {
            chosen = device
            closing = ClosingLink(device: device, deadline: recovery.deadline)
        } else { abandonRecovery() }
        for device in peers where device.state != .disconnected {
            central.cancelPeripheralConnection(device)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard !demo, manager == nil || central === manager else { return }
        manager = central
        switch central.state {
        case .poweredOn:
            scanIssue = nil
            if restoredPeripherals != nil || (recovery != nil && chosen == nil && peripheral == nil) {
                handleRestoration(central)
            }
            if scanWanted && !background {
                if !central.isScanning { startScan(central) }
            } else { ensureConnection() }
        case .unknown, .resetting:
            let scanning = scanWanted
            unlocking = false
            closeLink()
            closing = nil
            scanWanted = scanning
            if scanning { phase = .scanning(deadline: clock() + 45) } else { ensureConnection() }
        default:
            let scanning = scanWanted
            unlocking = false
            closeLink()
            closing = nil
            chosen = nil
            scanWanted = scanning
            scanIssue = ScanIssue(state: central.state)
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover device: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === manager, state == .scanning, !background,
              boardScan?.acceptsResults(at: clock()) == true else { return }
        if let excluded = BoardAdvertisement.exclusion(advertisementData, fallback: device.name) {
            excludedDevices.insert(device.identifier)
            candidates[device.identifier] = nil
            nearby.removeAll { $0.id == device.identifier }
            if !lookup, let message = excluded.message, !unsupportedBoards.contains(message) {
                unsupportedBoards.append(message)
            }
            return
        }
        guard !excludedDevices.contains(device.identifier),
              let match = BoardAdvertisement(advertisement: advertisementData, fallback: device.name,
                                             remembered: device.identifier == savedID) else { return }
        if lookup {
            guard device.identifier == savedID else { return }
            endDiscovery()
            phase = .idle
            connect(device, deadline: nil, overdue: false)
            return
        }
        addCandidate(device, match: match, rssi: RSSI.intValue, systemConnected: false)
    }

    private func addCandidate(_ device: CBPeripheral, match: BoardAdvertisement, rssi: Int?, systemConnected: Bool) {
        candidates[device.identifier] = device
        var item = Nearby(id: device.identifier, match: match, rssi: rssi, systemConnected: systemConnected)
        if let index = nearby.firstIndex(where: { $0.id == device.identifier }) {
            item.systemConnected = systemConnected || nearby[index].systemConnected
            nearby[index] = item
        } else {
            nearby.append(item)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect device: CBPeripheral) {
        guard central === manager else { return }
        if device !== peripheral {
            // A cancelled request can still complete.
            if closing?.device === device { central.cancelPeripheralConnection(device) }
            return
        }
        beginDiscovery(device)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect device: CBPeripheral, error: Error?) {
        guard central === manager else { return }
        if finishedClosing(device) { return }
        guard device === peripheral else { return }
        linkEnded(error: error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral device: CBPeripheral, error: Error?) {
        guard central === manager else { return }
        if finishedClosing(device) { return }
        guard device === peripheral, device.state == .disconnected else { return }
        linkEnded(error: error)
    }

    /// Coastal asked for this close, so any error that comes with it is expected.
    private func finishedClosing(_ device: CBPeripheral) -> Bool {
        guard let closing, closing.device === device, device !== peripheral else { return false }
        guard device.state == .disconnected else { return true }
        self.closing = nil
        if background && !rideNeedsLink { endBackgroundTask() }
        ensureConnection()
        return true
    }
}

extension BoardSession: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ device: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === device, case .services = phase else { return }
        switch services.finish() {
        case .ignore: return
        case .rediscover: discoverIfReady(); return
        case .accept: break
        }
        if let error { linkEnded(error: error); return }
        guard let found = services.select(device.services ?? []) else {
            if device.services?.contains(where: { $0.uuid.uuidString == Field.vehicle }) == true {
                linkEnded(.unsupported, detail: "Duplicate or invalid board services")
            } else {
                linkEnded(.pairing, detail: "No board service")
            }
            return
        }
        phase = .fields(deadline: clock() + 30)
        discoveryPending = Set(found.map(\.uuid.uuidString)).intersection([Field.vehicle, Field.firmware.service])
        let ordered = found.filter { $0.uuid.uuidString == Field.vehicle } + found.filter { $0.uuid.uuidString != Field.vehicle }
        for service in ordered where services.requestCharacteristics(for: service) {
            let fields = Field.allCases.filter { $0.service == service.uuid.uuidString }
            if !fields.isEmpty { device.discoverCharacteristics(fields.map { CBUUID(string: $0.uuid) }, for: service) }
        }
    }

    func peripheral(_ device: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === device, stage == .fields, services.acceptCharacteristics(for: service) else { return }
        let identifying = discoveryPending.remove(service.uuid.uuidString) != nil
        if let error {
            if service.uuid.uuidString == Field.vehicle { linkEnded(error: error); return }
            if identifying { identityDiscoveryFailed = true }
            failureDetail = "Service unavailable · \((error as NSError).domain) \((error as NSError).code)"
            return
        }
        for c in service.characteristics ?? [] {
            guard let field = Field.allCases.first(where: { $0.uuid == c.uuid.uuidString && $0.service == service.uuid.uuidString }) else { continue }
            if let existing = chars[field], existing !== c {
                linkEnded(.unsupported, detail: "Duplicate board fields")
                return
            }
            chars[field] = c
            discovered.insert(field)
            access[field] = FieldAccess(readable: c.properties.contains(.read),
                                        updates: c.properties.contains(.notify) || c.properties.contains(.indicate),
                                        acknowledgedWrite: c.properties.contains(.write),
                                        unacknowledgedWrite: c.properties.contains(.writeWithoutResponse))
        }
        if service.uuid.uuidString == Field.vehicle && access[.model]?.readable != true {
            linkEnded(.unsupported, detail: "No readable board model")
            return
        }
        requestInitialReadings(device)
        evaluateLink(at: clock())
    }

    private func requestInitialReadings(_ device: CBPeripheral) {
        guard mayRead, stage == .fields, state == .live || state == .connecting, device === peripheral else { return }
        let readable = Set(access.filter { $0.value.readable && !services.isDraining($0.key, chars[$0.key]) }.keys)
        for field in initialReads.next(readable: readable, recognized: board.model != nil) {
            if let c = chars[field], !reads.isPending(field) { read(field, c, device) }
        }
    }

    private func matching(_ c: CBCharacteristic) -> Field? {
        chars.first { $0.value === c }?.key
    }

    func peripheral(_ device: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard peripheral === device, let field = matching(c) else { return }
        switching.remove(field)
        access[field]?.subscribed = c.isNotifying && error == nil
        if error != nil {
            access[field]?.subscriptionFailed = true
            logger.notice("Notifications unavailable for \(field.label). Using readable values.")
        }
        if field == .charging, let request = boundary, request.chargerCheck == .silencing {
            guard request.deadline > clock(), error == nil, !c.isNotifying else { failChargerCheck(); return }
            checkRideCharger(device)
        }
        if field == .odometer, let request = boundary, request.waitingForSilence {
            guard !c.isNotifying else { failBoundary(); return }
            boundary?.waitingForSilence = false
            if !request.waitingForEarlierRead { read(.odometer, c, device) }
            return
        }
        updateSubscriptions()
    }

    func peripheral(_ device: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard peripheral === device else { return }
        let now = clock()
        if services.discardOldReply(c) {
            requestInitialReadings(device)
            return
        }
        guard let field = matching(c) else { return }
        let requested = reads.finish(field)
        if requested { initialReads.received(field) }
        guard requested || access[field]?.subscribed == true else { return }
        // An event can be delivered before the clock task runs after suspension.
        if active != nil { board.expireTelemetry(at: now) }
        // A late reply must not restore trust for a tap made while it lapsed.
        if command != nil {
            if active == nil { board.expireTelemetry(at: now, parked: true) }
            stopCommandIfLocked(at: now)
        }
        let late = field == .speed && requested && !speedRead.accept(at: now)
        board.ingest(field, error == nil && !late ? Array(c.value ?? Data()) : [], at: now)
        let valid = board.values[field] != nil
        if field == .battery || field == .charging { chargeHistory.observe(board, at: now) }
        access[field]?.readFailed = error != nil
        access[field]?.timedOut = late
        access[field]?.invalid = error == nil && !late && !valid
        reads.record(field, succeeded: valid || late, at: now)
        if let error, endsLink(error, reading: field) {
            linkEnded(error: error, detail: "Reading \(field.label.lowercased())")
            return
        }
        if field == .model && board.model == nil {
            linkEnded(.unsupported, detail: "Unknown board model")
            return
        }
        if field == .model, case .fields = phase {
            phase = .fields(deadline: now + 20)
            requestInitialReadings(device)
        }
        if recovery != nil { checkRestoredRide(at: now); return }
        evaluateLink(at: now)
        if state == .live, !boardChanged, prefs.profile.peripheral == linkBoard,
           (field == .battery || field == .charging), prefs.profile.shouldResetWarning(board, at: now) {
            prefs.profile.fullChargeDismissed = nil
        }
        if state == .live && (field == .odometer || mileageCursor.latest == nil) { saveMileage() }
        if state == .live { notePassive(at: now) }
        if field == .charging {
            if state == .live && needsClock { publishReadings() }
            if let request = boundary, request.purpose == .start {
                if chargingNow { failChargerCheck(); return }
                if request.chargerCheck == .silencing { return }
                if let check = request.chargerCheck {
                    guard request.deadline > now, requested, !c.isNotifying, error == nil,
                          board.isCharging == false else { failChargerCheck(); return }
                    if check == .draining { checkRideCharger(device) }
                    else {
                        finishBoundary(.start)
                        // The app clock may not run in the background, so the first read of the ride goes out now.
                        if background, active != nil { pollInBackground(at: now) }
                    }
                    return
                }
            }
        }
        if field == .odometer, let request = boundary {
            boundaryReceived(request, c, device, requested: requested, error: error, at: now)
            return
        }
        if active != nil {
            guard reconcileRide(at: now), resumeRide(at: now) else { return }
            if field == .packID, requested, board.values[.packID] != nil {
                guard samePack() else { batteryChanged(); return }
                unconfirmedPack = nil
            }
            recordRide(field, at: now)
        } else { startRequestedRide(at: now) }
        if state == .live, needsClock, [.speed, .odometer, .battery, .mode, .modeCount].contains(field) {
            publishReadings()
        }
        commandReceived(field, requested: requested, notifying: c.isNotifying, valid: valid, at: now)
        // The app clock may not run in the background. Each reply leads to the next read.
        if background, active != nil { pollInBackground(at: now) }
    }

    /// A followed trip's background location keeps Coastal running. When it stops during a background ride, the read
    /// chain starts again at once, so a read is in flight before iOS suspends Coastal (Release20-Bluetooth L4).
    func tripLocation(running: Bool) {
        tripKeepsRunning = running
        if !running, background, active != nil { pollInBackground(at: clock()) }
    }

    /// iOS wakes a suspended app only for Bluetooth events, so without notifications a background
    /// ride keeps one read in flight. Battery and charging come round less often than speed and odometer.
    /// While GPS or a followed trip's location keeps Coastal running, the clock polls on schedule and no extra
    /// reads are needed.
    private func pollInBackground(at now: Date) {
        poll(at: now)
        guard !gps.keepsAppRunning, !tripKeepsRunning, reads.pending.isEmpty, let peripheral, peripheral.state == .connected,
              pending == nil, !chars.values.contains(where: \.isNotifying) else { return }
        let readable = [Field.speed, .odometer, .battery, .charging].filter { field in
            guard let c = chars[field] else { return false }
            return c.properties.contains(.read) && reads.mayStart(field, at: now) && !services.isDraining(field, c)
        }
        func age(_ field: Field) -> TimeInterval { now.timeIntervalSince(board.dates[field] ?? .distantPast) }
        let slow = readable.filter { ($0 == .battery && age($0) >= 15) || ($0 == .charging && age($0) >= 10) }
        let fast = readable.filter { $0 == .speed || $0 == .odometer }
        // A failed speed or odometer read waits before a retry. Something must stay in flight meanwhile.
        let next = slow.first ?? (fast.isEmpty ? readable : fast).max { age($0) < age($1) }
        if let next, let c = chars[next] { read(next, c, peripheral) }
    }

    /// A refused optional field isn't worth losing a working link. A protected identity read
    /// means the pairing is in doubt until the link is verified, whatever the phase.
    private func endsLink(_ error: Error, reading field: Field) -> Bool {
        if field == .model || PairingIssue(error) == .removed { return true }
        if case .fields = phase { return PairingIssue(error) != nil }
        return PairingIssue(error) != nil && Self.settingsFields.contains(field) && trust != .verified
    }

    /// The pack reported now is the one the ride started on, or one of them didn't report.
    private func samePack() -> Bool {
        guard let ride = active else { return true }
        return board.values[.packID] == nil || ride.source.hasSuffix("/—") || source == ride.source
    }

    /// Another battery answered. What was recorded since the link came back is that battery's.
    private func batteryChanged() {
        if let before = unconfirmedPack, let ride = active, ride.id == before.id { active = ride.readings(from: before) }
        endRide(interrupted: true, rejected: true)
        finished?.note = "The battery changed."
    }

    private func boundaryReceived(_ request: BoundaryRequest, _ c: CBCharacteristic, _ device: CBPeripheral,
                                  requested: Bool, error: Error?, at now: Date) {
        guard request.chargerCheck == nil else { return }
        guard request.deadline > now, error == nil else { failBoundary(); return }
        if request.waitingForSilence {
            if requested { boundary?.waitingForEarlierRead = false }
            return
        }
        if request.purpose == .finish && !requested { return }
        if request.waitingForEarlierRead || board.ticks == nil {
            // An earlier or implausible sample isn't the boundary. The deadline limits how often Coastal asks.
            boundary?.waitingForEarlierRead = false
            if !reads.isPending(.odometer) { read(.odometer, c, device) }
            return
        }
        if request.purpose == .finish && (board.ticks ?? 0) < (active?.ticks ?? 0) { failBoundary(); return }
        if request.purpose == .start { checkRideCharger(device) }
        else { finishBoundary(request.purpose) }
    }

    /// Start needs a post-tap charger read. Drain a parked poll first. Core Bluetooth
    /// uses the same callback for reads and notifications, so require a quiet channel.
    private func checkRideCharger(_ device: CBPeripheral) {
        if switching.contains(.charging) {
            boundary?.chargerCheck = .silencing
            return
        }
        guard let c = chars[.charging], c.properties.contains(.read), !c.isNotifying,
              !services.isDraining(.charging, c),
              access[.charging]?.timedOut != true else { failChargerCheck(); return }
        if reads.isPending(.charging) { boundary?.chargerCheck = .draining; return }
        boundary?.chargerCheck = .requested
        read(.charging, c, device)
    }

    /// Continue a recording only on the same board, battery and odometer.
    private func resumeRide(at now: Date) -> Bool {
        guard let rideGap, let ride = active, state == .live else { return active != nil }
        // The clock may have been suspended through the whole gap, so check its length here too.
        if now.timeIntervalSince(rideGap) > Self.rideGapLimit {
            endRide(interrupted: true, rejected: true)
            finished?.note = "The board didn’t come back."
            return false
        }
        var problem: String?
        if boardChanged { problem = "The board changed." }
        else if board.isCharging == true { problem = "Charging started." }
        else if !samePack() {
            batteryChanged()
            return false
        } else if mileageAllowed, let ticks = board.ticks, ticks < ride.ticks {
            guard rideOdometerSuspect else {
                // One odd sample doesn't end a ride. Drop it and ask again.
                rideOdometerSuspect = true
                board.ingest(.odometer, [], at: now)
                access[.odometer]?.invalid = true
                reads.retryNow(.odometer)
                return true
            }
            problem = "The odometer changed."
        }
        if let problem {
            endRide(interrupted: true, rejected: true)
            finished?.note = problem
            return false
        }
        let packKnown = board.values[.packID] != nil || ride.source.hasSuffix("/—") ||
            access[.packID]?.readable != true || access[.packID]?.readFailed == true || access[.packID]?.timedOut == true
        guard mileageAllowed, board.ticks != nil, packKnown,
              board.byte(.charging) != nil || access[.charging]?.readFailed == true else { return true }
        if board.values[.packID] == nil, !ride.source.hasSuffix("/—") {
            // The battery hasn't said which one it is.
            unconfirmedPack = unconfirmedPack ?? ride
        } else { unconfirmedPack = nil }
        self.rideGap = nil
        rideOdometerSuspect = false
        // The odometer kept counting, so this sample recovers the distance ridden during the gap.
        recordRide(.odometer, at: now)
        checkpoint()
        updateSubscriptions()
        return active != nil
    }

    private func recordRide(_ field: Field, at now: Date) {
        guard let ride = active, rideGap == nil, field.live else { return }
        if board.isCharging == true || (board.ticks ?? ride.ticks) < ride.ticks {
            endRide(interrupted: true, rejected: true)
            finished?.note = "Charging started or the odometer changed."
            return
        }
        if board.byte(.battery) == nil || board.byte(.charging) == nil { active?.clean = false }
        active?.observe(rideSample(ride), at: now)
        // The route keeps the real readings, gaps included.
        routes.observe(board, model: ride.setup.model, at: now)
        if field == .battery { checkReserve() }
        if abs(now.timeIntervalSince(persisted)) > 15 { checkpoint() }
    }

    func peripheral(_ device: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard device === peripheral, let field = matching(c), let command, command.sent, command.field == field else { return }
        // A write without response never gets this callback. One that arrives anyway isn't proof.
        if case .beams(let transaction) = command.work, transaction.unacknowledged { return }
        guard error == nil, command.deadline > clock() else { stopCommand(); return }
        switch command.work {
        case .mode(var transaction):
            let action = transaction.acknowledge()
            self.command?.work = .mode(transaction)
            advanceMode(action)
        case .beams(var transaction):
            transaction.acknowledge()
            self.command?.work = .beams(transaction)
            advanceLights(transaction)
        }
    }

    func peripheral(_ device: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard device === peripheral else { return }
        servicesChanged(invalidatedServices)
    }

    func servicesChanged(_ invalidatedServices: [CBService]) {
        // Before didConnect there is nothing to discard. Additions alone don't
        // invalidate existing handles, and unrelated services aren't in use.
        switch phase {
        case .services, .fields, .live: break
        default: return
        }
        guard services.invalidate(invalidatedServices) else { return }
        if recovery != nil { closeLink(); return }
        // An invalidated service must not be used to read, write or unsubscribe.
        for field in reads.pending {
            if let old = chars[field] { services.retire(field, characteristic: old, at: clock()) }
        }
        guard mayHoldLink else { releaseLink(); return }
        if command?.sent == true { relink(); return }
        if command != nil { notice = "The board refreshed. No change sent." }
        if boundary?.purpose == .finish {
            endRide(interrupted: true)
            finished?.note = "No final mileage reading."
            // In the background, that was the last reason to hold the link.
            guard peripheral != nil else { return }
        }
        guard services.refreshes < 1 else { linkEnded(detail: "Services changed again"); return }
        rememberReading()
        commitPassive()
        if active != nil {
            active?.clean = false
            rideGap = rideGap ?? clock()
            checkpoint()
        }
        clearReadings()
        refreshingServices = true
        phase = .services(deadline: clock() + 20)
        discoverIfReady()
    }
}
