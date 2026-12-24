import SwiftUI

struct BoardMatchPrompt: ViewModifier {
    let session: BoardSession
    @State private var dismissed: UUID?

    func body(content: Content) -> some View {
        let match = session.matchingBoard
        let link = session.linkID
        content.alert("Is this \(match?.title ?? "your board")?", isPresented: Binding(
            get: { match != nil && dismissed != link && session.message == nil },
            set: { if !$0 { dismissed = link } }
        ), presenting: match) { previous in
            Button("Yes") { session.transferBoard(previous.id, on: link) }
            Button("No, it’s another board", role: .cancel) {
                session.declineTransfer(previous.id, on: link)
                dismissed = link
            }
        } message: { _ in
            Text("Its look, setup and rides move to this board. Controls stay locked.")
        }
    }
}

struct TransferBoardButton: View {
    let session: BoardSession
    @State private var choosing = false
    @State private var previous: BoardProfile?
    @State private var blocked = false
    @State private var link = UUID()

    var body: some View {
        if !session.transferCandidates.isEmpty {
            Button {
                guard session.canTransfer else { blocked = true; return }
                link = session.linkID
                choosing = true
            } label: { Text("Same board, new controller") }
            .tint(Color.ink)
            .alert("Can’t move a board yet", isPresented: $blocked) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(session.prefs.profile.hasCustomSettings
                     ? "The current board has its own settings. Use a new controller without any, so both boards keep theirs."
                     : "Connect the new controller and finish any ride first.")
            }
            .confirmationDialog("Which saved board is this?", isPresented: $choosing, titleVisibility: .visible) {
                ForEach(session.transferCandidates) { board in
                    Button(board.title) { previous = board }
                }
            }
            .alert("Is this \(previous?.title ?? "your board")?", isPresented: Binding(
                get: { previous != nil }, set: { if !$0 { previous = nil } }
            ), presenting: previous) { board in
                Button("Yes") { session.transferBoard(board.id, on: link) }
                Button("No, it’s another board", role: .cancel) {}
            } message: { _ in
                Text("Its look, setup and rides move to the connected board. Controls stay locked.")
            }
        }
    }
}
