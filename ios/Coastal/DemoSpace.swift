import Foundation
import Observation

/// What a rider can change in the demo besides the board: Plan's places and learning, and Board's layout. The demo is
/// temporary, so none of it may reach the saved ones. Made when a demo starts and dropped when it ends.
@MainActor @Observable
final class DemoSpace {
    let plan: PlanModel
    /// Starts as the rider's own layout.
    var dashboard: Data
    @ObservationIgnored private let promises: PromiseKeeper

    /// `defaults` must not be the app's own: Plan keeps recent places on disk only for those.
    init(session: BoardSession, trips: TripSession, dashboard: Data, defaults: UserDefaults, planner: TripPlanner = .forLaunch) {
        plan = PlanModel(planner: planner, defaults: defaults)
        self.dashboard = dashboard
        promises = PromiseKeeper(plan: plan, trips: trips, session: session)
        promises.start()
    }

    /// Empty storage for a new demo.
    static func storage() -> UserDefaults? {
        let defaults = UserDefaults(suiteName: RiderData.trial)
        defaults?.removePersistentDomain(forName: RiderData.trial)
        return defaults
    }
}
