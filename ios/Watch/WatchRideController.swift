import HealthKit
import Observation
import WatchKit

/// Joins the watch workout to the iPhone ride. Ending on either device ends both, except when
/// watchOS ends the workout on its own: the iPhone ride keeps recording. A guided trip's workout is decided by
/// `WatchTripDesk`, which this controller feeds and obeys.
@MainActor @Observable
final class WatchRideController {
    let receiver: WatchReceiver
    let workout: RideWorkout
    /// Saved across a relaunch, as the owner is.
    @ObservationIgnored private var link: WatchRideLink
    @ObservationIgnored private var savedLink = WatchRideLink()
    private static let linkKey = "coastal.watch.rideLink"
    /// The trip inbox and who owns the workout. Its owner is saved across a relaunch.
    @ObservationIgnored private var desk: WatchTripDesk
    @ObservationIgnored private var savedOwner: WatchWorkoutOwner?
    @ObservationIgnored private var savedNext: WatchWorkoutOwner?
    private static let ownerKey = "coastal.watch.workoutOwner"
    /// A phone start waiting for the last workout to end, saved so a kill in those seconds doesn't lose it.
    private static let nextKey = "coastal.watch.workoutNext"
    /// Wakes for the next check: a start nobody claimed, or a trip or ride gone quiet. Re-armed only when the check comes
    /// sooner; a wake before it is due finds nothing and arms again.
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var armedFor: Date?
    /// The iPhone ride this workout joined, and when it stopped recording, so its heart rate goes to that ride only.
    @ObservationIgnored private var phoneRide: Date?
    @ObservationIgnored private var phoneRideEnd: Date?
    /// Join was tapped on an old packet, and iPhone hasn't said yet whether that ride still records.
    @ObservationIgnored private var joinCheck: WatchJoinCheck?
    @ObservationIgnored private var feels = WatchNavFeels()
    /// Takes "Arrived" off the Watch again.
    @ObservationIgnored private var farewell: Task<Void, Never>?

    init(receiver: WatchReceiver, workout: RideWorkout = .shared) {
        self.receiver = receiver
        self.workout = workout
        let saved = Self.load(Self.ownerKey), next = Self.load(Self.nextKey)
        desk = WatchTripDesk(owner: saved, next: next)
        savedOwner = saved
        savedNext = next
        link = UserDefaults.standard.data(forKey: Self.linkKey).flatMap { try? WatchRideLink(saved: $0) } ?? WatchRideLink()
        savedLink = link
        phoneRide = link.linkedRide
        receiver.onPacket = { [weak self] packet in self?.observe(packet) }
        receiver.onAnswer = { [weak self] packet in self?.settleJoin(packet, answer: true) }
        receiver.onNavData = { [weak self] data in self?.receive(nav: data) }
        receiver.onErase = { [weak self] in
            guard let self else { return }
            self.link = WatchRideLink()
            self.joinCheck = nil
            self.phoneRide = nil
            self.phoneRideEnd = nil
            self.desk = WatchTripDesk()
            self.savedNext = nil
            self.savedOwner = nil
            self.workout.setHealthAllowed(false)
            self.workout.clearSummary()
            UserDefaults.standard.removeObject(forKey: Self.ownerKey)
            UserDefaults.standard.removeObject(forKey: Self.nextKey)
            self.savedLink = self.link
            UserDefaults.standard.removeObject(forKey: Self.linkKey)
            self.arm()
        }
        receiver.onNavForget = { [weak self] in
            self?.desk.forgetTrip()
            self?.showNav()
        }
        receiver.onNavRefresh = { [weak self] in self?.showNav() }
        receiver.onActivated = { [weak self] in self?.reconcile() }
        workout.onEnd = { [weak self] ending in self?.workoutEnded(ending) }
        workout.onHeartRate = { [weak self] trace in self?.sendHeartRate(trace) }
        workout.onRunning = { [weak self] in self?.perform(self?.desk.running(now: .now) ?? .none) }
        workout.onRecovered = { [weak self] running in self?.recovered(running) }
        workout.onStartFailed = { [weak self] in self?.perform(self?.desk.startFailed(now: .now) ?? .none) }
        workout.setHealthAllowed(receiver.healthAllowed)
        if !receiver.healthAllowed {
            link.settle(running: false)
            phoneRide = nil
            desk.stopWorkouts()
            save()
        }
        if let settings = receiver.packet?.dashboard { workout.savesToHealth = settings.savesToHealth }
        // A start HealthKit delivered before this controller existed.
        if let configuration = WatchAppDelegate.pendingStart {
            WatchAppDelegate.pendingStart = nil
            startFromPhone(configuration)
        }
        // The silence and claim timeouts run from launch, whether or not the phone says anything.
        arm()
    }

