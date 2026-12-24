import SwiftUI

/// A screen with its buttons in reach of a thumb. They stay there at every text size.
struct ActionScreen<Content: View, Actions: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .coversStatusBar()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) { actions }.multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 8).background(Color.road)
        }
        .background(Color.road.ignoresSafeArea())
    }
}

/// Welcome, then the agreement. The board stays on screen from one to the other, and Board shows it again.
struct Introduction: View {
    let demo: () -> Void
    @State private var agreeing = false
    @State private var arrived = false
    @State private var answers = Answers()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        NavigationStack {
            ActionScreen {
                if !(agreeing && large) {
                    BoardStage()
                        .containerRelativeFrame(.vertical) { height, _ in artHeight(height) }
                        .frame(maxWidth: .infinity)
                        .offset(x: arrived ? 0 : 120).opacity(arrived ? 1 : 0)
                        .animation(.spring(duration: 0.55, bounce: 0.12), value: arrived)
                }
                if agreeing {
                    AssentPage(answers: $answers).transition(.opacity)
                } else {
                    VStack(spacing: 8) {
                        Text("Coastal").font(.system(.largeTitle, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader).entrance(1, arrived)
                        Text("Charge, range, rides and trips for your Boosted board.").foregroundStyle(Color.quiet).entrance(2, arrived)
                    }.font(.title3).multilineTextAlignment(.center).frame(maxWidth: .infinity).transition(.opacity)
                }
            } actions: {
                if agreeing {
                    AssentActions(answers: answers)
                } else {
                    Button { withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0)) { agreeing = true } } label: {
                        Text("Get started").primaryAction()
                    }.buttonStyle(.plain).entrance(3, arrived)
                    Button(action: demo) { Text("Try the demo").quietAction() }.buttonStyle(.plain).entrance(3, arrived)
                }
            }
        }
        .onAppear {
            guard !arrived else { return }
            var still = Transaction()
            still.disablesAnimations = reduceMotion
            withTransaction(still) { arrived = true }
        }
        // The agreement replaces the welcome in place, so VoiceOver is told to start again at the top.
        .onChange(of: agreeing) { AccessibilityNotification.ScreenChanged().post() }
    }

    /// Large on the welcome. On the agreement it takes only the room the words leave, so nothing needs scrolling.
    private func artHeight(_ height: CGFloat) -> CGFloat {
        guard agreeing else { return min(340, max(140, height * (large ? 0.3 : 0.56))) }
        let room = height - 400
        return room < 70 ? 0 : min(200, room)
    }
}

private extension View {
    /// One after the other, all within a second.
    func entrance(_ place: Double, _ arrived: Bool) -> some View {
        opacity(arrived ? 1 : 0).offset(y: arrived ? 0 : 10).animation(.easeOut(duration: 0.35).delay(0.12 * place), value: arrived)
    }
}

struct LimitedBoard: View {
    @Environment(RiderAccess.self) private var access
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                BoardStage().frame(height: 220).frame(maxWidth: .infinity)
                Text("Agree to the terms to connect, ride and plan.")
                Button { access.reviewing = true } label: { Text("Review terms").primaryAction() }.buttonStyle(.plain)
            }.padding(20)
        }.navigationTitle("Board").background(Color.road)
    }
}

/// What the rider agrees to. The document's name inside each sentence opens it.
struct AssentCopy {
    let document: String
    let before: String
    let name: String
    let after: String

    /// The whole sentence, as VoiceOver reads the checkbox.
    var sentence: String { before + " " + name + after }

    static let safetySummary = "Riding can seriously injure or kill you. Coastal’s battery, range, speed and routes can be wrong. Trust what you see and feel, not the app."
    static let terms = Self(document: "terms", before: "I’m 18 or older and agree to the", name: "Terms of Use", after: ".")
    static let risks = Self(document: "safety", before: "I accept the risks in the", name: "Risk Agreement",
                            after: " and give up the right to sue for the publisher’s ordinary negligence.")
}

/// Both boxes start empty.
struct Answers {
    var terms = false
    var risks = false
    var both: Bool { terms && risks }
}

/// What the rider reads and checks before agreeing.
private struct AssentPage: View {
    @Environment(RiderAccess.self) private var access
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var answers: Answers

