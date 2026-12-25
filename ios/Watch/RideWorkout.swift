@preconcurrency import HealthKit
import Observation
import OSLog

/// A skateboarding workout keeps Coastal running with the wrist down, so live readings from
/// iPhone keep arriving and Always On can update about once a second.
/// Starting a workout session needs permission to save workouts. Heart rate and energy are optional.
@MainActor @Observable
final class RideWorkout: NSObject {
    static let shared = RideWorkout()

    enum Phase: Equatable {
        case idle, starting, running, ending
    }

    enum Ending {
        /// The rider ended it on the watch.
        case rider
        /// watchOS ended or failed it, or another workout took over.
        case system
    }

    private(set) var phase = Phase.idle
    private(set) var startDate: Date?
    private(set) var heartRate: Double?
    private(set) var energy: Double?
    /// A short reason when the last start failed or watchOS ended the workout.
    private(set) var problem: String?
    private(set) var healthDenied = false
    /// Shown on the Ride page after a ride ends, until the next one starts.
    private(set) var summary: Summary?

    func clearSummary() { summary = nil }

    struct Summary: Equatable {
        let duration: TimeInterval
        let energy: Double?
        let savedToHealth: Bool
    }
    /// Read when the workout finishes: save it to Health, or discard it.
    var savesToHealth = true
    private var healthAllowed = false
    /// Tells a start still under way that Health access or its session went, or that another start came.
    private var generation = 0

    /// End the Watch collection only. The phone can keep recording distance without a workout.
    func setHealthAllowed(_ allowed: Bool) {
        guard healthAllowed != allowed else { return }
        healthAllowed = allowed
        generation += 1
        guard !allowed else { return }
        let previous = session
        let collection = builder
        detach()
        summary = nil
        phase = .idle
        previous?.end()
        collection?.discardWorkout()
    }
    /// Called once each time a workout ends, also one asked to end before it could begin.
    @ObservationIgnored var onEnd: ((Ending) -> Void)?
    /// Called once when a saved workout ends with enough heart rate readings to keep. A discarded one shares nothing.
    @ObservationIgnored var onHeartRate: ((HeartRateTrace) -> Void)?
    /// Called once when the launch check for a workout to recover finishes: true when one runs again.
    @ObservationIgnored var onRecovered: ((Bool) -> Void)?
    /// Called each time a workout begins collecting.
    @ObservationIgnored var onRunning: (() -> Void)?
    /// Called when a start ends without a workout: Health refused, or the session failed.
    @ObservationIgnored var onStartFailed: (() -> Void)?

    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var riderEnding = false
    /// This workout ends without saving to Health: nothing claimed it.
    @ObservationIgnored private var discarding = false
    /// The workout is being saved. A session that fails meanwhile waits for that, or the workout would be lost.
    @ObservationIgnored private var finishing = false
    @ObservationIgnored private var failedWhileFinishing = false
    /// An end that came while the workout was still starting, and whether to discard it. Health's question can take
    /// minutes, and the ride may be over by then.
    @ObservationIgnored private var endWhenStarted: Bool?
    @ObservationIgnored private var recoveryChecked = false
    /// The readings the workout already delivers for the live display, kept in 5 s slots.
    /// No extra sensor or query runs for this.
    @ObservationIgnored private var recorder: HeartRateRecorder?
    private let logger = Logger(subsystem: "Coastal", category: "Workout")

    var running: Bool { phase == .running || phase == .ending }

    private static let heartRateType = HKQuantityType(.heartRate)
    private static let energyType = HKQuantityType(.activeEnergyBurned)

