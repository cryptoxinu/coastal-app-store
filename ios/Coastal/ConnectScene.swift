import SwiftUI

/// What the connect screen shows, read from the session. Nothing here changes a scan, a link or a deadline.
struct ConnectInfo {
    struct Found: Identifiable {
        let id: UUID
        let name: String
        let setup: Setup
        let look: BoardLook
        let hints: [String]
        let rssi: Int?
    }

    var status: BoardStatus
    var saved = false
    var line: String?
    var found: [Found] = []
    /// A sample stands still, so its picture is always the same.
    var still = false

    /// The board isn't here, and the rider has something to do about it.
    var failed: Bool {
        switch status {
        case .bluetoothOff, .noPermission, .noBluetooth, .notFound, .noReply, .unsupported, .pairAgain, .pairingHelp: true
        default: false
        }
    }

    var signal: BoardStage.Signal {
        switch status {
        case .searching, .looking: .spreading
        case .pairingPrompt, .connecting: .closed
        default: .none
        }
    }

    var light: Double {
        if failed { return 0.3 }
        return signal == .none ? 1 : 0.75
    }

    enum Extra: Equatable { case cancel, scanAgain, findAnother, guide }

    /// The quiet choices under the main action.
    var extras: [Extra] {
        switch status {
        case .newRider, .disconnected, .notFound: [.guide]
        case .choosing: [.scanAgain, .cancel]
        case .searching, .pairingPrompt, .connecting: [.cancel]
        case .looking: [.findAnother, .guide]
        default: []
        }
    }

    static func line(for status: BoardStatus, longWait: Bool, found: Int, unsupported: [String]) -> String? {
        if longWait { return "Close other board apps and disconnect other phones." }
        // Another board nearby that Coastal can't use matters only once the search has found nothing else.
        if !unsupported.isEmpty, status == .notFound || status == .unsupported { return unsupported.joined(separator: " ") }
        if status == .newRider { return "Turn it on and keep it close." }
        if status == .choosing, found > 1 { return "Not sure? Move away from other boards." }
        return status.line
    }
}

extension ConnectInfo {
    @MainActor init(_ session: BoardSession) {
        #if DEBUG && targetEnvironment(simulator)
        if let sample = Self.sample() { self = sample; return }
        #endif
        let prefs = session.prefs
        self.init(status: session.status)
        saved = session.savedID != nil
        line = Self.line(for: status, longWait: session.longWait, found: session.nearby.count, unsupported: session.unsupportedBoards)
        found = session.nearby.map { item in
            let twins = session.nearby.filter { $0.name == item.name }.count > 1
            let known = prefs.profiles.first { $0.peripheral == item.id }
            return Found(id: item.id, name: twins ? "\(item.name) · \(item.id.uuidString.suffix(4))" : item.name,
                         setup: Setup(model: known?.model), look: known?.look ?? .stock,
                         hints: session.candidateHints(item), rssi: item.rssi)
        }
    }
}

/// How near a found board is, in words. A reading that hovers around the limit doesn't flip the word back and forth.
enum BoardDistance {
    static func close(_ rssi: Int?, before: Bool?) -> Bool? {
        // iOS reports 127 when it has no reading.
        guard let rssi, rssi < 0 else { return nil }
        return rssi >= (before == true ? -72 : -65)
    }

    static func words(_ close: Bool?) -> String? { close.map { $0 ? "Close" : "Farther away" } }
}

/// One place for the whole connection. The board stays where it is, and what it needs changes under it.
struct ConnectScene: View {
    let session: BoardSession
    /// A sheet or another screen is in front.
    let covered: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @State private var visible = false
    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        let info = ConnectInfo(session)
        let moving = visible && !covered && scene == .active && !reduceMotion && !info.still
        VStack(spacing: 20) {
            // At the largest text a saved board's header or a list of boards needs the picture's room for its words.
            // Each board in a list has its own picture.
            if info.found.count < 2, !large || (!info.saved && info.found.isEmpty) { stage(info, moving: moving) }
            VStack(spacing: 8) {
                if let title = info.status.title {
                    // One long word shrinks at the largest text instead of splitting.
                    Text(title).font(.system(.title, design: .rounded, weight: .bold))
                        .lineLimit(title.contains(" ") ? nil : 1).minimumScaleFactor(0.6)
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("statusTitle")
                }
                if info.status == .searching {
                    PowerPress(moving: moving, size: large ? 96 : 68).padding(.vertical, 12)
                }
                if let line = info.line { Text(line).foregroundStyle(info.status == .searching ? Color.ink : Color.quiet) }
            }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            ForEach(info.found) { board in FoundBoard(board: board) { session.pair(board.id) } }
            if info.saved, info.found.isEmpty { LastCharge(session: session) }
        }
        .frame(maxWidth: .infinity)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }

    /// Before any board, it is the one from the welcome screen.
    private func stage(_ info: ConnectInfo, moving: Bool) -> some View {
        let p = session.prefs
        return BoardStage(setup: p.setup.model == nil && !info.saved ? Setup(model: .miniS) : p.setup, look: p.profile.look,
                          color: p.activeSetup?.color ?? .charcoal, underside: p.profile.underneath,
                          light: info.light, signal: info.signal, moving: moving)
            // Its size comes from the width, which no button or message changes, so nothing jumps between states.
            .aspectRatio(large ? 2.4 : 1.5, contentMode: .fit).frame(maxWidth: 420)
            .scaleEffect(visible || reduceMotion ? 1 : 0.88)
            .animation(.easeOut(duration: 0.45), value: visible)
    }
}