    var body: some View {
        Text("Before you ride").font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
        if !access.updates.isEmpty {
            Text("What changed").font(.headline).accessibilityAddTraits(.isHeader)
            DocumentChanges()
        }
        Text(AssentCopy.safetySummary).fixedSize(horizontal: false, vertical: true)
        if let legal = LegalDocuments.bundled {
            VStack(alignment: .leading, spacing: 12) {
                AssentRow(copy: .terms, legal: legal, checked: $answers.terms, id: "termsBox")
                AssentRow(copy: .risks, legal: legal, checked: $answers.risks, id: "riskBox")
            }
            // The largest text leaves room for two buttons under the words, so the small links scroll with them.
            if typeSize.isAccessibilitySize { PolicyLinks(legal: legal) }
        } else {
            Text("Couldn’t verify the documents. Update Coastal to finish setup.")
        }
    }
}

private struct AssentActions: View {
    @Environment(RiderAccess.self) private var access
    @Environment(\.dynamicTypeSize) private var typeSize
    let answers: Answers

    var body: some View {
        if let legal = LegalDocuments.bundled {
            // The Terms say the rider accepts by tapping "I agree", so the button keeps those words.
            Button { decide(true) } label: {
                if answers.both { Text("I agree").primaryAction() } else {
                    // Off, and still easy to read.
                    Text("I agree").font(.headline).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, minHeight: 56)
                        .background(Color.raised, in: RoundedRectangle(cornerRadius: 18))
                }
            }.buttonStyle(OffAsDrawn()).disabled(!answers.both)
            Button { decide(false) } label: { Text("Not now").quietAction() }.buttonStyle(.plain)
            if !typeSize.isAccessibilitySize { PolicyLinks(legal: legal) }
        } else {
            Button { access.continueWithoutSetup() } label: { Text("Continue without pairing").quietAction() }.buttonStyle(.plain)
        }
    }

    /// Board fades in over the agreement instead of cutting to it.
    private func decide(_ agreed: Bool) {
        withAnimation(.easeInOut(duration: 0.3)) { access.decide(agreed, terms: answers.terms, risks: answers.risks) }
    }
}

/// The plain style fades a button that is off, and this one is already drawn that way.
private struct OffAsDrawn: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// The agreement on its own: after a change, for another rider, or to read again from Garage.
struct TermsView: View {
    @Environment(RiderAccess.self) private var access
    @Environment(\.dismiss) private var dismiss
    @State private var answers = Answers()

    var body: some View {
        ActionScreen {
            if access.allowed { agreed } else { AssentPage(answers: $answers) }
        } actions: {
            // Reading them again can't take the agreement back. Only Done is there.
            if !access.allowed { AssentActions(answers: answers) }
        }
        .toolbar {
            if access.reviewing { Button("Done") { dismiss() } }
        }
    }

    @ViewBuilder private var agreed: some View {
        Text("Terms & safety").font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
        Text(AssentCopy.safetySummary).fixedSize(horizontal: false, vertical: true)
        VStack(spacing: 0) {
            DocumentLinks(chevron: true)
            if let decision = access.decision {
                NavigationLink { DecisionScreen(decision: decision) } label: { DocumentRow(title: "Your decision", chevron: true) }
            }
        }
    }
}

