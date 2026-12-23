import SwiftUI

extension Preferences {
    /// The board a rider says they have. A swapped controller reports its own model, so what it reports is kept too.
    mutating func pick(_ model: BoardModel?) {
        setModel(model == profile.reported ? nil : model, reported: false)
    }
}

/// Shown once for each board saved by an earlier version, before Coastal connects to it.
struct BoardCheck: View {
    let session: BoardSession
    let done: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var guide = false
    private var p: Preferences { session.prefs }
    private var board: BoardProfile { p.profile }
    private var others: [BoardProfile] { p.profiles.filter { $0.peripheral != nil && $0.id != p.selected } }

    private func connect(pairing: Bool) {
        done()
        session.boardChecked(pairing: pairing)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                BoardArtwork(setup: p.setup, underside: false, look: p.profile.look, color: p.activeSetup?.color ?? .charcoal)
                    .frame(height: typeSize.isAccessibilitySize ? 120 : 180).frame(maxWidth: .infinity).accessibilityHidden(true)
                Text("Check your board")
                    .font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(kept)
                model
                Text(consequence).foregroundStyle(Color.quiet)
                Button { guide = true } label: { Text("How to pair").font(.headline).foregroundStyle(Color.ember).tapArea() }
                if !others.isEmpty {
                    Menu {
                        ForEach(others) { other in
                            Button(other.title) { if let id = other.peripheral { session.selectBoard(id) } }
                        }
                    } label: { Text("Use another board").font(.headline).foregroundStyle(Color.ember).tapArea() }
                }
                Button {
                    done()
                    session.checkBoardLater()
                } label: { Text("Not now").font(.headline).foregroundStyle(Color.quiet).tapArea() }
                    .accessibilityHint("Opens Coastal without connecting.")
            }.fixedSize(horizontal: false, vertical: true).padding(20)
        }
        .coversStatusBar()
        .safeAreaInset(edge: .bottom) {
            Button { connect(pairing: false) } label: { Text("Connect").primaryAction() }
                .buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 10).background(.ultraThinMaterial)
                .accessibilityIdentifier("checkConnect")
        }
        .background(Color.road.ignoresSafeArea())
        .sheet(isPresented: $guide) {
            PairingGuide(guide: session.pairingSteps) {
                guide = false
                connect(pairing: true)
            }
        }
    }

    private var kept: String {
        let boards = others.isEmpty ? "board" : "boards"
        let rides = p.rides.isEmpty ? " and wheels" : ", wheels and \(p.rides.count) \(p.rides.count == 1 ? "ride" : "rides")"
        return "Coastal kept your \(boards)\(rides). Turn this one on and keep it close."
    }

    private var consequence: String {
        let choice = "If you changed the controller, the board may report another model. Choose the one you ride. Your board and saved rides stay as they are."
        // Stock parts follow the model, and a trip ends when the parts under it change.
        return p.activeSetup == nil ? choice + " On stock wheels, another model can change distances and restart the trip." : choice
    }

    private var model: some View {
        Menu {
            Picker("Model", selection: Binding(get: { board.model }, set: { session.prefs.pick($0) })) {
                ForEach(BoardModel.allCases) { Text($0.name).tag(BoardModel?.some($0)) }
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(board.title).font(.headline).foregroundStyle(Color.ink)
                    Text(note).font(.subheadline).foregroundStyle(Color.quiet)
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Text("Change").font(.headline).foregroundStyle(Color.ember)
            }.panel()
        }
        .accessibilityLabel("\(board.title). \(note)")
        .accessibilityHint("Changes the model.")
        .accessibilityIdentifier("checkModel")
    }

    private var note: String {
        guard let model = board.model else { return "Choose the model" }
        let named = board.title == model.name ? "" : model.name + " · "
        guard board.override != nil else { return named + "Reported by the board" }
        return named + (board.reported.map { "Your pick · board reports \($0.shortName)" } ?? "Your pick")
    }
}
