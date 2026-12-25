import CryptoKit
import Foundation

/// The only requests a watch can send. Recording a ride reads the odometer on iPhone;
/// it never writes a board setting, changes the ride mode or touches the lights.
enum WatchCommandKind: String, Codable, Sendable {
    case startRide, endRide
}

struct WatchCommand: Codable, Equatable, Sendable {
    /// A queued or delayed request must not start a ride long after the tap.
    static let maxAge: TimeInterval = 30
    /// Longer than the iPhone's longest wait to connect for a ride (45 s).
    static let startWindow: TimeInterval = 60

    /// Whether a start tapped at `sent` may still begin a ride: it can wait to be sent, and iPhone then for its board.
    static func mayStillStart(sent: Date, at now: Date) -> Bool {
        now.timeIntervalSince(sent) < maxAge + startWindow
    }

    static let prefix = Data("coastal.command:".utf8)

    let kind: WatchCommandKind
    let issuedAt: Date
    /// The iPhone ride an End was meant for, as the Watch last saw it. Nil from older Watches,
    /// and for a withdrawn start. A queued End must not finish a newer ride.
    var ride: Date?
    /// For an End that withdraws a start: when that start was sent. It ends the ride that start began and no other.
    var withdraws: Date?

    init(kind: WatchCommandKind, issuedAt: Date, ride: Date? = nil, withdraws: Date? = nil) {
        self.kind = kind
        self.issuedAt = issuedAt
        self.ride = ride
        self.withdraws = withdraws
    }

    func encoded() throws -> Data {
        Self.prefix + (try JSONEncoder().encode(self))
    }

    /// Returns nil for anything that is not a current, well-formed command.
    /// What the Watch shows for a request it couldn't send yet: waiting while it will still be retried, and not
    /// reachable only once it's too old to send (Release20-Rides L6).
    func unsent(at now: Date) -> WatchCommandReply {
        now.timeIntervalSince(issuedAt) < Self.maxAge ? .waiting : .refused("iPhone not reachable")
    }

    static func decode(_ data: Data, now: Date) -> WatchCommand? {
        guard data.count <= 256, data.starts(with: prefix),
              let command = try? JSONDecoder().decode(Self.self, from: data.dropFirst(prefix.count)),
              abs(now.timeIntervalSince(command.issuedAt)) <= maxAge else { return nil }
        return command
    }
}