    /// Asks once. Returns whether workouts can be saved, which a workout session requires.
    private func authorize() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), Self.energyType]
        let read: Set<HKObjectType> = [Self.heartRateType, Self.energyType]
        do { try await store.requestAuthorization(toShare: share, read: read) }
        catch { logger.error("Health authorization failed, code \((error as NSError).code).") }
        return store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
    }

    /// True once this start's workout runs.
    @discardableResult
    func start(_ configuration: HKWorkoutConfiguration = .coastalRide) async -> Bool {
        guard healthAllowed, phase == .idle else { return false }
        generation += 1
        let attempt = generation
        phase = .starting
        endWhenStarted = nil
        problem = nil
        summary = nil
        let authorized = await authorize()
        guard attempt == generation, healthAllowed else { return false }
        guard authorized else {
            healthDenied = true
            problem = "Allow workouts in Health to record fitness data"
            phase = .idle
            onStartFailed?()
            return false
        }
        healthDenied = false
        // The ride ended while Health asked: no workout begins for it.
        guard endWhenStarted == nil else {
            endWhenStarted = nil
            phase = .idle
            onEnd?(.rider)
            return false
        }
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            attach(session, builder)
            let date = Date.now
            session.startActivity(with: date)
            try await builder.beginCollection(at: date)
            // The session may have ended or failed while collection began.
            guard self.session === session, phase == .starting else { return false }
            startDate = date
            recorder = HeartRateRecorder(start: date)
            phase = .running
            onRunning?()
            if let discard = endWhenStarted { end(discard: discard) }
            return true
        } catch {
            guard attempt == generation else { return false }
            logger.error("Workout start failed, code \((error as NSError).code).")
            session?.end()
            detach()
            problem = "Couldn’t start the workout"
            phase = .idle
            onStartFailed?()
            return false
        }
    }

    /// `discard`: end without saving to Health, as for a start nothing claimed.
    func end(discard: Bool = false) {
        if phase == .starting { endWhenStarted = discard }
        guard phase == .running, let session else { return }
        discarding = discard
        riderEnding = true
        phase = .ending
        // The session moves to stopped, then the builder finishes and the session ends.
        session.stopActivity(with: .now)
    }

    /// Restores a workout after Coastal relaunches during a ride. Apple calls the delegate's
    /// recovery method, but Coastal also checks once at launch because that callback is unreliable
    /// in SwiftUI apps.
    func recover() {
        guard healthAllowed, !recoveryChecked, phase == .idle else { return }
        recoveryChecked = true
        store.recoverActiveWorkoutSession { [weak self] session, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let session else {
                    if let error { self.logger.notice("No workout to recover, code \((error as NSError).code).") }
                    if self.phase == .idle { self.onRecovered?(false) }
                    return
                }
                guard self.healthAllowed else { session.end(); return }
                guard self.phase == .idle else { return }
                self.attach(session, session.associatedWorkoutBuilder())
                self.startDate = session.startDate ?? .now
                // Readings from before the relaunch were in memory and are gone: partial data.
                self.recorder = HeartRateRecorder(start: self.startDate ?? .now)
                switch session.state {
                case .stopped:
                    // Coastal quit between stopping and ending: finish saving now.
                    self.riderEnding = true
                    self.phase = .ending
                    Task { await self.finish(at: session.endDate ?? .now) }
                case .ended:
                    self.detach()
                    self.onRecovered?(false)
                default:
                    self.phase = .running
                    self.onRecovered?(true)
                }
            }
        }
    }

    private func attach(_ session: HKWorkoutSession, _ builder: HKLiveWorkoutBuilder) {
        self.session = session
        self.builder = builder
        session.delegate = self
        builder.delegate = self
    }

    private func detach() {
        session?.delegate = nil
        builder?.delegate = nil
        session = nil
        builder = nil
        startDate = nil
        heartRate = nil
        energy = nil
        riderEnding = false
        discarding = false
        finishing = false
        failedWhileFinishing = false
        recorder = nil
    }

    /// Hands the heart rate of a saved workout over once. A discarded or failed one shares nothing.
    private func deliverHeartRate(saved: Bool) {
        guard let trace = recorder?.trace else { return }
        recorder = nil
        if saved { onHeartRate?(trace) }
    }

    private func finish(at date: Date) async {
        guard let builder, let session, !finishing else { return }
        finishing = true
        var saved = false
        do {
            try await builder.endCollection(at: date)
            guard healthAllowed, self.session === session else { return }
            if savesToHealth, !discarding {
                _ = try await builder.finishWorkout()
                saved = true
            } else { builder.discardWorkout() }
        } catch {
            logger.error("Workout save failed, code \((error as NSError).code).")
        }
        guard healthAllowed, self.session === session else { return }
        deliverHeartRate(saved: saved)
        if let startDate {
            summary = Summary(duration: date.timeIntervalSince(startDate), energy: energy, savedToHealth: saved)
        }
        finishing = false
        // A failed session may never say that it ended.
        if failedWhileFinishing { ended(at: date) } else { session.end() }
    }

    private func ended(at date: Date) {
        guard phase != .idle else { return }
        let reason: Ending = riderEnding ? .rider : .system
        if reason == .system { problem = "Workout ended" }
        // Ended without finishing, so not saved: its readings go.
        deliverHeartRate(saved: false)
        detach()
        // A start still waiting on this session fails unseen: the next one may be under way.
        generation += 1
        phase = .idle
        onEnd?(reason)
    }

    private func update(_ statistics: HKStatistics?) {
        guard let statistics else { return }
        switch statistics.quantityType {
        case Self.heartRateType:
            heartRate = statistics.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
            if let heartRate, let date = statistics.mostRecentQuantityDateInterval()?.start {
                recorder?.add(heartRate, at: date)
            }
        case Self.energyType:
            energy = statistics.sumQuantity()?.doubleValue(for: .kilocalorie())
        default:
            break
        }
    }
}

extension RideWorkout: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor [weak self] in
            guard let self, workoutSession === self.session else { return }
            switch toState {
            case .stopped:
                await self.finish(at: date)
            case .ended:
                if self.finishing { self.failedWhileFinishing = true } else { self.ended(at: date) }
            default:
                break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let code = (error as NSError).code
        Task { @MainActor [weak self] in
            guard let self, workoutSession === self.session else { return }
            self.logger.error("Workout failed, code \(code).")
            guard !self.finishing else {
                self.failedWhileFinishing = true
                return
            }
            self.riderEnding = false
            if workoutSession.state == .running { workoutSession.stopActivity(with: .now) }
            else { self.ended(at: .now) }
        }
    }
}

extension RideWorkout: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let types = collectedTypes.compactMap { $0 as? HKQuantityType }
        Task { @MainActor [weak self] in
            guard let self, self.healthAllowed, workoutBuilder === self.builder else { return }
            for type in types { self.update(workoutBuilder.statistics(for: type)) }
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}

#if DEBUG && targetEnvironment(simulator)
extension RideWorkout {
    /// Screenshot fixture: a ride 12 minutes in. Simulator debug builds only.
    func simulateRide() {
        startDate = .now.addingTimeInterval(-754)
        heartRate = 128
        energy = 96
        phase = .running
    }

    func simulateSummary() {
        summary = Summary(duration: 754, energy: 96, savedToHealth: true)
    }
}
#endif
