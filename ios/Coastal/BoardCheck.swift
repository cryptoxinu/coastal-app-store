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
    /// The model the rider picked, until they confirm what changes with it.
    @State private var picked: BoardModel?
    private var p: Preferences { session.prefs }
    private var board: BoardProfile { p.profile }
    private var others: [BoardProfile] { p.profiles.filter { $0.peripheral != nil && $0.id != p.selected } }

    /// The largest text needs the whole screen, so the picture goes.
    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        ActionScreen {
            if !large {
                BoardStage(setup: p.setup, look: p.profile.look, color: p.activeSetup?.color ?? .charcoal)
                    .containerRelativeFrame(.vertical) { height, _ in min(300, height * 0.5) }.frame(maxWidth: .infinity)
            }
            Text("Is this your board?")
                .font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            model
        } actions: {
            Button {
                done()
                session.boardChecked()
            } label: { Text("Connect").primaryAction() }
                .buttonStyle(.plain).accessibilityIdentifier("checkConnect")
            Button {
                done()
                session.checkBoardLater()
            } label: { Text("Not now").quietAction() }
                .buttonStyle(.plain).accessibilityHint("Opens Coastal without connecting.")
        }
        .alert(picked.map { "Change to \($0.name)?" } ?? "", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }),
               presenting: picked) { model in
            Button("Change model") { session.prefs.pick(model) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Distances can change and your trip count restarts. Saved rides stay the same.")
        }
    }

    /// Stock parts follow the model, and a trip ends when the parts under it change. The rider's own wheels don't.
    private func pick(_ model: BoardModel?) {
        guard model != board.model else { return }
        if p.activeSetup == nil { picked = model } else { session.prefs.pick(model) }
    }

    private var model: some View {
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return Menu {
            Picker("Model", selection: Binding(get: { board.model }, set: { pick($0) })) {
                ForEach(BoardModel.allCases) { Text($0.name).tag(BoardModel?.some($0)) }
            }
            if !others.isEmpty {
                Section("Use another board") {
                    ForEach(others) { other in
                        Button(other.title) { if let id = other.peripheral { session.selectBoard(id) } }
                    }
                }
            }
        } label: {
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(board.title).font(.headline).foregroundStyle(Color.ink)
                    Text(note).font(.subheadline).foregroundStyle(Color.quiet)
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Text("Change").font(.headline).foregroundStyle(Color.ink)
            }.panel()
        }
        .accessibilityLabel("\(board.title). \(note)")
        .accessibilityHint(others.isEmpty ? "Changes the model." : "Changes the model or board.")
        .accessibilityIdentifier("checkModel")
    }

    private var note: String {
        guard let model = board.model else { return "Choose the model" }
        let named = board.title == model.name ? "" : model.name + " · "
        guard board.override != nil else { return named + "Reported by the board" }
        return named + (board.reported.map { "Your pick · board reports \($0.shortName)" } ?? "Your pick")
    }
}