struct WatchCommandReply: Codable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable {
        case starting, recording, finishing, saved, idle, refused
        /// Only on the Watch: a request queued until iPhone is reachable.
        case waiting
    }

    let outcome: Outcome
    let message: String

    static let starting = Self(outcome: .starting, message: "Starting on iPhone")
    static let waiting = Self(outcome: .waiting, message: "Waiting for iPhone…")
    static let connecting = Self(outcome: .starting, message: "Connecting on iPhone")
    static let recording = Self(outcome: .recording, message: "Riding on iPhone")
    static let finishing = Self(outcome: .finishing, message: "Saving on iPhone")
    static let saved = Self(outcome: .saved, message: "Ride saved on iPhone")
    static let idle = Self(outcome: .idle, message: "No ride on iPhone")
    static let cancelled = Self(outcome: .idle, message: "No ride started")
    static let otherRide = Self(outcome: .idle, message: "That ride already ended")
    static func refused(_ message: String) -> Self { Self(outcome: .refused, message: message) }

    /// The iPhone accepted a request that then failed, and says so in a later packet. `sent` is the tap and
    /// `answered` is when this reply arrived.
    func failure(in packet: WatchPacket, sent: Date?, answered: Date?) -> Self? {
        // A start's packet can still carry an earlier start's notice, so only one sent after the reply counts. A finish
        // can fail before its reply arrives, and a new ride clears earlier notices, so there the tap counts.
        guard let notice = packet.rideNotice,
              let after = outcome == .starting ? answered : outcome == .finishing ? sent : nil,
              packet.sentAt > after else { return nil }
        return .refused(notice)
    }

    enum Settled: Equatable, Sendable { case saved, recording }

    /// The counterpart of `failure`: a later packet shows that the request is done. `ride` is the ride an End was for.
    func settled(in packet: WatchPacket, sent: Date?, ride: Date?) -> Settled? {
        guard let sent, packet.sentAt > sent else { return nil }
        switch outcome {
        case .starting, .recording:
            return packet.rideStart == nil ? nil : .recording
        case .finishing:
            guard let recording = packet.rideStart else { return packet.rideNotice == nil ? .saved : nil }
            // Another ride is recording by now, so this one ended.
            return ride == nil || recording == ride ? nil : .recording
        case .saved, .idle, .refused, .waiting:
            return nil
        }
    }

    static func decode(_ data: Data) -> WatchCommandReply? {
        guard data.count <= 1024 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

/// What the Ride page says about the last request. The answer and the packet that settles it can arrive in either order.
struct WatchRideStatus: Equatable, Sendable {
    /// "Ride saved" goes after this, so it doesn't sit beside Start Ride for the rest of the day.
    static let savedShown: TimeInterval = 60

    private(set) var reply: WatchCommandReply?
    /// The ride iPhone said is over, in answer to an End. A packet from before that must not bring it back.
    private(set) var endedRide: Date?
    /// When the reply arrived.
    private var at = Date.distantPast
    private var command: WatchCommand?
    /// Only a packet sent after this can settle the request.
    private var after: Date?

    /// When the page must be drawn again because the line goes. What to do about a refusal stays until the next try.
    var expires: Date? {
        switch reply?.outcome {
        case .starting: at.addingTimeInterval(WatchCommand.startWindow)
        case .saved: at.addingTimeInterval(Self.savedShown)
        case .recording, .finishing: at.addingTimeInterval(WatchRideLink.quiet)
        case .idle, .refused, .waiting, nil: nil
        }
    }

    func shown(at time: Date) -> WatchCommandReply? {
        if let expires, time >= expires { return nil }
        return reply
    }

    mutating func clear() { reply = nil }

    mutating func show(_ reply: WatchCommandReply, at now: Date) {
        self.reply = reply
        at = now
    }

    mutating func sent(_ command: WatchCommand, latest: WatchPacket?) {
        self.command = command
        // Every newer packet counts, even when this Watch's clock runs ahead of iPhone's.
        after = min(command.issuedAt, latest?.sentAt ?? command.issuedAt)
    }

    mutating func answered(_ reply: WatchCommandReply, to command: WatchCommand, latest: WatchPacket?, at now: Date) {
        if command.kind == .endRide, let ride = command.ride, reply.outcome == .saved || reply.outcome == .idle {
            endedRide = ride
        }
        // A late answer to a request the rider has since replaced.
        guard command == self.command else { return }
        show(reply, at: now)
        if let latest { heard(latest, at: now) }
    }

    /// Returns true when the packet says the request failed.
    @discardableResult
    mutating func heard(_ packet: WatchPacket, at now: Date) -> Bool {
        guard let reply else { return false }
        if let failed = reply.failure(in: packet, sent: after, answered: at) {
            show(failed, at: now)
            return true
        }
        switch reply.settled(in: packet, sent: after, ride: command?.ride) {
        case .saved: show(.saved, at: now)
        case .recording: clear()
        case nil: break
        }
        return false
    }
}

/// What the phone knows when a watch request arrives.
struct WatchRideContext: Equatable, Sendable {
    var demo = false
    var live = false
    var recording = false
    var busy = false
    /// Start of the ride the phone is recording, if any.
    var rideStart: Date?
    /// When the Watch sent the start that began that ride. Nil for a ride started on iPhone.
    var startSent: Date?
}

enum WatchCommandDecision: Equatable, Sendable {
    case requestStart, requestFinish
    case reply(WatchCommandReply)
}

enum WatchCommandPolicy {
    /// A watch request can only start or finish a ride. It never writes a setting. A start without a live link never
    /// reaches here: `handleWatch` sends it through the ride connection first (Release20-Rides L1).
    /// `ride` is the phone ride an End was meant for, when the Watch knew it.
    /// `withdraws` is when the start it takes back was sent.
    static func decide(_ kind: WatchCommandKind, context: WatchRideContext, ride: Date? = nil,
                       withdraws: Date? = nil) -> WatchCommandDecision {
        if context.demo { return .reply(.refused("Demo mode on iPhone")) }
        switch kind {
        case .startRide:
            if context.recording { return .reply(.recording) }
            guard !context.busy else { return .reply(.refused("iPhone is busy. Try again.")) }
            if context.live { return .requestStart }
            return .reply(.refused("Connect board on iPhone"))
        case .endRide:
            guard context.recording else { return .reply(.idle) }
            // A queued End from an earlier ride must not finish this one.
            if let ride, ride != context.rideStart { return .reply(.otherRide) }
            // Nor may a withdrawn start finish a ride the rider then began on iPhone.
            if let withdraws, withdraws != context.startSent { return .reply(.otherRide) }
            guard !context.busy else { return .reply(.finishing) }
            return .requestFinish
        }
    }
}

/// What the Ride page offers while no workout runs on the Watch.
enum WatchRideAction: Equatable, Sendable {
    case start, join, end

    /// A ride recording on iPhone can always be ended from the wrist, even when Health keeps refusing the workout.
    static func offered(phoneRecording: Bool, healthAllowed: Bool) -> [WatchRideAction] {
        guard phoneRecording else { return [.start] }
        return healthAllowed ? [.join, .end] : [.end]
    }
}

/// Keeps the watch workout and the iPhone ride together. Pure state so both sides can test it. Saved on the Watch, so a
/// workout found running after Coastal was killed there still ends with its ride.
struct WatchRideLink: Codable, Equatable, Sendable {
    private enum CodingKeys: String, CodingKey { case linkedRide, linkedAt, handledRide }

    enum Action: Equatable, Sendable {
        case none, startWorkout, endWorkout
    }

    /// The phone ride this workout belongs to, once a packet has confirmed it.
    private(set) var linkedRide: Date?
    /// When the packet that confirmed the link was sent. A later packet without a ride ends it.
    private var linkedAt: Date?
    /// A phone ride the watch already joined or the rider ended. It is never auto-joined again.
    private(set) var handledRide: Date?
    /// Read back from disk, and nobody knows yet whether its workout still runs. Until `settle`, packets and time decide
    /// nothing: with no workout to end, the link would only be lost.
    private(set) var unsettled = false
    /// The saved link's last packet is old by nature. Until then the iPhone gets to say the ride is still on.
    private var heardBy: Date?
    static let recoveryGrace: TimeInterval = 60

    init() {}

    /// The link as it was when Coastal was killed on the Watch.
    init(saved: Data) throws {
        self = try JSONDecoder().decode(Self.self, from: saved)
        unsettled = linkedRide != nil
    }

    /// The launch's check for a workout is over, or another one starts instead.
    mutating func settle(running: Bool, at now: Date = .now) {
        guard unsettled else { return }
        unsettled = false
        if running { heardBy = now.addingTimeInterval(Self.recoveryGrace) } else { (linkedRide, linkedAt) = (nil, nil) }
    }

    /// Worth writing to disk after `saved`. The time of the last packet alone, at most once a minute.
    func differs(from saved: WatchRideLink) -> Bool {
        linkedRide != saved.linkedRide || handledRide != saved.handledRide
            || abs((linkedAt ?? .distantPast).timeIntervalSince(saved.linkedAt ?? .distantPast)) >= 60
    }

    /// Phone rides older than this are not auto-joined when the watch app opens later.
    static let joinWindow: TimeInterval = 600
    /// The iPhone went silent this long, killed or out of battery: the workout ends rather than run on. Longer than the
    /// 10 minutes a ride waits for its board.
    static let quiet: TimeInterval = 900

    /// When the link ends if no packet of the ride comes before.
    var expires: Date? {
        guard linkedRide != nil, !unsettled, let linkedAt else { return nil }
        return max(linkedAt.addingTimeInterval(Self.quiet), heardBy ?? .distantPast)
    }

    /// True once, when the ride's last packet is too old. The ride stays handled, so it isn't joined again by itself.
    mutating func expire(at now: Date) -> Bool {
        guard let expires, now >= expires else { return false }
        linkedRide = nil
        linkedAt = nil
        return true
    }

    /// The rider tapped to join the ride this packet shows. The next packet may already be the end of it.
    mutating func join(_ packet: WatchPacket) {
        guard let ride = packet.rideStart else { return }
        linkedRide = ride
        linkedAt = packet.sentAt
        handledRide = ride
    }

    mutating func observe(_ packet: WatchPacket, at now: Date, workoutRunning: Bool,
                          foreground: Bool) -> Action {
        guard !unsettled else { return .none }
        let ride = packet.rideStart
        // A ride-ended packet sent after the link ends the workout even if it arrives late, so a
        // delayed context can't leave a workout running. Starting always needs a recent packet.
        if workoutRunning, ride == nil, linkedRide != nil, let linkedAt, packet.sentAt > linkedAt {
            linkedRide = nil
            self.linkedAt = nil
            return .endWorkout
        }
        // Cached context from minutes ago must never start anything.
        guard packet.isRecent(at: now) else { return .none }
        if workoutRunning {
            if let ride {
                linkedRide = ride
                linkedAt = packet.sentAt
                handledRide = ride
            }
            return .none
        }
        linkedRide = nil
        linkedAt = nil
        // A ride whose trip said no workout is never joined.
        guard let ride, ride != handledRide, packet.dashboard.startsWithPhoneRide, packet.rideWorkout != false, foreground,
              (0..<Self.joinWindow).contains(now.timeIntervalSince(ride)) else { return .none }
        // Linked from the start: the next packet may already be the end of it.
        join(packet)
        return .startWorkout
    }

    /// A workout joined to a phone ride takes a moment to start, or minutes while Health asks. If the newest packet since
    /// `joined`, however old by now, says that ride has ended or another one is recording, the workout must end too.
    static func stillWanted(ride: Date, latest: WatchPacket?, joined: Date) -> Bool {
        guard let latest, latest.sentAt > joined else { return true }
        return latest.rideStart == ride
    }

    /// The rider ended the workout on the watch. Keep the current phone ride from rejoining.
    mutating func workoutEnded(phoneRide: Date?) {
        linkedRide = nil
        linkedAt = nil
        if let phoneRide { handledRide = phoneRide }
    }
}

extension WatchPacket {
    /// When the ride in this packet stops counting as recording, if nothing newer comes.
    var rideStandsUntil: Date? { rideStart == nil ? nil : sentAt.addingTimeInterval(WatchRideLink.quiet) }

    /// The ride iPhone is still recording, as far as the Watch knows. iPhone sends nothing while the board is off or
    /// the Watch is out of reach, so silence isn't the end of it. `ended` is a ride iPhone has said is over.
    func standingRide(at time: Date, ended: Date?) -> Date? {
        guard let rideStart, rideStart != ended, let rideStandsUntil, time < rideStandsUntil else { return nil }
        return rideStart
    }
}

/// Join was tapped on an old packet, whose ride may be over by now. iPhone is asked first.
struct WatchJoinCheck: Equatable, Sendable {
    enum Result: Equatable, Sendable { case wait, join, over }

    let ride: Date
    let asked: Date

    var expires: Date { asked.addingTimeInterval(WatchCommand.maxAge) }

    /// `answer`: iPhone sent this packet back for a refresh, so it's the iPhone's latest word however old it is.
    func result(_ packet: WatchPacket, answer: Bool, at now: Date) -> Result {
        guard now < expires, answer || packet.isRecent(at: now) else { return .wait }
        return packet.rideStart == ride ? .join : .over
    }
}

/// Decides when the phone should launch the watch workout for a ride started on iPhone.
struct WatchAutoStart: Equatable, Sendable {
    private var lastRide: Date?
    private var watchRequestAt: Date?

    /// A ride beginning this soon after a watch request came from the watch.
    static let requestWindow: TimeInterval = 15

    mutating func watchRequestedStart(at time: Date) {
        watchRequestAt = time
    }

    /// Whether this packet's ride opens the Watch workout from the phone. Never for a ride whose trip said no workout.
    mutating func launches(for packet: WatchPacket, at now: Date) -> Bool {
        observe(rideStart: packet.rideStart, enabled: packet.dashboard.startsWithPhoneRide && packet.rideWorkout != false, at: now)
    }

    mutating func observe(rideStart: Date?, enabled: Bool, at now: Date) -> Bool {
        defer { lastRide = rideStart }
        guard let rideStart, rideStart != lastRide, enabled else { return false }
        if let watchRequestAt, (0..<Self.requestWindow).contains(now.timeIntervalSince(watchRequestAt)) {
            self.watchRequestAt = nil
            return false
        }
        return true
    }
}

/// The watch keeps its last packets so a relaunch shows last known values with their age.
struct WatchPacketStore {
    static let latestKey = "coastal.watch.latest"
    static let readingsKey = "coastal.watch.readings"
    /// Write live packets at most this often. State changes are written at once.
    static let interval: TimeInterval = 15

    let defaults: UserDefaults
    private var savedAt: Date?
    private var saved: WatchPacket?

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func load() -> (latest: WatchPacket?, readings: WatchPacket?) {
        func decode(_ key: String) -> WatchPacket? {
            guard let data = defaults.data(forKey: key), data.count <= 32_768 else { return nil }
            return try? JSONDecoder().decode(WatchPacket.self, from: data)
        }
        let latest = decode(Self.latestKey)
        let readings = decode(Self.readingsKey)
        guard let readings, readings.connected, latest?.acceptsReadings(at: readings.sentAt) != false else {
            return (latest, nil)
        }
        return (latest, readings)
    }

    func needsSave(_ packet: WatchPacket, at now: Date) -> Bool {
        guard let saved, let savedAt else { return true }
        return saved.healthAllowed != packet.healthAllowed || saved.setupRevision != packet.setupRevision ||
            saved.noBoard != packet.noBoard ||
            saved.connected != packet.connected || saved.recording != packet.recording ||
            saved.rideStart != packet.rideStart || saved.dashboard != packet.dashboard ||
            (saved.chargingUntil != nil) != (packet.chargingUntil != nil) ||
            saved.setup != packet.setup || now.timeIntervalSince(savedAt) >= Self.interval
    }

    /// After Forget board nothing of the old board stays on the Watch.
    func clearReadings() {
        defaults.removeObject(forKey: Self.readingsKey)
    }

    /// Context snapshots arrive rarely, so they are written at once.
    func saveReadings(_ readings: WatchPacket) {
        guard readings.connected, let data = try? JSONEncoder().encode(readings) else { return }
        defaults.set(data, forKey: Self.readingsKey)
    }

    mutating func save(_ packet: WatchPacket, readings: WatchPacket?, at now: Date) {
        guard needsSave(packet, at: now) else { return }
        let encoder = JSONEncoder()
        guard let latest = try? encoder.encode(packet) else { return }
        defaults.set(latest, forKey: Self.latestKey)
        if let readings, let data = try? encoder.encode(readings) {
            defaults.set(data, forKey: Self.readingsKey)
        }
        saved = packet
        savedAt = now
    }
}

/// Carry the deletion date in every later context. A Watch offline through several updates still sees it,
/// and delayed packets and heart-rate transfers cannot repopulate the erased history.
enum WatchReset {
    static let key = "coastal.clearedAt"

    static func date(in defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: key) as? Date
    }

    static func accepts(_ time: Date, in defaults: UserDefaults = .standard) -> Bool {
        time > (date(in: defaults) ?? .distantPast)
    }

    static func record(_ time: Date, in defaults: UserDefaults = .standard) {
        guard accepts(time, in: defaults) else { return }
        defaults.set(time, forKey: key)
    }
}

