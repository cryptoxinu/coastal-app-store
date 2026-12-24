import SwiftUI

struct BoardFindings {
    struct Row {
        let title: String
        let value: String?
    }
    let rows: [Row]

    init(board: Snapshot, discovered: Set<Field>) {
        let pack = board.packCode.map { $0 == 1 ? "SR" : "XR" }
        rows = [
            Row(title: "Model", value: board.model?.name),
            Row(title: "Battery pack", value: pack),
            Row(title: "Ride modes", value: board.byte(.modeCount).map(String.init)),
            Row(title: "Beams", value: discovered.contains(.lights) ? "Light controls" : nil),
            Row(title: "Firmware", value: board.values[.firmware] == nil ? nil : board.display(.firmware))
        ]
    }
}

extension Snapshot {
    var fewerModes: String? {
        guard let model, let count = byte(.modeCount), count < model.modeCount else { return nil }
        return "This board usually has \(model.modeCount) modes but reports \(count). Coastal uses the \(count) it reports."
    }

    /// A capacity estimate cannot rule out the recall. Only omit the notice for an identified XR.
    var needsRecallCheck: Bool {
        guard model == .dualPlus else { return false }
        guard packCode == 2, let bytes = values[.packModel] else { return true }
        let name = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self).uppercased()
        return bytes != [2] && !["XR", "B2XR", "B3XR"].contains(name)
    }
}

extension BoardProfile {
    /// The rider checked the pack that was in the board. A pack Coastal hasn't seen needs its own check.
    func recallChecked(_ board: Snapshot) -> Bool {
        guard let recallPack else { return false }
        return board.packSerial.map { recallPack == String($0) } ?? true
    }

    mutating func checkRecall(_ board: Snapshot) { recallPack = board.packSerial.map { String($0) } ?? "unknown" }
}

struct BatteryRecall: View {
    var checked: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Battery recall", systemImage: "exclamationmark.triangle").font(.headline).foregroundStyle(Color.caution)
            Text("Some of these batteries were recalled in 2017 because they can catch fire. Check yours before you ride or charge it.")
            if let url = URL(string: "https://www.cpsc.gov/Recalls/2017/Boosted-Recalls-Electric-Skateboards") {
                SwiftUI.Link(destination: url) { Text("Check the 2017 recall").tapArea() }
                    .font(.headline).foregroundStyle(Color.ember)
            }
            if let checked {
                Button(action: checked) { Text("I checked my battery").tapArea() }.font(.headline)
            }
        }
    }
}

struct BoardFindingsCard: View {
    let board: Snapshot
    let discovered: Set<Field>
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What Coastal found").font(.headline).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            ForEach(BoardFindings(board: board, discovered: discovered).rows, id: \.title) { row in
                Divider()
                let layout = size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                layout {
                    Text(row.title).frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: size.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                        if let value = row.value { Text(value).font(.headline).fixedSize(horizontal: false, vertical: true) }
                        Text(row.value == nil ? "Not reported" : "Detected").font(.footnote).foregroundStyle(Color.quiet)
                    }
                }.accessibilityElement(children: .combine)
            }
        }.panel()
    }
}
