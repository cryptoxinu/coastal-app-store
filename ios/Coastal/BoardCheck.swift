import SwiftUI

extension Preferences {
    /// The board a rider says they have. A swapped controller reports its own model, so what it reports is kept too.
    mutating func pick(_ model: BoardModel?, for id: UUID) {
        guard let board = profiles.first(where: { $0.id == id }) else { return }
        let shown = selected
        selected = id
        setModel(model == board.reported ? nil : model, reported: false)
        selected = shown
    }

    mutating func boardsChecked() {
        for index in profiles.indices where profiles[index].peripheral != nil { profiles[index].checked = true }
    }
}

/// Shown once for boards saved by an earlier version, before Coastal connects to one.
struct BoardCheck: View {
    @Bindable var session: BoardSession
    let connect: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var guide = false
    private var p: Preferences { session.prefs }
    private var saved: [BoardProfile] {
        let boards = p.profiles.filter { $0.peripheral != nil }
        return boards.filter { $0.id == p.selected } + boards.filter { $0.id != p.selected }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                BoardArtwork(setup: p.setup, underside: false, look: p.profile.look, color: p.activeSetup?.color ?? .charcoal)
                    .frame(height: typeSize.isAccessibilitySize ? 120 : 180).frame(maxWidth: .infinity).accessibilityHidden(true)
                Text(saved.count > 1 ? "Check your boards" : "Check your board")
                    .font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(kept)
                ForEach(saved) { row($0) }
                Text("If you changed the controller, the board may report another model. Choose the one you ride. This only changes what Coastal shows.")
                    .foregroundStyle(Color.quiet)
                Button { guide = true } label: { Text("How to pair").font(.headline).foregroundStyle(Color.ember).tapArea() }
            }.fixedSize(horizontal: false, vertical: true).padding(20)
        }
        .coversStatusBar()
        .safeAreaInset(edge: .bottom) {
            Button(action: connect) { Text("Connect").primaryAction() }
                .buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 10).background(.ultraThinMaterial)
                .accessibilityIdentifier("checkConnect")
        }
        .background(Color.road.ignoresSafeArea())
        .sheet(isPresented: $guide) {
            PairingGuide(guide: session.pairingSteps) {
                guide = false
                connect()
            }
        }
    }

    private var kept: String {
        let boards = saved.count > 1 ? "boards" : "board"
        let rides = p.rides.isEmpty ? " and wheels" : ", wheels and \(p.rides.count) \(p.rides.count == 1 ? "ride" : "rides")"
        return "Coastal kept your \(boards)\(rides). Turn on the board you want to use and keep it close."
    }

    private func row(_ board: BoardProfile) -> some View {
        Menu {
            Picker("Model", selection: Binding(get: { board.model }, set: { session.prefs.pick($0, for: board.id) })) {
                ForEach(BoardModel.allCases) { Text($0.name).tag(BoardModel?.some($0)) }
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(board.title).font(.headline).foregroundStyle(Color.ink)
                    Text(note(board)).font(.subheadline).foregroundStyle(Color.quiet)
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Text("Change").font(.headline).foregroundStyle(Color.ember)
            }.panel()
        }
        .accessibilityLabel("\(board.title). \(note(board))")
        .accessibilityHint("Changes the model.")
        .accessibilityIdentifier("checkModel")
    }

    private func note(_ board: BoardProfile) -> String {
        guard let model = board.model else { return "Choose the model" }
        let named = board.title == model.name ? "" : model.name + " · "
        guard board.override != nil else { return named + "Reported by the board" }
        return named + (board.reported.map { "Your pick · board reports \($0.shortName)" } ?? "Your pick")
    }
}