    /// A phone ride the watch can join or end with one tap.
    func phoneRideWaiting(at time: Date) -> Bool {
        !workout.running && receiver.standingRide(at: time) != nil
    }

    private var phase: WatchWorkoutPhase {
        switch workout.phase {
        case .idle: .idle
        case .starting: .starting
        case .running: .running
        case .ending: .ending
        }
    }

    private var rideLinked: Bool { link.linkedRide != nil }

    func startRide() {
        guard receiver.setupComplete else { return }
        dropJoin()
        let standing = receiver.standingRide(at: .now)
        guard standing != nil || receiver.packet?.isCharging(at: .now) != true else { return }
        if standing == nil { receiver.send(.startRide) } else { receiver.clearCommandStatus() }
        guard receiver.healthAllowed else { return }
        // The ride in an old packet may have ended since, and no workout may begin for it.
        if let standing, receiver.packet?.isRecent(at: .now) != true {
            joinCheck = WatchJoinCheck(ride: standing, asked: .now)
            receiver.askAboutRide()
            arm()
            return
        }
        beginWorkout(joining: standing == nil ? nil : receiver.packet)
    }

    private func beginWorkout(joining joined: WatchPacket?) {
        phoneRide = joined?.rideStart
        phoneRideEnd = nil
        link.settle(running: false)
        if let joined { link.join(joined) }
        // The rider's own workout: no trip holds it.
        desk.riderStart(now: .now)
        save()
        arm()
        start(joining: joined)
    }

    /// Its "Waiting for iPhone…" goes with it.
    private func dropJoin() {
        guard joinCheck != nil else { return }
        joinCheck = nil
        receiver.clearCommandStatus()
    }

    private func settleJoin(_ packet: WatchPacket, answer: Bool) {
        guard let result = joinCheck?.result(packet, answer: answer, at: .now), result != .wait else { return }
        dropJoin()
        guard result == .join, receiver.healthAllowed, phase == .idle else { return }
        beginWorkout(joining: packet)
    }

    /// The phone ride may end while Health authorizes and collection begins. The workout then ends with it.
    private func start(joining packet: WatchPacket?) {
        Task {
            // Only this start's workout: another trip's may be starting by now.
            guard await workout.start() else { return }
            if let packet, let ride = packet.rideStart,
               !WatchRideLink.stillWanted(ride: ride, latest: receiver.packet, joined: packet.sentAt) {
                link.workoutEnded(phoneRide: nil)
                endWorkout()
            }
        }
    }

    /// The desk hears of an end while the workout still starts, so the next trip gets its own.
    private func endWorkout(discard: Bool = false) {
        desk.ending(phase: phase)
        workout.end(discard: discard)
    }

    func endRide() {
        dropJoin()
        let phoneRide = receiver.phoneRide
        if let phoneRide {
            self.phoneRide = phoneRide
            phoneRideEnd = .now
        }
        link.workoutEnded(phoneRide: phoneRide)
        if phoneRide != nil { receiver.send(.endRide, ride: phoneRide) } else { receiver.cancelPendingStart() }
        endWorkout()
        save()
    }

