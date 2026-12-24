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

    /// The largest text needs the whole screen, so the picture goes and the buttons scroll with the page.
    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !large {
                    BoardArtwork(setup: p.setup, underside: false, look: p.profile.look, color: p.activeSetup?.color ?? .charcoal)
                        .frame(height: 180).frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                Text("Check your board")
                    .font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(kept)
                model
                Text(consequence).foregroundStyle(Color.quiet)
                links
                if large { buttons }
            }.fixedSize(horizontal: false, vertical: true).padding(20)
        }
        .coversStatusBar()
        .safeAreaInset(edge: .bottom) {
            if !large { buttons.padding(.horizontal, 20).padding(.top, 10).background(Color.road) }
        }
        .background(Color.road.ignoresSafeArea())
        .sheet(isPresented: $guide) {
            PairingGuide(guide: session.pairingSteps) {
                guide = false
                connect(pairing: true)
            }
            .sessionAlerts(session)
        }
    }

    private var links: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { guide = true } label: { Text("How to pair").tapArea() }
            if !others.isEmpty {
                Menu {
                    ForEach(others) { other in
                        Button(other.title) { if let id = other.peripheral { session.selectBoard(id) } }
                    }
                } label: { Text("Use another board").multilineTextAlignment(.leading).tapArea() }
            }
        }.font(.headline).foregroundStyle(Color.ember)
    }

    private var buttons: some View {
        VStack(spacing: 0) {
            Button { connect(pairing: false) } label: { Text("Connect").primaryAction() }
                .buttonStyle(.plain).accessibilityIdentifier("checkConnect")
            Button {
                done()
                session.checkBoardLater()
            } label: { Text("Not now").font(.headline).foregroundStyle(Color.quiet).frame(maxWidth: .infinity).tapArea() }
                .accessibilityHint("Opens Coastal without connecting.")
        }
    }

    private var kept: String {
        let boards = others.isEmpty ? "board" : "boards"
        let rides = p.rides.isEmpty ? " and wheels" : ", wheels and \(p.rides.count) \(p.rides.count == 1 ? "ride" : "rides")"
        return "Coastal was updated. Your \(boards)\(rides) are still here. Is this the one you ride? Turn it on, keep it close and tap Connect."
    }

    private var consequence: String {
        let choice = "Not your board? Tap Change and pick yours. A swapped part can make a board report another model. Your saved rides stay the same."
        // Stock parts follow the model, and a trip ends when the parts under it change.
        return p.activeSetup == nil ? choice + " Changing the model can change distances and restarts your trip count." : choice
    }

    private var model: some View {
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return Menu {
            Picker("Model", selection: Binding(get: { board.model }, set: { session.prefs.pick($0) })) {
                ForEach(BoardModel.allCases) { Text($0.name).tag(BoardModel?.some($0)) }
            }
        } label: {
            layout {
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
