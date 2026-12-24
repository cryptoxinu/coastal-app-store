import SwiftUI

/// Every step is drawn, so pairing can be followed without reading.
struct PairingGuide: View {
    let guide: PairingSteps
    var canConnect = true
    /// Offered on Board to a rider with no board yet.
    var demo: (() -> Void)?
    let start: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @State private var visible = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(guide.steps.enumerated()), id: \.offset) { _, step in row(step) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.road.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if canConnect {
                    VStack(spacing: 0) {
                        Button(action: start) { Text("Connect").primaryAction() }.accessibilityIdentifier("guideConnect")
                        if let demo { Button(action: demo) { Text("Try the demo").quietAction() } }
                    }.buttonStyle(.plain).padding(.horizontal, 20).padding(.vertical, 8).background(Color.road)
                }
            }
            .navigationTitle(guide.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.tint(Color.ink).accessibilityLabel("Close")
                }
            }
            .onAppear { visible = true }
            .onDisappear { visible = false }
        }.preferredColorScheme(.dark)
    }

    private func row(_ step: PairingSteps.Step) -> some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            PairingArt(step: step.art, moving: visible && scene == .active && !reduceMotion)
                .frame(width: large ? nil : 140, height: large ? 150 : 116)
            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(step.title).font(.headline)
                    if let hint = step.hint { Text(hint).font(.subheadline).foregroundStyle(Color.quiet) }
                }.accessibilityElement(children: .combine)
                if step.art == .forget {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: { Text("Open Settings").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink).underline().tapArea() }
                        .buttonStyle(.plain)
                }
            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
