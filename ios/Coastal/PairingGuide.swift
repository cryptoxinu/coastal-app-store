import SwiftUI

struct PairingGuide: View {
    let guide: PairingSteps
    var canConnect = true
    let start: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(String(index + 1)).font(.system(.title3, design: .rounded, weight: .bold)).foregroundStyle(Color.quiet)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(step.title).font(.title3.bold())
                                if let hint = step.hint { Text(hint).foregroundStyle(Color.quiet) }
                            }.fixedSize(horizontal: false, vertical: true)
                        }.accessibilityElement(children: .combine)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .background(Color.road.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                if canConnect {
                    Button(action: start) { Text("Connect").primaryAction() }
                    .buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 8).background(Color.road)
                    .accessibilityIdentifier("guideConnect")
                }
            }
            .navigationTitle(guide.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.tint(Color.ink).accessibilityLabel("Close")
                }
            }
        }.preferredColorScheme(.dark)
    }
}
