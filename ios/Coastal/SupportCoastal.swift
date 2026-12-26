import SwiftUI

/// Where riders can show some love. Coastal asks once, inside the app, and never with a notification.
enum SupportLinks {
    static let github = URL(string: "https://github.com/cryptoxinu/coastal-app-store")
    /// The publisher's X page, from the build settings. A build without one doesn't show it.
    static let x = link(Bundle.main.object(forInfoDictionaryKey: "CoastalX") as? String)

    static let askedKey = "supportAsked"
    static let ridesBeforeAsking = 3

    /// The screenshot tests show the card on demo rides.
    static var sample: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-support-card")
        #else
        false
        #endif
    }

    static func link(_ text: String?) -> URL? {
        text.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && ["x.com", "www.x.com", "twitter.com"].contains($0.host()) ? $0 : nil }
    }

    /// After a few saved rides, with the last one on screen. Never in the demo.
    static func asks(rides: Int, finished: Bool, demo: Bool, asked: Bool) -> Bool {
        !asked && !demo && finished && rides >= ridesBeforeAsking
    }
}

struct SupportCard: View {
    /// Closes the card for good.
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Enjoying Coastal?").font(.headline).accessibilityAddTraits(.isHeader)
                    Text("It’s free, and made by one rider. A star or a follow helps others find it.").font(.subheadline).foregroundStyle(Color.quiet)
                }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                Button(action: close) { Image(systemName: "xmark").font(.caption.bold()).foregroundStyle(Color.quiet).tapArea() }
                    .accessibilityLabel("Dismiss").accessibilityIdentifier("dismissSupport")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
        }
        .panel().accessibilityElement(children: .contain).accessibilityIdentifier("supportCard")
    }

    @ViewBuilder private var buttons: some View {
        if let url = SupportLinks.github { button("Star on GitHub", "star.fill", url) }
        if let url = SupportLinks.x { button("Follow on X", "heart.fill", url) }
    }

    private func button(_ title: String, _ icon: String, _ url: URL) -> some View {
        Button { openURL(url); close() } label: {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 44).background(Color.raised, in: Capsule())
        }.accessibilityHint("Opens your browser or that app.")
    }
}