/// The main action and the quiet ones, where Start ride is once the board connects.
struct ConnectActions: View {
    let session: BoardSession
    let perform: (BoardStatus.Action) -> Void
    let showGuide: () -> Void

    var body: some View {
        let info = ConnectInfo(session)
        VStack(spacing: 0) {
            if let action = info.status.action, action != .cancel {
                Button { perform(action) } label: { Text(info.status.actionTitle ?? action.title).primaryAction() }
            }
            ForEach(info.extras, id: \.self) { extra in
                switch extra {
                case .cancel: quiet("Cancel") { perform(.cancel) }
                case .scanAgain: quiet("Scan again") { session.scan() }
                case .findAnother: quiet("Find another board") { session.scan() }
                case .guide: quiet("How to pair", showGuide)
                }
            }
        }
        .multilineTextAlignment(.center)
        .buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 8).background(Color.road)
    }

    private func quiet(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).quietAction() }
    }
}

/// A board in range. The whole row connects to it.
private struct FoundBoard: View {
    let board: ConnectInfo.Found
    let connect: () -> Void
    @State private var close: Bool?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var note: String {
        (board.hints + [BoardDistance.words(close ?? BoardDistance.close(board.rssi, before: nil))].compactMap { $0 }).joined(separator: " · ")
    }

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 16))
        Button(action: connect) {
            layout {
                BoardArtwork(setup: board.setup, underside: false, look: board.look).frame(width: 96, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(board.name).font(.headline).foregroundStyle(Color.ink)
                    if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(Color.quiet) }
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.panel().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Connect to \(board.name)")
        .accessibilityValue(note)
        .accessibilityIdentifier("connectBoard")
        .onChange(of: board.rssi, initial: true) { _, rssi in close = BoardDistance.close(rssi, before: close) }
    }
}

/// What the saved board had left when Coastal last read it.
private struct LastCharge: View {
    let session: BoardSession

    var body: some View {
        if let last = session.lastReading {
            VStack(spacing: 4) {
                (Text("\(last.battery)%").fontWeight(.semibold).monospacedDigit() + Text(" · ") + Text(last.date, format: .relative(presentation: .named)))
                    .accessibilityLabel("Last battery reading")
                    .accessibilityValue("\(last.battery) percent, " + last.date.formatted(.relative(presentation: .named)))
                    .accessibilityIdentifier("lastReading")
                if let away = session.shownRange, !away.live {
                    let left = "≈\(session.prefs.number(away.estimate.shown)) \(session.prefs.unit) left at last reading"
                    Text(left).accessibilityLabel(left.spokenFigure).accessibilityIdentifier("offlineRange")
                }
            }.font(.subheadline).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
extension ConnectInfo {
    /// `-connect-sample searching` holds one state for its picture. No radio is involved.
    static func sample(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> Self? {
        guard let flag = arguments.firstIndex(of: "-connect-sample"), arguments.indices.contains(flag + 1),
              let status = samples[arguments[flag + 1]] else { return nil }
        var info = Self(status: status, still: true)
        if status == .choosing {
            info.found = [
                Found(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "Boosted board", setup: Setup(model: .miniX), look: .stock, hints: ["Saved"], rssi: -50),
                Found(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "The long way home longboard", setup: Setup(model: .stealth), look: .stock, hints: [], rssi: -88)
            ]
        }
        info.line = line(for: status, longWait: false, found: info.found.count, unsupported: [])
        return info
    }

    static let samples: [String: BoardStatus] = [
        "ready": .newRider, "searching": .searching, "found": .choosing, "prompt": .pairingPrompt, "connecting": .connecting,
        "not-found": .notFound, "no-reply": .noReply, "unsupported": .unsupported, "pairing-help": .pairingHelp,
        "bluetooth-off": .bluetoothOff, "no-permission": .noPermission
    ]
}
#endif