    /// Called when iPhone launches the watch app for a ride or trip through HealthKit. A running workout is reused, one
    /// still ending is waited for.
    func startFromPhone(_ configuration: HKWorkoutConfiguration) {
        guard receiver.healthAllowed else { return }
        dropJoin()
        receiver.clearCommandStatus()
        let command = desk.phoneStart(now: .now, phase: phase, activity: configuration.activityType.rawValue)
        if command == .start {
            link.settle(running: false)
            phoneRide = nil
            phoneRideEnd = nil
            Task { await workout.start(configuration) }
        }
        sendAcks()
        save()
        arm()
    }

    private func receive(nav data: Data) {
        guard receiver.setupComplete || receiver.nav != nil else { return }
        let (tap, command) = desk.receive(data, now: .now, phase: phase, rideLinked: rideLinked)
        showNav()
        if let feel = feels.feel(desk.inbox.latest, tap: tap, now: .now) { receiver.play(feel) }
        perform(command)
    }

    private func showNav() {
        let last = desk.inbox.farewell(at: .now)
        receiver.show(desk.showing(at: .now) ?? last)
        farewell?.cancel()
        farewell = last.map { last in
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(1, last.sentAt.addingTimeInterval(WatchNav.farewellFor + 1).timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                self?.showNav()
            }
        }
    }

    private func observe(_ packet: WatchPacket) {
        workout.setHealthAllowed(receiver.healthAllowed)
        guard receiver.healthAllowed else {
            link = WatchRideLink()
            dropJoin()
            phoneRide = nil
            phoneRideEnd = nil
            desk.stopWorkouts()
            save()
            arm()
            return
        }
        workout.savesToHealth = packet.dashboard.savesToHealth
        // A workout still starting counts: the ride joins it rather than starting a second.
        let action = link.observe(packet, at: .now, workoutRunning: phase != .idle, foreground: receiver.foreground)
        // The ride this workout joined, from the link alone, never from an old context's packet.
        if let ride = link.linkedRide {
            phoneRide = ride
            phoneRideEnd = nil
        } else if phoneRide != nil, phoneRideEnd == nil {
            phoneRideEnd = packet.sentAt
        }
        switch action {
        case .none: break
        case .startWorkout:
            guard receiver.healthAllowed else { return }
            // Joined on the Watch for the phone ride: the ride's link decides its end. Never over a trip's workout.
            guard desk.rideJoin(now: .now, phase: phase) else { break }
            dropJoin()
            save()
            start(joining: packet)
        // A ride on the way ended: a trip still holding the workout keeps it.
        case .endWorkout: perform(desk.rideEnded())
        }
        settleJoin(packet, answer: false)
        reconcile()
    }

    /// Heart rate goes once, after a saved workout, and only for the iPhone ride it joined, trimmed to that ride.
    /// Hiding heart rate on the Watch, or a Watch that hasn't heard the setting, keeps it off the iPhone.
    private func sendHeartRate(_ trace: HeartRateTrace) {
        let ride = phoneRide.map { $0...max($0, phoneRideEnd ?? .now) }
        guard let payload = WatchHeartRate.forRide(trace, ride: ride, settings: receiver.packet?.dashboard) else { return }
        receiver.send(heartRate: payload)
    }

    private func workoutEnded(_ ending: RideWorkout.Ending) {
        if ending == .system { link.workoutEnded(phoneRide: receiver.packet?.rideStart) }
        link.settle(running: false)
        phoneRide = nil
        phoneRideEnd = nil
        perform(desk.ended(now: .now))
    }

    /// The launch check for a workout to recover finished: a recovered one is reconciled with its saved owner, and
    /// with none running the saved owner is let go.
    private func recovered(_ running: Bool) {
        link.settle(running: running)
        guard running else {
            phoneRide = link.linkedRide
            perform(desk.nothingRecovered(now: .now))
            return
        }
        perform(desk.recovered(now: .now, rideLinked: rideLinked))
        // The ride may have ended, or iPhone gone quiet, while Coastal was gone.
        if let packet = receiver.packet { observe(packet) } else { reconcile() }
    }

