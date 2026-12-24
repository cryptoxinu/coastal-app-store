import Foundation
import Observation
import OSLog
import WatchConnectivity
import WatchKit
import WidgetKit

@MainActor @Observable
final class WatchReceiver: NSObject, WCSessionDelegate {
    /// The newest packet from iPhone, live or cached.
    private(set) var packet: WatchPacket?
    var setupComplete: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-watch-sample"), packet != nil || nav != nil { return true }
        #endif
        return SetupGate.watch(packet).permits(.watch)
    }
    var healthAllowed: Bool { setupComplete && packet?.healthAllowed == true }

    /// The newest packet that carried board readings. Used for last known values and complications.
    private(set) var readings: WatchPacket?
    /// Result of the last ride request, for a short status line.
    private(set) var status = WatchRideStatus()
    private(set) var reachable = false
    /// The followed trip's leg and next turn, while the phone navigates. Set by the controller, whose desk takes
    /// trip packets.
    private(set) var nav: WatchNav?
    @ObservationIgnored var onPacket: ((WatchPacket) -> Void)?
    /// iPhone answered a refresh, and this is its latest packet, however old.
    @ObservationIgnored var onAnswer: ((WatchPacket) -> Void)?
    /// Every trip packet, live, queued or from the application context, for the controller's desk (S18).
    @ObservationIgnored var onNavData: ((Data) -> Void)?
    /// The application context says there's no trip.
    @ObservationIgnored var onErase: (() -> Void)?
    @ObservationIgnored var onNavForget: (() -> Void)?
    /// Coastal came forward: what the trip shows now.
    @ObservationIgnored var onNavRefresh: (() -> Void)?
    /// The session activated, with or without anything from the phone.
    @ObservationIgnored var onActivated: (() -> Void)?
    @ObservationIgnored var foreground = false
    @ObservationIgnored private var activating = false
    @ObservationIgnored private var waiting = false
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var lastRequest: ContinuousClock.Instant?
    @ObservationIgnored private var pendingCommand: WatchCommand?
    /// Turns "Waiting for iPhone…" into "iPhone not reachable" when a queued request gets too old to send.
    @ObservationIgnored private var expiry: Task<Void, Never>?
    /// Heart rate waiting for the session to activate.
    @ObservationIgnored private var pendingHeartRate: Data?
    /// Answers about the phone's trip workout, waiting for the session to activate.
    @ObservationIgnored private var pendingAcks: [Data] = []
    /// A start the iPhone may still be acting on, so ending the workout must withdraw it.
    @ObservationIgnored private var startSentAt: Date?
    @ObservationIgnored private var store = WatchPacketStore(defaults: .standard)
    @ObservationIgnored private var reloads = ComplicationReloadPolicy()
    @ObservationIgnored private var savedSummary: WatchComplication?
    @ObservationIgnored private let shared = UserDefaults(suiteName: WatchComplication.appGroup)
    private let logger = Logger(subsystem: "Coastal", category: "Watch")

    override init() {
        super.init()
        let saved = store.load()
        packet = saved.latest
        readings = saved.readings
    }

    /// The ride in the last packet, unless iPhone has since said it's over.
    var phoneRide: Date? { packet?.rideStart == status.endedRide ? nil : packet?.rideStart }

    /// The ride iPhone is still recording, as far as the Watch knows.
    func standingRide(at time: Date) -> Date? { packet?.standingRide(at: time, ended: status.endedRide) }

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate !== self { session.delegate = self }
        if session.activationState == .notActivated && !activating {
            activating = true
            session.activate()
        } else {
            reachable = session.isReachable
            loadContext()
        }
        refreshNav()
    }

    /// A trip the phone went quiet on is forgotten after `WatchNav.forgetAfter`, checked whenever Coastal comes forward.
    func refreshNav() { onNavRefresh?() }

    func show(_ nav: WatchNav?) {
        if self.nav != nav { self.nav = nav }
    }

    /// One firm tap for a turn, Apple's failure pattern for leaving the route. watchOS plays them only while Coastal
    /// is in front or a workout runs; otherwise the trip Live Activity's alert is what reaches the wrist. Taps are
    /// best effort. Apple's turn haptics need a Watch location session, which Coastal doesn't run.
    func play(_ kind: WatchNav.Tap.Kind) {
        WKInterfaceDevice.current().play(kind == .turn ? .notification : .failure)
    }

    /// Returning completes SwiftUI's watchConnectivity task. Never wake the phone for cached data.
    func receiveBackgroundUpdate() async {
        guard WCSession.isSupported(), !Task.isCancelled else { return }
        start()
        let session = WCSession.default
        let deadline = ContinuousClock.now + .seconds(2)
        while activating || (session.activationState == .activated && session.hasContentPending) {
            guard ContinuousClock.now < deadline else { break }
            do { try await Task.sleep(for: .milliseconds(100)) }
            catch { return }
        }
        if !Task.isCancelled { loadContext() }
    }

    func pauseRequests() {
        visible = false
        waiting = false
    }

    func requestUpdate() {
        guard WCSession.isSupported() else { return }
        visible = true
        waiting = true
        let session = WCSession.default
        if session.activationState == .notActivated { start() }
        sendIfReady()
    }

    /// Ride requests go only as live messages, which wake Coastal on iPhone. A request that cannot
    /// be sent now is retried when iPhone becomes reachable, until it is 30 seconds old.
    func send(_ kind: WatchCommandKind, ride: Date? = nil, withdraws: Date? = nil) {
        pendingCommand = WatchCommand(kind: kind, issuedAt: .now, ride: ride, withdraws: withdraws)
        status.clear()
        sendPendingCommand()
    }

    /// Before joining a ride from an old packet: is it still recording? The answer comes through `onAnswer` or `onPacket`.
    func askAboutRide() {
        status.show(.waiting, at: .now)
        // The rider asked, so this one isn't held back by a refresh a moment ago.
        lastRequest = nil
        requestUpdate()
    }

    func rideUnanswered() { status.show(.refused("iPhone not reachable"), at: .now) }

    /// Queues one ride's heart rate for iPhone. `transferUserInfo` delivers it in order, in the
    /// background, even when Coastal on iPhone isn't running or reachable now.
    func send(heartRate payload: WatchHeartRate) {
        guard healthAllowed, WCSession.isSupported() else { return }
        guard let data = try? payload.encoded(), data.count <= WatchHeartRate.maximumBytes else {
            logger.error("Heart rate not sent.")
            return
        }
        pendingHeartRate = data
        if WCSession.default.activationState == .activated { sendPendingHeartRate() } else { start() }
    }

    /// Tells iPhone whether the trip workout it asked for runs. Queued with `transferUserInfo`, in order, so it arrives
    /// even with Coastal on iPhone in the background.
    func send(workoutAck ack: WatchWorkoutAck) {
        guard WCSession.isSupported(), let data = try? JSONEncoder().encode(ack) else { return }
        pendingAcks.append(data)
        if WCSession.default.activationState == .activated { sendPendingAcks() } else { start() }
    }

    private func sendPendingAcks() {
        guard WCSession.default.activationState == .activated else { return }
        for data in pendingAcks { WCSession.default.transferUserInfo([WatchWorkoutAck.key: data]) }
        pendingAcks = []
    }

    private func sendPendingHeartRate() {
        guard let data = pendingHeartRate, WCSession.default.activationState == .activated else { return }
        pendingHeartRate = nil
        WCSession.default.transferUserInfo([WatchHeartRate.key: data])
    }

    func clearCommandStatus() {
        status.clear()
    }

    /// The rider ended a watch ride before the iPhone ride began: don't start one later.
    func cancelPendingStart() {
        if pendingCommand?.kind == .startRide { pendingCommand = nil }
        if [.starting, .refused, .waiting].contains(status.reply?.outcome) { status.clear() }
        if let sent = startSentAt, WatchCommand.mayStillStart(sent: sent, at: .now) { send(.endRide, withdraws: sent) }
        startSentAt = nil
    }

    private func setStatus(_ reply: WatchCommandReply, to command: WatchCommand) {
        status.answered(reply, to: command, latest: packet, at: .now)
    }

    private func sendPendingCommand() {
        guard let command = pendingCommand else { return }
        let unsent = command.unsent(at: .now)
        guard unsent == .waiting else {
            pendingCommand = nil
            status.show(unsent, at: .now)
            return
        }
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isReachable, let data = try? command.encoded() else {
            // Retried when iPhone becomes reachable. Says so, and says it gave up once the request is too old.
            status.show(unsent, at: .now)
            expiry?.cancel()
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, command.issuedAt.addingTimeInterval(WatchCommand.maxAge).timeIntervalSinceNow)))
                guard !Task.isCancelled, let self, self.pendingCommand == command else { return }
                self.sendPendingCommand()
            }
            return
        }
        expiry?.cancel()
        pendingCommand = nil
        startSentAt = command.kind == .startRide ? command.issuedAt : nil
        status.sent(command, latest: packet)
        WCSession.default.sendMessageData(data, replyHandler: { @Sendable [weak self] data in
            let reply = WatchCommandReply.decode(data) ?? .refused("Update Coastal on iPhone")
            Task { @MainActor [weak self] in self?.setStatus(reply, to: command) }
        }) { @Sendable [weak self] error in
            let code = (error as NSError).code
            Task { @MainActor [weak self] in
                self?.logger.notice("Ride request missed, code \(code).")
                self?.setStatus(.refused("iPhone not reachable"), to: command)
            }
        }
    }

    private func sendIfReady() {
        guard waiting, WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        let now = ContinuousClock.now
        if let lastRequest, now - lastRequest < .seconds(1) { return }
        waiting = false
        lastRequest = now
        session.sendMessageData(WatchPacket.refresh, replyHandler: { @Sendable [weak self] data in
            guard !data.isEmpty else { return }
            Task { @MainActor [weak self] in self?.receive(answer: data) }
        }) { @Sendable error in
            Logger(subsystem: "Coastal", category: "Watch").debug("Phone refresh missed, code \((error as NSError).code).")
        }
    }

    private func loadContext() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        receive(context: WCSession.default.receivedApplicationContext)
    }

    /// The context holds the latest state and, separately, the last snapshot with board readings,
    /// which the phone keeps after it disconnects from the board.
    private func receive(context: [String: Any]) {
        if let time = context[WatchReset.key] as? Date, WatchReset.accepts(time) {
            if WCSession.default.activationState == .activated {
                for transfer in WCSession.default.outstandingUserInfoTransfers { transfer.cancel() }
            }
            pendingHeartRate = nil
            pendingAcks = []
            pendingCommand = nil
            startSentAt = nil
            status = WatchRideStatus()
            packet = nil
            nav = nil
            store = WatchPacketStore(defaults: .standard)
            UserDefaults.standard.removeObject(forKey: WatchPacketStore.latestKey)
            forgetBoard()
            onErase?()
            WatchReset.record(time)
        }
        if let data = context["coastal.readings"] as? Data, let snapshot = decode(data),
           snapshot.connected, !snapshot.readings.isEmpty, packet?.acceptsReadings(at: snapshot.sentAt) != false,
           snapshot.sentAt > readings?.sentAt ?? .distantPast {
            readings = snapshot
            store.saveReadings(snapshot)
            updateComplication()
        }
        if let data = context["coastal.snapshot"] as? Data { receive(data) }
        if let data = context[WatchNav.key] as? Data {
            receive(nav: data)
        } else if let nav, let data = context["coastal.snapshot"] as? Data, let sent = decode(data)?.sentAt, sent > nav.sentAt {
            // A newer context without a trip, as from a phone that relaunched: nothing is being followed.
            onNavForget?()
        }
    }

    private func receive(nav data: Data) {
        if let cutoff = WatchReset.date() {
            guard data.count <= WatchNav.maximumBytes,
                  let value = try? JSONDecoder().decode(WatchNav.self, from: data), value.sentAt > cutoff else { return }
        }
        onNavData?(data)
    }

    private func decode(_ data: Data) -> WatchPacket? {
        guard data.count <= 32_768, let incoming = try? JSONDecoder().decode(WatchPacket.self, from: data),
              WatchReset.accepts(incoming.sentAt), incoming.sentAt.timeIntervalSinceNow <= 5 else {
            logger.notice("Discarded invalid watch readings.")
            return nil
        }
        return incoming
    }

    /// While iPhone has nothing new to say, it answers with the packet the Watch already has.
    private func receive(answer data: Data) {
        receive(data)
        guard let packet, decode(data)?.sentAt == packet.sentAt else { return }
        onAnswer?(packet)
    }

    private func receive(_ data: Data) {
        guard let incoming = decode(data) else { return }
        // Background context can arrive after a live message. Preserve the phone timestamp.
        if let packet, packet.sentAt >= incoming.sentAt { return }
        let wasAllowed = healthAllowed
        packet = incoming
        if !healthAllowed {
            pendingHeartRate = nil
            if wasAllowed, WCSession.default.activationState == .activated {
                for transfer in WCSession.default.outstandingUserInfoTransfers where transfer.userInfo[WatchHeartRate.key] != nil {
                    transfer.cancel()
                }
            }
        }
        if incoming.noBoard == true, !setupComplete || readings != nil || savedSummary != nil || shared?.data(forKey: WatchComplication.key) != nil {
            forgetBoard()
        }
        if incoming.rideStart != nil { startSentAt = nil }
        if status.heard(incoming, at: .now) { startSentAt = nil }
        if incoming.connected && !incoming.readings.isEmpty { readings = incoming }
        store.save(incoming, readings: readings, at: .now)
        updateComplication()
        onPacket?(incoming)
    }

    /// The iPhone forgot its board. Its last readings go from the Watch and the complications too.
    private func forgetBoard() {
        readings = nil
        store.clearReadings()
        shared?.removeObject(forKey: WatchComplication.key)
        savedSummary = nil
        reloads = ComplicationReloadPolicy()
        WidgetCenter.shared.reloadTimelines(ofKind: WatchComplication.kind)
    }

    /// Writes the summary for the widget extension and reloads it only for a visible change.
    private func updateComplication(_ summary: WatchComplication? = nil) {
        guard setupComplete, let settings = packet?.dashboard ?? readings?.dashboard,
              var next = summary ?? WatchComplication(readings: readings, settings: settings),
              WatchReset.accepts(next.asOf), packet?.acceptsReadings(at: next.asOf) != false else { return }
        next.accent = settings.accent
        next.focus = settings.complication
        next.riding = packet.map { $0.rideStart != nil && $0.isRecent(at: .now) } ?? false
        let saved = savedSummary ?? WatchComplication.load(from: shared)
        if let saved, saved.asOf > next.asOf { return }
        // Live packets arrive about once a second. Rewrite the shared file only when a value
        // changes or the "as of" time moves by a minute.
        var aged = next
        aged.asOf = saved?.asOf ?? next.asOf
        guard saved != aged || next.asOf.timeIntervalSince(saved?.asOf ?? .distantPast) >= 60 else { return }
        next.save(to: shared)
        savedSummary = next
        if reloads.shouldReload(next, at: .now, foreground: foreground) {
            WidgetCenter.shared.reloadTimelines(ofKind: WatchComplication.kind)
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        let active = state == .activated
        let reachable = session.isReachable
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.activating = false
            self.reachable = active && reachable
            guard active else {
                self.logger.notice("Phone session unavailable.")
                return
            }
            self.loadContext()
            self.onActivated?()
            self.sendIfReady()
            self.sendPendingCommand()
            self.sendPendingHeartRate()
            self.sendPendingAcks()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.reachable = reachable
            if reachable && self.pendingCommand != nil { self.sendPendingCommand() }
            guard self.visible else { return }
            if !reachable { self.lastRequest = nil }
            self.waiting = true
            self.sendIfReady()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let cleared = context[WatchReset.key] as? Date
        let snapshot = context["coastal.snapshot"] as? Data
        let readings = context["coastal.readings"] as? Data
        let nav = context[WatchNav.key] as? Data
        Task { @MainActor [weak self] in
            var context: [String: Any] = [:]
            context[WatchReset.key] = cleared
            context["coastal.snapshot"] = snapshot
            context["coastal.readings"] = readings
            context[WatchNav.key] = nav
            self?.receive(context: context)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let data = message[WatchNav.key] as? Data else { return }
        Task { @MainActor [weak self] in self?.receive(nav: data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data) {
        Task { @MainActor [weak self] in self?.receive(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        // A trip end, queued so it arrives even when its live message didn't (S18).
        if let data = userInfo[WatchNav.key] as? Data {
            Task { @MainActor [weak self] in self?.receive(nav: data) }
            return
        }
        guard let data = userInfo[WatchComplication.key] as? Data, data.count <= 4096,
              let summary = try? JSONDecoder().decode(WatchComplication.self, from: data) else { return }
        Task { @MainActor [weak self] in self?.updateComplication(summary) }
    }
}

#if DEBUG && targetEnvironment(simulator)
extension WatchReceiver {
    /// Screenshot fixtures: `-watch-sample <page>`, a `WatchPage`, `nav` or `nav-transit`, with `-watch-state <state>` for what is
    /// happening. Simulator debug builds only. Everything in them is made up.
    enum SampleState: String {
        case riding, parked, metric, low, charging, long, offline, quiet, old
        /// A board that reported nothing yet, and an iPhone that has never been heard from.
        case unread, silent
    }

    func startSample(_ page: String, state: SampleState) {
        let trip = UUID()
        var sequence: Int64 = 0
        Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                let now = Date.now
                if page.hasPrefix("nav") {
                    sequence += 1
                    var nav = Self.sampleNav(trip: trip, sequence: sequence, transit: page == "nav-transit", long: state == .long, at: now)
                    // As a phone in a pocket leaves it: the last turn, long passed, or a train's times gone by.
                    if state == .old { nav = Self.aged(nav, by: 420) }
                    self.nav = nav
                }
                if state == .silent { return }
                let live = Self.samplePacket(page, state: state, at: now)
                let last = live.connected ? live : Self.samplePacket(page, state: .parked, at: now.addingTimeInterval(-720))
                self.packet = live
                if state != .unread { self.readings = last }
                // The aged trip is sent again: the ride controller clears one it didn't bring.
                // A phone that went quiet, or let the board go, sends nothing more.
                if [.offline, .quiet, .unread].contains(state) { return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private static func samplePacket(_ page: String, state: SampleState, at now: Date) -> WatchPacket {
        var settings = WatchDashboard()
        settings.openingPage = WatchPage(rawValue: page) ?? .board
        settings.showsHeartRate = true
        if state == .long { settings.main = .odometer; settings.left = .range; settings.right = .trip }
        let sent = state == .quiet ? now.addingTimeInterval(-300) : now
        let until = sent.addingTimeInterval(3)
        let connected = ![.offline, .unread].contains(state)
        let riding = connected && ![.parked, .charging].contains(state)
        let metric = state == .metric
        func reading(_ value: String, _ unit: String) -> WatchReading { WatchReading(value: value, unit: unit, validUntil: until) }
        let miles = metric ? "km" : "mi", mph = metric ? "km/h" : "mph"
        let readings: [WatchMetric: WatchReading] = [
            .speed: reading(!riding ? "0.0" : metric ? "29.6" : "18.4", mph),
            .battery: reading(state == .low ? "9" : state == .charging ? "47" : state == .long ? "100" : "76", "%"),
            .odometer: reading(metric ? "526.9" : state == .long ? "12,345.6" : "327.4", miles),
            .trip: reading(state == .long ? "1,204.8" : "3.1", miles),
            .range: reading(state == .low ? "0.4" : metric ? "10.9" : state == .long ? "14.2" : "6.8", miles),
        ]
        var packet = WatchPacket(sentAt: sent, connected: connected, recording: riding, dashboard: settings,
                                 setup: state == .long ? "Early morning waterfront wheels" : "80 mm · 56T", readings: connected ? readings : [:],
                                 gpsSpeed: riding ? reading(metric ? "28.8" : "17.9", mph) : nil,
                                 gpsAccuracy: riding ? (metric ? "±0.6 km/h" : "±0.4 mph") : nil,
                                 gpsHint: riding ? nil : "Start a ride on iPhone", rideStart: riding ? sent.addingTimeInterval(-754) : nil)
        packet.healthAllowed = true
        if state == .charging { packet.chargingUntil = sent.addingTimeInterval(25) }
        return packet
    }

    private static func sampleNav(trip: UUID, sequence: Int64, transit: Bool, long: Bool, at now: Date) -> WatchNav {
        let path = [(40.71935, -73.95716), (40.72203, -73.96197), (40.71662, -73.96610)].map { WatchNav.Point(lat: $0.0, lon: $0.1) }
        var nav = WatchNav(trip: trip, sequence: sequence, sentAt: now, validUntil: now.addingTimeInterval(10), leg: .skate,
                           title: "Skate to Grand St", symbol: "arrow.turn.up.left", distance: "350 ft",
                           text: "Turn left onto Kent Ave", progress: 0.42, path: path, position: WatchNav.Point(lat: 40.72085, lon: -73.95985))
        if long {
            nav.title = "Skate to Flatbush Av–Brooklyn College"
            nav.distance = "1,250 ft"
            nav.text = WatchNav.clip("Turn slightly right onto the Hudson River Greenway toward West Side Highway and Pier 84")
        }
        if transit {
            nav.leg = .transit
            nav.title = "Take the L toward 8 Av from Bedford Av"
            nav.symbol = "tram.fill"
            nav.distance = nil
            nav.text = "Take the L toward 8 Av from Bedford Av"
            nav.path = []
            nav.position = nil
            nav.transit = .init(line: "L", board: "Bedford Av", exit: "14 St–Union Sq", stops: 3, stopsLeft: nil, action: "Board",
                                toward: "8 Av", departs: now.addingTimeInterval(360), source: "scheduled", next: "Lorimer St")
            if long {
                nav.title = "Take the Bx12-SBS toward Bay Plaza from Broadway/W 207 St"
                nav.text = nav.title
                nav.transit = .init(line: "Bx12-SBS", board: "Broadway/W 207 St", exit: "Fordham Rd/Grand Concourse", stops: 12, stopsLeft: 9,
                                    action: "Ride", toward: "Bay Plaza Shopping Center", departs: now, source: "live",
                                    next: "Sedgwick Av/W Fordham Rd", arrives: now.addingTimeInterval(900))
            }
        }
        return nav
    }

    /// The same packet, sent `seconds` ago.
    private static func aged(_ nav: WatchNav, by seconds: TimeInterval) -> WatchNav {
        var old = WatchNav(trip: nav.trip, sequence: nav.sequence, sentAt: nav.sentAt.addingTimeInterval(-seconds),
                           validUntil: nav.validUntil.addingTimeInterval(-seconds), leg: nav.leg, title: nav.title, symbol: nav.symbol,
                           distance: nav.distance, text: nav.text, progress: nav.progress, path: nav.path, position: nav.position)
        old.transit = nav.transit
        return old
    }
}
#endif