/// One agreement. Tapping anywhere checks the box, except the document's name, which opens the document.
/// They are two controls, so VoiceOver reaches each one, and each has 44 points to tap.
private struct AssentRow: View {
    let copy: AssentCopy
    let legal: LegalDocuments
    @Binding var checked: Bool
    let id: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var space = 4.5
    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        layout {
            Image(systemName: checked ? "checkmark.square.fill" : "square").font(.title2)
                .foregroundStyle(checked ? Color.ember : Color.quiet)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .accessibilityHidden(true).allowsHitTesting(false)
            SentenceLayout(gap: space) {
                words(copy.before)
                link
                if copy.after.count > 1 { words(copy.after) }
            }.padding(.top, large ? 0 : 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { box }
        .accessibilityElement(children: .contain)
    }

    private var box: some View {
        GeometryReader { row in
            Button { checked.toggle() } label: { Color.clear.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(copy.sentence)
                .accessibilityValue(checked ? "Checked" : "Unchecked")
                .accessibilityIdentifier(id)
                // The middle of a short row can be the document's name, so a simulated tap goes to the box.
                .accessibilityActivationPoint(large ? .center : UnitPoint(x: 12 / max(row.size.width, 12), y: 22 / max(row.size.height, 22)))
                .accessibilitySortPriority(1)
        }
    }

    private func words(_ text: String) -> some View {
        ForEach(Array(text.split(separator: " ").enumerated()), id: \.offset) { _, word in
            Text(String(word)).accessibilityHidden(true).allowsHitTesting(false)
        }
    }

    @ViewBuilder private var link: some View {
        if let document = legal.documents.first(where: { $0.id == copy.document }) {
            NavigationLink {
                DocumentView(document: document, text: legal.text[document.id] ?? "")
            } label: {
                Text("\(Text(copy.name).underline())\(copy.after.count > 1 ? "" : copy.after)")
                    .multilineTextAlignment(.leading)
                    // Reaches past its line of text, over words that would only check the box.
                    .contentShape([.interaction, .accessibility], Rectangle().inset(by: -12))
            }.buttonStyle(.plain).accessibilityLabel(copy.name)
        }
    }
}

/// Wraps its views like the words of a sentence, so one of them can be a control.
private struct SentenceLayout: Layout {
    let gap: CGFloat
    private static let leading: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                       proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            if x > 0, x + size.width > width {
                y += line + Self.leading
                x = 0
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            widest = max(widest, x + size.width)
            line = max(line, size.height)
            x += size.width + gap
        }
        return (points, CGSize(width: width.isFinite ? width : widest, height: y + line))
    }
}

/// The documents nobody has to agree to, in one small line that stacks when it doesn't fit.
private struct PolicyLinks: View {
    let legal: LegalDocuments
    private static let names = [("privacy", "Privacy"), ("health-data", "Health data"), ("notices", "Data sources")]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) { links }
            VStack(spacing: 0) { links }
        }.frame(maxWidth: .infinity)
    }

    private var links: some View {
        ForEach(Self.names, id: \.0) { id, name in
            if let document = legal.documents.first(where: { $0.id == id }) {
                NavigationLink { DocumentView(document: document, text: legal.text[id] ?? "") } label: {
                    Text(name).font(.footnote).foregroundStyle(Color.quiet).fixedSize().tapArea()
                }.buttonStyle(.plain)
            }
        }
    }
}

/// The new versions, each opening its document.
struct DocumentChanges: View {
    @Environment(RiderAccess.self) private var access

    var body: some View {
        ForEach(access.updates) { doc in
            VStack(alignment: .leading, spacing: 0) {
                NavigationLink {
                    DocumentView(document: doc, text: LegalDocuments.bundled?.text[doc.id] ?? "")
                } label: { DocumentRow(title: doc.title, chevron: true) }
                Text(doc.changes ?? "Read the new version.").foregroundStyle(Color.quiet)
            }
        }
    }
}

struct PolicyNotice: View {
    @Environment(RiderAccess.self) private var access

    var body: some View {
        NavigationStack {
            ActionScreen {
                Text("What changed").font(.system(.title, design: .rounded, weight: .bold)).accessibilityAddTraits(.isHeader)
                DocumentChanges()
            } actions: {
                Button { access.markUpdatesRead() } label: { Text("Done").primaryAction() }.buttonStyle(.plain)
            }
        }
    }
}

/// One document in a list. A `List` draws its own arrow, so only other screens ask for one.
struct DocumentRow: View {
    let title: String
    var chevron = false

    var body: some View {
        HStack(spacing: 12) {
            Text(title).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.quiet).accessibilityHidden(true)
            }
        }.font(.body).tapArea()
    }
}

struct DocumentLinks: View {
    var chevron = false
    private static let titles = [
        "terms": "Terms of Use", "safety": "Risk Agreement", "privacy": "Privacy policy",
        "health-data": "Consumer Health Data Privacy Policy", "notices": "Data sources"
    ]

    var body: some View {
        if let legal = LegalDocuments.bundled {
            ForEach(legal.documents) { doc in
                NavigationLink {
                    DocumentView(document: doc, text: legal.text[doc.id] ?? "")
                } label: { DocumentRow(title: Self.titles[doc.id] ?? doc.title, chevron: chevron) }
            }
        } else {
            Text("Couldn’t verify the documents. Update Coastal to read them.")
        }
    }
}

private struct DecisionScreen: View {
    let decision: RiderAccess.Decision

    var body: some View {
        ScrollView { DecisionRecord(decision: decision).frame(maxWidth: .infinity, alignment: .leading).padding(20) }
            .background(Color.road).navigationTitle("Your decision").navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    /// A second choice under the main action.
    func quietAction() -> some View {
        font(.headline).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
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