    /// Ends a start nobody claimed, or a trip or ride workout the phone went quiet on.
    private func reconcile() {
        if let joinCheck, joinCheck.expires <= .now {
            self.joinCheck = nil
            receiver.rideUnanswered()
        }
        // A workout still starting has its own check once it runs.
        if phase != .starting, link.expire(at: .now), phase == .running { perform(desk.rideEnded()) }
        perform(desk.check(now: .now, phase: phase, rideLinked: rideLinked))
    }

    private func perform(_ command: WatchTripDesk.Command) {
        switch command {
        case .none: break
        case .start:
            guard receiver.healthAllowed else { return }
            let configuration = Self.configuration(desk.owner?.activity)
            Task { await workout.start(configuration) }
        case .end(let discard):
            endWorkout(discard: discard)
        }
        sendAcks()
        save()
        arm()
    }

    /// The phone hears whether its trip workout runs or couldn't start.
    private func sendAcks() {
        for ack in desk.takeAcks() { receiver.send(workoutAck: ack) }
    }

    /// The phone's activity for a start saved across a kill; a ride's without one. Outdoor either way.
    private static func configuration(_ activity: UInt?) -> HKWorkoutConfiguration {
        guard let activity, let type = HKWorkoutActivityType(rawValue: activity) else { return .coastalRide }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = type
        configuration.locationType = .outdoor
        return configuration
    }

    private static func load(_ key: String) -> WatchWorkoutOwner? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(WatchWorkoutOwner.self, from: $0) }
    }

    private func arm() {
        guard let due = [desk.nextCheck, link.expires, joinCheck?.expires].compactMap({ $0 }).min() else {
            timer?.cancel()
            timer = nil
            armedFor = nil
            return
        }
        if timer != nil, let armedFor, armedFor <= due { return }
        timer?.cancel()
        armedFor = due
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, due.timeIntervalSinceNow + 1)))
            guard !Task.isCancelled, let self else { return }
            self.timer = nil
            self.armedFor = nil
            self.reconcile()
        }
    }

    /// The owner goes to disk when it changes, and its last word from the phone at most once a minute. A waiting start
    /// goes whenever it changes.
    private func save() {
        if desk.next != savedNext {
            savedNext = desk.next
            if let next = desk.next, let data = try? JSONEncoder().encode(next) {
                UserDefaults.standard.set(data, forKey: Self.nextKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.nextKey)
            }
        }
        if link.differs(from: savedLink), let data = try? JSONEncoder().encode(link) {
            savedLink = link
            UserDefaults.standard.set(data, forKey: Self.linkKey)
        }
        let owner = desk.owner
        var now = owner, then = savedOwner
        now?.heard = nil
        then?.heard = nil
        let heardMoved = abs((owner?.heard ?? .distantPast).timeIntervalSince(savedOwner?.heard ?? .distantPast)) >= 60
        guard now != then || heardMoved else { return }
        savedOwner = owner
        if let owner, let data = try? JSONEncoder().encode(owner) {
            UserDefaults.standard.set(data, forKey: Self.ownerKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.ownerKey)
        }
    }
}

/// HealthKit delivers phone-started workouts and crash recovery to the app delegate.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    @MainActor static var controller: WatchRideController?
    /// A phone start that came before the controller existed. The controller takes it when it starts.
    @MainActor static var pendingStart: HKWorkoutConfiguration?

    func applicationDidFinishLaunching() {
        Task { @MainActor in RideWorkout.shared.recover() }
    }

    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in
            if let controller = Self.controller { controller.startFromPhone(workoutConfiguration) }
            else { Self.pendingStart = workoutConfiguration }
        }
    }

    func handleActiveWorkoutRecovery() {
        Task { @MainActor in RideWorkout.shared.recover() }
    }
}
