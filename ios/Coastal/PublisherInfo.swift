import Foundation

/// Who published this build and how to reach them. The values come from the build settings, never from the source.
struct PublisherInfo: Equatable {
    let name: String?
    let contact: URL?

    static let bundled = PublisherInfo(name: Bundle.main.object(forInfoDictionaryKey: "CoastalPublisher") as? String,
                                       contact: Bundle.main.object(forInfoDictionaryKey: "CoastalContact") as? String)

    /// Someone else's build may use another site, and must not send its riders looking on Reddit.
    var onReddit: Bool { contact?.host().map { $0 == "reddit.com" || $0.hasSuffix(".reddit.com") } ?? false }
    var messageLabel: String { onReddit ? "Message us on Reddit" : "Contact the publisher" }
    var messageNote: String {
        "For bugs and updates to the app, not board repairs. " + (onReddit ? "Reddit" : "That website") + " receives what you send there. Leave out health data, locations and serial numbers."
    }

    /// A build from source has neither value. Only an https link is ever opened.
    init(name: String?, contact: String?) {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = name.isEmpty || name.hasPrefix("$(") ? nil : name
        self.contact = contact.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host()?.isEmpty == false ? $0 : nil }
    }
}
