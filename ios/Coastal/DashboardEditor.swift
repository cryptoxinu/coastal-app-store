import SwiftUI

struct DashboardEditor: View {
    let session: BoardSession
    @Binding var data: Data
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var saveError = false
    private var layout: DashboardLayout { .read(data) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(layout.cards, id: \.self) { card in
                        row(card)
                    }
                    .onMove { offsets, destination in
                        change { $0.move(offsets, to: destination) }
                    }
                } header: { Text("Cards") }
                    .listRowBackground(Color.surface)
                Section("Accent color") {
                    ForEach(BoardAccent.allCases, id: \.self) { accent in
                        Button { change { $0.accent = accent } } label: {
                            HStack {
                                Circle().fill(accent.color).frame(width: 24, height: 24)
                                Text(accent.rawValue.capitalized).foregroundStyle(Color.ink)
                                Spacer()
                                if layout.accent == accent { Image(systemName: "checkmark") }
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(layout.accent == accent ? .isSelected : [])
                    }
                }.listRowBackground(Color.surface)
                Section { Button("Reset") { change { $0.reset() } } }.listRowBackground(Color.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.road)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Edit Board")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .alert("Couldn’t save your Board layout.", isPresented: $saveError) { Button("OK") {} }
        }
        .tint(layout.accent.color)
        .preferredColorScheme(.dark)
    }

    private func row(_ card: BoardCard) -> some View {
        let index = layout.cards.firstIndex(of: card) ?? 0
        let up = index > 0
        let down = index + 1 < layout.cards.count
        // Beside the title the arrows leave too little room for a word at the largest text.
        let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return stack {
            Button { change { $0.toggle(card) } } label: {
                HStack {
                    Image(systemName: layout.shows(card) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(layout.shows(card) ? layout.accent.color : Color.quiet)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.title)
                        if let note = note(card) {
                            Text(note).font(.footnote).foregroundStyle(Color.quiet)
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("card-" + card.rawValue)
            .accessibilityValue(layout.shows(card) ? "Shown" : "Hidden")
            .accessibilityActions {
                if up { Button("Move up") { move(index, up: true) } }
                if down { Button("Move down") { move(index, up: false) } }
            }
            Menu {
                if up { Button("Move up") { move(index, up: true) } }
                if down { Button("Move down") { move(index, up: false) } }
            } label: {
                Image(systemName: "arrow.up.arrow.down").foregroundStyle(Color.quiet).frame(width: 44, height: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Move " + card.title)
            .accessibilityIdentifier("move-" + card.rawValue)
        }
    }

    private func note(_ card: BoardCard) -> String? {
        if card == .weather { return "For your route in Plan." }
        guard let field = card.reading else { return nil }
        if !session.connected { return card == .lights ? "Only on boards with Beams." : nil }
        guard !session.discovered.contains(field) else { return nil }
        return card == .lights ? "No Beams detected." : "This board doesn’t report \(field.label.lowercased())."
    }

    private func move(_ index: Int, up: Bool) {
        change { $0.move(IndexSet(integer: index), to: up ? index - 1 : index + 2) }
    }

    private func change(_ update: (inout DashboardLayout) -> Void) {
        var value = layout
        update(&value)
        do { data = try JSONEncoder().encode(value) }
        catch { saveError = true }
    }
}
