import SwiftUI

struct Introduction: View {
    let demo: () -> Void
    @State private var safety = false
    @State private var terms = false

    var body: some View {
        // Each step replaces the last one in place, so VoiceOver is told to start again at its top.
        if terms {
            NavigationStack { TermsView() }.onAppear { AccessibilityNotification.ScreenChanged().post() }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    BoardArtwork(setup: Setup(model: .miniS), underside: safety).frame(maxHeight: 220)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                    Text(safety ? "Before you ride" : "Coastal")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
                    if safety {
                        Text(AssentCopy.safetySummary)
                    } else {
                        Text("See your board’s charge and estimated range, record rides and plan a trip by board or transit.")
                        Text("You can pair on the Board tab or explore with a sample board.").foregroundStyle(Color.quiet)
                    }
                    Button { if safety { terms = true } else { safety = true } } label: {
                        Text(safety ? "Read agreements" : "Continue").primaryAction()
                    }.buttonStyle(.plain)
                    if !safety {
                        Button(action: demo) { Text("Try the demo").frame(maxWidth: .infinity).tapArea() }
                    }
                }.padding(20).id(safety)
            }.coversStatusBar()
            .onChange(of: safety) { AccessibilityNotification.ScreenChanged().post() }
        }
    }
}

struct LimitedBoard: View {
    @Environment(RiderAccess.self) private var access
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                BoardArtwork(setup: Setup(model: .miniX), underside: false).frame(maxHeight: 196).frame(maxWidth: .infinity).accessibilityHidden(true)
                Text("Connecting to a board, recording rides and planning trips are off until you accept both agreements.")
                Button { access.reviewing = true } label: { Text("Review terms").primaryAction() }.buttonStyle(.plain)
                Text("Find help, export or delete your data in Garage.").foregroundStyle(Color.quiet)
            }.padding(20)
        }.navigationTitle("Board").background(Color.road)
    }
}

enum AssentCopy {
    static let safetySummary = "Riding an electric skateboard can seriously injure or kill you. Coastal's battery, range, speed and routes can be wrong, and the app can stop or disconnect at any time. Trust what you see and feel over the app. You use it at your own risk."
    static let terms = "I am 18 or older, and I agree to the Terms of Use."
    static let risks = "I have read the Risk Agreement. I accept the risks of riding and give up the right to sue for injuries caused by the publisher's ordinary negligence, as that agreement explains."
}

struct TermsView: View {
    @Environment(RiderAccess.self) private var access
    @Environment(\.dismiss) private var dismiss
    @State private var terms = false
    @State private var risks = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Terms & safety").font(.title.bold()).accessibilityAddTraits(.isHeader)
                if LegalDocuments.bundled != nil {
                    DocumentChanges()
                    Text(AssentCopy.safetySummary)
                    DocumentLinks()
                    if !access.allowed {
                        box(AssentCopy.terms, checked: $terms, id: "termsBox")
                        box(AssentCopy.risks, checked: $risks, id: "riskBox")
                        if !terms || !risks { Text("Check both boxes to agree.").foregroundStyle(Color.quiet) }
                        Text("By tapping I agree, you accept the Terms of Use and the Risk Agreement.")
                        Button { access.decide(true, terms: terms, risks: risks) } label: { Text("I agree").primaryAction() }
                            .buttonStyle(.plain).disabled(!terms || !risks).opacity(terms && risks ? 1 : 0.55)
                            .accessibilityHint(terms && risks ? "" : "Check both boxes to agree.")
                        Button { access.decide(false, terms: terms, risks: risks) } label: {
                            Text("Not now").font(.headline).foregroundStyle(Color.ink)
                                .frame(maxWidth: .infinity, minHeight: 56)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        Text("You can still get help and manage your data in Garage.").foregroundStyle(Color.quiet)
                    }
                    if let decision = access.decision {
                        DecisionRecord(decision: decision)
                    }
                } else {
                    Text("Coastal couldn’t verify its documents. Update the app to finish setup.")
                    Button { access.continueWithoutSetup() } label: { Text("Continue without pairing").tapArea() }
                }
            }.padding(20)
        }.coversStatusBar().background(Color.road)
        .toolbar {
            if access.reviewing { Button("Done") { dismiss() } }
        }
    }

    private func box(_ label: String, checked: Binding<Bool>, id: String) -> some View {
        Button { checked.wrappedValue.toggle() } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: checked.wrappedValue ? "checkmark.square.fill" : "square")
                    .foregroundStyle(Color.ember)
                Text(label).fixedSize(horizontal: false, vertical: true)
            }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
            .accessibilityValue(checked.wrappedValue ? "Checked" : "Unchecked")
            .accessibilityIdentifier(id)
    }
}

struct DocumentChanges: View {
    @Environment(RiderAccess.self) private var access

    var body: some View {
        if !access.updates.isEmpty {
            Text("What changed").font(.title.bold()).accessibilityAddTraits(.isHeader)
            ForEach(access.updates) { doc in
                Text(doc.title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(doc.changes ?? "Review the updated document below.")
            }
        }
    }
}

struct PolicyNotice: View {
    @Environment(RiderAccess.self) private var access

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DocumentChanges()
                    DocumentLinks()
                    Button { access.markUpdatesRead() } label: { Text("Done").primaryAction() }.buttonStyle(.plain)
                }.padding(20)
            }.background(Color.road)
        }
    }
}

struct DocumentLinks: View {
    private static let titles = [
        "terms": "Terms of Use", "safety": "Risk Agreement", "privacy": "Privacy policy",
        "health-data": "Consumer Health Data Privacy Policy", "notices": "Data sources"
    ]

    var body: some View {
        if let legal = LegalDocuments.bundled {
            ForEach(legal.documents) { doc in
                NavigationLink {
                    DocumentView(document: doc, text: legal.text[doc.id] ?? "")
                } label: {
                    Text(Self.titles[doc.id] ?? doc.title).font(.body).underline().foregroundStyle(Color.ember)
                        .multilineTextAlignment(.leading).tapArea()
                }
            }
        } else {
            Text("The documents couldn’t be verified. Update Coastal to read them.")
        }
    }
}

struct DecisionRecord: View {
    let decision: RiderAccess.Decision

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(decision.agreed ? "Agreement recorded" : "Declined").font(.headline)
            Text(decision.date.formatted(date: .long, time: .standard))
            if let zone = decision.timeZone { Text("Time zone at decision: " + zone) }
            Text(decision.termsChecked == true ? "Terms of Use and age checked" : "Terms of Use and age unchecked")
            Text(decision.risksChecked == true ? "Risk Agreement checked" : "Risk Agreement unchecked")
            Text("Coastal \(decision.appVersion) (\(decision.build))")
            ForEach(decision.documents) { doc in
                Text("\(doc.title) · \(doc.id) · \(doc.version)")
                Text("SHA-256 \(doc.sha256)").font(.caption.monospaced()).foregroundStyle(Color.quiet)
            }
        }.textSelection(.enabled)
    }
}

struct RiskNotice: View {
    let text: String
    @AppStorage private var seen: Bool

    init(id: String, text: String) {
        self.text = text
        _seen = AppStorage(wrappedValue: false, "riskNotice." + id)
    }

    var body: some View {
        if !seen {
            VStack(alignment: .leading, spacing: 8) {
                Label(text, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                Button { seen = true } label: { Text("Got it").tapArea() }
            }.panel()
        }
    }
}
