import PhotosUI
import SwiftUI

struct DashboardSettings: View {
    @Bindable var session: BoardSession
    @State private var pick: PhotosPickerItem?
    @State private var loading = false
    @State private var photoFailed = false
    private var p: Preferences { session.prefs }

    var body: some View {
        Section("Look") {
            choice("Stock", .stock)
            if p.shownModel?.shape == .mini {
                choice("Orange camo", .finish(.orangeCamo))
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
        }
        .disabled(loading)
        .onChange(of: pick) { _, item in
            guard let item else { return }
            let board = p.selected
            loading = true
            Task { await use(item, board: board) }
        }
    }

    private func choice(_ title: String, _ look: BoardLook) -> some View {
        Button { choose(look) } label: {
            HStack {
                Text(title).foregroundStyle(Color.ink)
                Spacer()
                if p.profile.look == look { Image(systemName: "checkmark").foregroundStyle(Color.ember) }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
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
