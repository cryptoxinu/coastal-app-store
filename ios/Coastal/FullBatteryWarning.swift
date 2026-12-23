import Foundation

/// Boosted warns about downhill braking at full charge. The early warning point is Coastal’s.
enum FullBatteryWarning {
    static let threshold = 95
    static let title = "Battery nearly full"
    static let detail = "Don't ride down a hill yet. Braking puts energy back into the battery, and when it's full, braking can weaken or stop, or the board can shut off. If you aren't sure, walk down."

    static func applies(to board: Snapshot, at now: Date) -> Bool {
        guard board.hasLiveCharge(at: now), let percent = board.byte(.battery),
              board.fresh(.charging, at: now, seconds: 25), board.isCharging == false else { return false }
        return percent >= threshold
    }
}

extension BoardProfile {
    func showFullBatteryWarning(_ board: Snapshot, at now: Date) -> Bool {
        fullChargeDismissed != true && FullBatteryWarning.applies(to: board, at: now)
    }

    func shouldResetWarning(_ board: Snapshot, at now: Date) -> Bool {
        guard fullChargeDismissed == true else { return false }
        if board.fresh(.charging, at: now, seconds: 25), board.isCharging == true { return true }
        // A charge can happen while disconnected. Ignore small fluctuations near the warning point.
        guard board.hasLiveCharge(at: now), let percent = board.byte(.battery) else { return false }
        return percent < FullBatteryWarning.threshold - 5
    }
}
