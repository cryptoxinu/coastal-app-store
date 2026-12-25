import SwiftUI

struct SetupEditor: View {
    @Bindable var session: BoardSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let original: WheelSetup?
    let id: UUID
    let board: UUID
    @State private var name: String
    @State private var mm: String
    @State private var teeth: String
    @State private var color: WheelColor
    @State private var confirm = false

    init(session: BoardSession, item: WheelSetup, editing: Bool) {
        self.session = session
        id = item.id
        original = editing ? item : nil
        board = session.prefs.selected
        _name = State(initialValue: item.name)
        _mm = State(initialValue: String(item.mm))
        _teeth = State(initialValue: String(item.teeth))
        _color = State(initialValue: item.color)
    }

    private var draft: WheelSetup {
        WheelSetup(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                   mm: Int(mm) ?? 0, teeth: Int(teeth) ?? 0, color: color)
    }

    private var preview: Setup {
        Setup(model: session.prefs.shownModel,
              parts: Parts(mm: min(130, max(60, draft.mm)), teeth: min(100, max(40, draft.teeth))))
    }

    /// Said only when these parts read differently from stock.
    private var comparison: String? {
        guard (60...130).contains(draft.mm), (40...100).contains(draft.teeth) else { return "Check the sizes" }
        guard preview.model != nil else { return nil }
        let difference = Int(((preview.factor - 1) * 100).rounded())
        if difference == 0 { return nil }
        return "Reads \(abs(difference))% \(difference > 0 ? "farther" : "shorter") than stock"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    HubDetail(setup: preview, color: color).frame(width: 124, height: 124)
                    if let comparison { Text(comparison).font(.headline).monospacedDigit().multilineTextAlignment(.center) }
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Setup name", text: $name)
                            .onChange(of: name) { _, value in name = String(value.prefix(32)) }
                            .autocorrectionDisabled().submitLabel(.done).frame(minHeight: 44)
                        Divider()
                        measurement("Wheels", unit: "mm", text: $mm, bounds: 60...130)
                        Divider()
                        measurement("Pulley", unit: "teeth", text: $teeth, bounds: 40...100)
                    }.panel()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Wheel color").font(.headline).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                            ForEach(WheelColor.allCases, id: \.self) { value in
                                Button { color = value } label: {
                                    Circle().fill(Color.wheel(value)).frame(width: 36, height: 36)
                                        .overlay(Circle().stroke(Color.line))
                                        .overlay {
                                            if color == value {
                                                Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                                    .foregroundStyle(Color.onEmber, Color.ink).font(.title3)
                                            }
                                        }.frame(minWidth: 44, minHeight: 44)
                                }.accessibilityLabel(value.rawValue.capitalized)
                                    .accessibilityAddTraits(color == value ? .isSelected : [])
                            }
                        }
                    }.panel()
                    if !session.canSwitchBoard { Text("Finish your ride to change setups.") }
                }.padding(20)
            }
            .background(Color.road)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(original == nil ? "New setup" : "Edit setup")
            .navigationBarTitleDisplayMode(.inline)
            .solidTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let original, original.parts != draft.parts { confirm = true } else { save() }
                    }.disabled(!draft.valid || !session.canSwitchBoard || board != session.prefs.selected)
                        .accessibilityHint(draft.name.isEmpty ? "Name the setup first." : "")
                }
            }
            .confirmationDialog("Change these parts on every board?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Save changes") { save() }
            } message: { Text("Its distance adjustment and starting range reset. Saved rides don’t change.") }
        }
    }

    private func save() {
        guard board == session.prefs.selected, session.canSwitchBoard, draft.valid else { return }
        session.prefs.saveSetup(draft, select: original == nil)
        dismiss()
    }

    private func measurement(_ title: String, unit: String, text: Binding<String>, bounds: ClosedRange<Int>) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        let value = min(bounds.upperBound, max(bounds.lowerBound, Int(text.wrappedValue) ?? bounds.lowerBound))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text("\(bounds.lowerBound)–\(bounds.upperBound) \(unit)").font(.footnote).foregroundStyle(Color.quiet)
            }
            Spacer(minLength: 4)
            TextField(title, text: text)
                .keyboardType(.numberPad).monospacedDigit().multilineTextAlignment(.center)
                .onChange(of: text.wrappedValue) { _, input in text.wrappedValue = String(input.filter(\.isNumber).prefix(3)) }
                .frame(minWidth: 56, maxWidth: typeSize.isAccessibilitySize ? .infinity : 88, minHeight: 44).background(Color.raised, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(title + " in " + unit)
            Stepper(title, value: Binding(get: { value }, set: { text.wrappedValue = String($0) }), in: bounds)
                .labelsHidden().accessibilityValue("\(value) \(unit)")
        }
    }
}
