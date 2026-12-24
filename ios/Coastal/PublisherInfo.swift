import Foundation

/// Who published this build and how to reach them. The values come from the build settings, never from the source.
struct PublisherInfo: Equatable {
    static let messageLabel = "Message us on Reddit"

    let name: String?
    let contact: URL?

    static let bundled = PublisherInfo(name: Bundle.main.object(forInfoDictionaryKey: "CoastalPublisher") as? String,
                                       contact: Bundle.main.object(forInfoDictionaryKey: "CoastalContact") as? String)

    /// A build from source has neither value. Only an https link is ever opened.
    init(name: String?, contact: String?) {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = name.isEmpty || name.hasPrefix("$(") ? nil : name
        self.contact = contact.flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host()?.isEmpty == false ? $0 : nil }
    }
}