/// Widgets and Live Activities only open URLs. They share the phone gate with direct links.
struct SetupGate {
    enum Entry: CaseIterable {
        case pairing, controls, recording, guidance, watch, background, reconnect, link
    }
    let approved: Bool
    static let instruction = "Open Coastal on your iPhone to finish setup"
    static let updateInstruction = "Update Coastal on your iPhone and Apple Watch"

    // Only a public bundle fingerprint crosses devices. The decision record stays on the phone.
    static let revision: String? = {
        guard let url = Bundle.main.url(forResource: "manifest", withExtension: "json", subdirectory: "legal"),
              let data = try? Data(contentsOf: url) else { return nil }
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }()

    /// Why the Watch is blocked. iPhone sends its revision only once setup is done there, so a different one means the
    /// two apps are different versions.
    static func watchInstruction(_ packet: WatchPacket?) -> String {
        guard let sent = packet?.setupRevision, sent != revision else { return instruction }
        return updateInstruction
    }

    static func watch(_ packet: WatchPacket?) -> SetupGate {
        SetupGate(approved: revision != nil && packet?.setupRevision == revision)
    }

    func permits(_ entry: Entry, continuing: Bool = false) -> Bool {
        if approved { return true }
        guard continuing else { return false }
        switch entry {
        case .background, .reconnect, .link, .watch: return true
        case .pairing, .controls, .recording, .guidance: return false
        }
    }
}
