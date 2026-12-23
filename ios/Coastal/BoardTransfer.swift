import Foundation

extension BoardProfile {
    /// A backup has a profile ID but no radio address. It isn't a disposable draft.
    var historyKey: String { peripheral?.uuidString ?? "profile:" + id.uuidString }
    var isDraft: Bool { peripheral == nil && !restored }

    var hasCustomSettings: Bool {
        !name.isEmpty || look != .stock || underneath || override != nil || activeSetup != nil ||
            reserve != 15 || !tuning.isEmpty || !startingRange.isEmpty
    }
}

extension BoardSession {
    var transferCandidates: [BoardProfile] {
        guard !demo, let savedID, prefs.profile.peripheral == savedID else { return [] }
        return prefs.profiles.filter { $0.id != prefs.selected && !$0.isDraft }
    }

    var canTransfer: Bool {
        !demo && canSwitchBoard && !historyUnavailable && !boardChanged &&
            identityReady && state == .live && trust != .inspection && !prefs.profile.hasCustomSettings
    }

    /// A motor ID suggests a match. It can never act as the rider's consent or a control record.
    var matchingBoard: BoardProfile? {
        guard canTransfer, trust == .recorded, let current = ControllerRecord(board),
              let bytes = board.values[.motorID], bytes.contains(where: { $0 != 0 }),
              bytes.contains(where: { $0 != .max }) else { return nil }
        let matches = transferCandidates.filter { candidate in
            guard let previous = prefs.controllerRecords[candidate.historyKey] else { return false }
            return previous.model == current.model && previous.motorID == current.motorID
        }
        guard matches.count == 1, let match = matches.first,
              !prefs.profile.declinedMatches.contains(match.id) else { return nil }
        return match
    }

    func declineTransfer(_ profileID: UUID, on link: UUID) {
        guard linkID == link, matchingBoard?.id == profileID else { return }
        prefs.profile.declinedMatches.insert(profileID)
    }
}

extension Preferences {
    /// Retain the rider's profile ID. Ride IDs, and thus their separate route files, stay unchanged.
    mutating func moveHistory(from original: BoardProfile, to address: UUID) {
        let old = original.historyKey
        let new = address.uuidString
        func renamed(_ source: String) -> String {
            if source == old { return new }
            return source.hasPrefix(old + "/") ? new + source.dropFirst(old.count) : source
        }

        let current = profile
        var moved = original
        moved.peripheral = address
        moved.restored = false
        moved.declinedMatches = []
        moved.reported = current.reported
        moved.checked = true
        profiles.removeAll { $0.id == current.id }
        for i in profiles.indices { profiles[i].declinedMatches.remove(current.id) }
        selected = moved.id
        profile = moved
        rides = rides.map { ride in
            var result = ride
            result.source = renamed(ride.source)
            return result
        }
        for i in balanceNotes.indices { balanceNotes[i].source = renamed(balanceNotes[i].source) }
        if let saved = mileage?.removeValue(forKey: old) { mileage?[new] = saved }
        if let date = calibrationDismissals?.removeValue(forKey: old) { calibrationDismissals?[new] = date }
        calibrationHistory = calibrationHistory?.map { change in
            guard change.board == old else { return change }
            return CalibrationChange(date: change.date, key: change.key, from: change.from, to: change.to, board: new)
        }
        if var learned = calibration {
            // A chain compares two readings from the same controller. Never bridge the swap.
            learned.chains[old] = nil
            learned.chains[new] = nil
            if let rate = learned.chargeRates?.removeValue(forKey: old) { learned.chargeRates?[new] = rate }
            for i in learned.trips.indices { learned.trips[i].source = renamed(learned.trips[i].source) }
            for i in learned.charges.indices { learned.charges[i].source = renamed(learned.charges[i].source) }
            calibration = learned
        }
        controllerRecords[old] = nil
        controllerRecords[new] = nil
    }
}
