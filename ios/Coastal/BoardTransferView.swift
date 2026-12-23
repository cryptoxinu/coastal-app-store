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
            Text("Move the saved look, setup and ride history to this board. Controls will stay locked.")
        }
    }
}

struct TransferBoardButton: View {
    let session: BoardSession
    @State private var choosing = false
    @State private var previous: BoardProfile?
    @State private var link = UUID()

    var body: some View {
        if !session.transferCandidates.isEmpty {
            Button {
                link = session.linkID
                choosing = true
            } label: {
                Label("Same board, new controller", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(!session.canTransfer)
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
                Text("Move the saved look, setup and ride history to the connected board. Controls will stay locked.")
            }
            if !session.canTransfer {
                Text(session.prefs.profile.hasCustomSettings
                     ? "Choose a new controller without custom settings to keep both boards’ changes."
                     : "Connect the new controller and finish any ride first.")
                    .font(.footnote).foregroundStyle(Color.quiet)
            }
        }
    }
}
