import Foundation

/// The one description of the connection. Board, Beams, modes and Garage all read this value.
enum BoardStatus: Equatable {
    case bluetoothOff, noPermission, noBluetooth
    case newRider, searching, choosing, pairingPrompt, connecting
    case looking(String), disconnected(String)
    case notFound, noReply, unsupported, pairAgain, pairingHelp
    case changed, missing, live, demo

    enum Action: Equatable {
        case openSettings, findBoard, cancel, connect, pairAgain, review, refresh

        var title: String {
            switch self {
            case .openSettings: "Open Settings"
            case .findBoard: "Connect"
            case .cancel: "Cancel"
            case .connect: "Connect"
            case .pairAgain: "Pair again"
            case .review: "Review"
            case .refresh: "Refresh"
            }
        }
    }

    var title: String? {
        switch self {
        case .bluetoothOff: "Bluetooth is off"
        case .noPermission: "Allow Bluetooth"
        case .noBluetooth: "Bluetooth unavailable"
        case .newRider: "Connect your board"
        case .searching: "Looking for your board"
        case .choosing: "Choose your board"
        case .pairingPrompt: "Tap Pair"
        case .connecting: "Connecting…"
        case .looking(let name): "Looking for \(name)…"
        case .disconnected: "Disconnected"
        case .notFound: "Board not found"
        case .noReply: "Couldn’t connect"
        case .unsupported: "Board not supported"
        case .pairAgain: "Pairing lost"
        case .pairingHelp: "Pair your board"
        case .changed: "Board changed"
        case .missing: "Some readings are missing"
        case .live, .demo: nil
        }
    }

    var line: String? {
        switch self {
        case .bluetoothOff: "Turn it on to connect."
        case .noPermission: "Coastal needs it to reach the board."
        case .noBluetooth: "This device can’t connect to a board."
        case .searching: "Quickly press the board’s power button 5 times."
        case .looking: "Turn it on and keep it close."
        case .notFound: "Turn it on, then press its power button 5 times."
        case .noReply: "Turn it on and move closer."
        case .unsupported: "Try another board."
        case .pairAgain: "The board forgot this iPhone."
        case .pairingHelp: "Couldn’t confirm the pairing."
        case .changed: "Controls are locked."
        default: nil
        }
    }

    /// What VoiceOver hears when the status changes. The screen shows a live board by its readings, not a title.
    var spoken: String? { self == .live ? "Connected" : title }

    var action: Action? {
        switch self {
        case .noPermission: .openSettings
        case .newRider, .notFound, .noReply, .unsupported: .findBoard
        case .searching, .choosing, .pairingPrompt, .connecting: .cancel
        case .disconnected: .connect
        case .pairAgain, .pairingHelp: .pairAgain
        case .changed: .review
        case .missing: .refresh
        default: nil
        }
    }

    var actionTitle: String? {
        switch self {
        case .notFound, .noReply, .unsupported: "Try again"
        case .pairingHelp: "How to pair"
        default: action?.title
        }
    }
}

extension BoardSession {
    static let gapNotice = "Reconnecting. Your ride is still recording."

    var boardName: String { prefs.boardName }

    /// Mid-ride the recording matters more than each step of the reconnection, so it is said once.
    var spokenStatus: String? { rideGap == nil ? status.spoken : Self.gapNotice }

    /// First match wins.
    var status: BoardStatus {
        if demo { return .demo }
        if state == .live {
            if boardChanged { return .changed }
            // Only the presentation changes. The missing identity still blocks every control.
            guard let missingReading else { return .live }
            if discoveryComplete, [.modeCount, .firmware].contains(missingReading),
               !discovered.contains(missingReading), board.hasLiveCharge(at: clock()) {
                return .live
            }
            return .missing
        }
        switch scanIssue {
        case .off: return .bluetoothOff
        case .permission: return .noPermission
        case .unsupported: return .noBluetooth
        case nil: break
        }
        let pairing = hold == .pairing
        switch phase {
        case .scanning: return lookingUpSavedBoard ? .looking(boardName) : (nearby.isEmpty ? .searching : .choosing)
        case .services, .fields: return waitingForPairing ? .pairingPrompt : .connecting
        case .connecting(let deadline): return deadline == nil ? .looking(boardName) : .connecting
        case .waiting: return pairing || savedID == nil || unlocking ? .connecting : .looking(boardName)
        default: break
        }
        if !nearby.isEmpty { return .choosing }
        if failure == .unsupported { return .unsupported }
        if pairing || failure == .pairing { return pairingRemoved ? .pairAgain : .pairingHelp }
        switch failure {
        case .notFound: return .notFound
        case .noReply: return .noReply
        default: return savedID == nil ? .newRider : .disconnected(boardName)
        }
    }
}

/// The one reason a control is locked, in a line the rider can act on.
enum ControlLock: Equatable {
    case offline, riding, checking, unlock, changed, missing, charging, moving, unavailable
    case modes(Int), firmware(String), untested(Field)
    /// The board reports a mode at or above its own mode count.
    case modeOutside(Int)

    var text: String {
        switch self {
        case .offline: "Not connected"
        case .riding: "Finish your ride first"
        case .checking: "Checking…"
        case .unlock: "Tap to unlock"
        case .untested(let field): field == .mode ? "Not tested on this board yet. Use the remote." : "Not tested on this board yet."
        case .changed: "Board changed"
        case .missing: "Some readings are missing"
        case .charging: "Unplug the charger first"
        case .moving: "Stop to change this"
        case .unavailable: "Not available on this board"
        case .modes(let count): "Only \(count) modes found. Controls are off."
        case .firmware(let version): "Needs firmware 2.7.0–2.7.2. This board has \(version)."
        case .modeOutside(let count): "Ride mode outside the board’s \(count) modes"
        }
    }
}

/// What the pairing guide shows. Pair again opens it for the board the status is about.
struct PairingSteps: Equatable {
    /// The picture that shows the step.
    enum Art: Equatable { case turnOn, fivePresses, pair, forget }

    struct Step: Equatable {
        let title: String
        let hint: String?
        let art: Art
    }

    /// The board dropped this iPhone, so iOS may still hold the old pairing.
    var again = false
    /// Pairing again didn't help, so the old pairing has to go first.
    var forgetFirst = false

    static let forget = Step(title: "Forget this device", hint: "In Settings > Bluetooth, tap the info button by your board.", art: .forget)

    var title: String { again ? "Pair again" : "How to pair" }

    var steps: [Step] {
        let pair = [Step(title: "Turn on the board", hint: "Leave the remote off.", art: .turnOn),
                    Step(title: "Press the power button 5 times", hint: "Quickly, until the light flashes blue.", art: .fivePresses),
                    Step(title: "Tap Connect, then Pair", hint: nil, art: .pair)]
        guard again else { return pair }
        return forgetFirst ? [Self.forget] + pair : pair + [Step(title: "Still not pairing? Forget this device", hint: Self.forget.hint, art: .forget)]
    }
}

extension BoardSession {
    /// The pairing guide's steps. Pair again always opens the recovery steps, for a saved board or one that never
    /// finished its first pairing, and a saved board that lost its pairing keeps them while Coastal scans for it.
    var pairingSteps: PairingSteps {
        let again = status == .pairAgain || (hold == .pairing && pairingRemoved && status != .unsupported)
        return PairingSteps(again: again, forgetFirst: again && forgetDeviceFirst)
    }
}
