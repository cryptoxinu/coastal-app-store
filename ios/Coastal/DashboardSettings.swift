import PhotosUI
import SwiftUI

struct DashboardSettings: View {
    @Bindable var session: BoardSession
    @State private var pick: PhotosPickerItem?
    @State private var loading = false
    @State private var photoFailed = false
    private var p: Preferences { session.prefs }

    var body: some View {
        Section {
            choice("Stock", detail: "As it came from Boosted", .stock)
            if p.shownModel?.shape == .mini {
                choice("Orange camo", detail: "Special look, drawn for Coastal", .finish(.orangeCamo))
            }
            PhotosPicker(selection: $pick, matching: .images) {
                HStack {
                    Text(p.profile.look.photoID == nil ? "Choose a photo" : "Replace photo").foregroundStyle(Color.ink)
                    Spacer()
                    if loading { ProgressView() }
                    else if p.profile.look.photoID != nil { Image(systemName: "checkmark").foregroundStyle(Color.ember) }
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("boardPhoto")
            if photoFailed { Text("Couldn’t open the photo. Try another one.").foregroundStyle(Color.caution) }
            Toggle("Show underside first", isOn: $session.prefs.profile.underneath)
        } header: { Text("Look") } footer: { Text("Changes the pictures in Coastal and its widgets, never the board.") }
        .disabled(loading)
        .onChange(of: pick) { _, item in
            guard let item else { return }
            let board = p.selected
            loading = true
            Task { await use(item, board: board) }
        }
    }

    /// Shows the look on the rider's own wheels, so the choice is made by eye.
    private func choice(_ title: String, detail: String, _ look: BoardLook) -> some View {
        Button { choose(look) } label: {
            HStack(spacing: 12) {
                BoardArtwork(setup: p.setup, underside: look != .stock, look: look, color: p.activeSetup?.color ?? .charcoal)
                    .frame(width: 84, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.ink)
                    Text(detail).font(.footnote).foregroundStyle(Color.quiet)
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if p.profile.look == look { Image(systemName: "checkmark").foregroundStyle(Color.ember) }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(title).accessibilityValue(detail)
        .accessibilityAddTraits(p.profile.look == look ? .isSelected : [])
    }

    private func choose(_ look: BoardLook) {
        let old = p.profile.look.photoID
        session.prefs.profile.look = look
        session.prefs.profile.underneath = look == .finish(.orangeCamo)
        if let old { BoardPhoto.remove(old) }
    }

    private func use(_ item: PhotosPickerItem, board: UUID) async {
        defer { loading = false; pick = nil }
        let id = UUID()
        let generation = BoardPhoto.generation, demo = session.demo
        guard let data = try? await item.loadTransferable(type: Data.self),
              generation == BoardPhoto.generation, await BoardPhoto.set(data, id: id, temporary: demo) else { photoFailed = true; return }
        guard board == p.selected, demo == session.demo else { BoardPhoto.remove(id); return }
        photoFailed = false
        choose(.photo(id))
    }
}
