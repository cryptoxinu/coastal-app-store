import CryptoKit
import Foundation
import Observation

struct LegalDocument: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let version: String
    let effectiveDate: String
    let sha256: String
    let requiresAgreement: Bool
    var changes: String?

    var agreement: Bool { requiresAgreement && (id == "terms" || id == "safety") }
}

struct LegalDocuments: Sendable {
    private struct Manifest: Decodable { let documents: [LegalDocument] }
    let documents: [LegalDocument]
    let text: [String: String]

    static let bundled: Self? = try? Self(bundle: .main)

    init(bundle: Bundle) throws {
        guard let directory = bundle.url(forResource: "manifest", withExtension: "json", subdirectory: "legal")?.deletingLastPathComponent() else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let required: Set = ["terms", "safety", "privacy", "health-data", "notices"]
        let data = try Data(contentsOf: directory.appending(path: "manifest.json"))
        let docs = try JSONDecoder().decode(Manifest.self, from: data).documents
        guard Set(docs.map(\.id)) == required, docs.count == required.count, docs.filter(\.agreement).count == 2 else { throw CocoaError(.fileReadCorruptFile) }
        var contents: [String: String] = [:]
        for doc in docs {
            let bytes = try Data(contentsOf: directory.appending(path: doc.id + ".md"))
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard digest == doc.sha256, !doc.version.isEmpty,
                  let text = String(data: bytes, encoding: .utf8), !text.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            contents[doc.id] = text
        }
        documents = docs
        text = contents
    }
}

@MainActor @Observable
final class RiderAccess {
    struct Decision: Codable, Sendable {
        let documents: [LegalDocument]
        let appVersion: String
        let build: String
        let date: Date
        let agreed: Bool
        let termsChecked: Bool?
        let risksChecked: Bool?
        let timeZone: String?

        func current(for documents: [LegalDocument]) -> Bool {
            guard !agreed || (termsChecked == true && risksChecked == true) else { return false }
            return documents.filter(\.agreement).allSatisfy { next in
                self.documents.contains { $0.id == next.id && $0.version == next.version && $0.sha256 == next.sha256 }
            }
        }
    }

    private(set) var switchingRider = false
    static let adultKey = "adultConfirmed"
    private static let key = "termsDecision"
    private static let seenKey = "documentVersionsSeen"
    private(set) var updates: [LegalDocument] = []
    private let defaults: UserDefaults
    private let documents: [LegalDocument]
    private(set) var decision: Decision?
    private(set) var fixture = false
    var reviewing = false
    var erasing = false
    var allowed: Bool { fixture || (decision?.agreed == true && !firstRun && !switchingRider) }
    private var bypassUnavailableDocuments = false
    var firstRun: Bool { !fixture && !bypassUnavailableDocuments && (documents.isEmpty || decision?.current(for: documents) != true) }

    func continueWithoutSetup() {
        guard documents.isEmpty else { return }
        decision = nil
        bypassUnavailableDocuments = true
        reviewing = false
    }

    init(defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments,
         documents: [LegalDocument] = LegalDocuments.bundled?.documents ?? []) {
        self.defaults = defaults
        self.documents = documents
        switchingRider = defaults.bool(forKey: "switchingRider")
        #if DEBUG
        if arguments.contains("-first-run") { return }
        if !Set(arguments).isDisjoint(with: ["-skip-first-run", "-plan", "-demo", "-demo-model"]) {
            fixture = true
            return
        }
        #endif
        if let data = defaults.data(forKey: Self.key) {
            decision = try? JSONDecoder().decode(Decision.self, from: data)
            if let decision {
                let seen = defaults.dictionary(forKey: Self.seenKey) as? [String: String]
                updates = documents.filter { document in
                    let previous = seen?[document.id] ?? decision.documents.first { $0.id == document.id }?.version
                    return previous != document.version
                }
            }
        }
    }

    func permits(_ entry: SetupGate.Entry, continuing: Bool = false) -> Bool {
        !erasing && SetupGate(approved: allowed).permits(entry, continuing: continuing)
    }

    /// Only approved starts reach the phone's connection and charger checks. An existing ride can still end.
    func handleWatch(_ command: WatchCommand, recording: Bool, perform: () -> WatchCommandReply) -> WatchCommandReply {
        let finishing = command.kind == .endRide && recording
        guard permits(.watch, continuing: finishing), finishing || WatchReset.accepts(command.issuedAt, in: defaults) else {
            return .refused(SetupGate.instruction)
        }
        return perform()
    }

    func markUpdatesRead() {
        defaults.set(Dictionary(uniqueKeysWithValues: documents.map { ($0.id, $0.version) }), forKey: Self.seenKey)
        updates = []
    }

    func newRider() {
        fixture = false
        switchingRider = true
        defaults.set(true, forKey: "switchingRider")
        reviewing = false
        decision = nil
        updates = []
        defaults.removeObject(forKey: Self.seenKey)
        defaults.removeObject(forKey: Self.key)
        defaults.removeObject(forKey: Self.adultKey)
    }

    /// Someone who agreed before iOS asked about age, or on an older iOS, has now passed the check. Without a record each
    /// launch would wait for it again, and a launch by the Watch has no screen to ask on. A new rider's agreement records its own.
    func ageChecked() {
        guard decision?.agreed == true, !switchingRider else { return }
        defaults.set(true, forKey: Self.adultKey)
    }

    func decide(_ agreed: Bool, terms: Bool, risks: Bool, at now: Date = .now) {
        guard !documents.isEmpty, !agreed || (terms && risks) else { return }
        let info = Bundle.main.infoDictionary
        let answer = Decision(documents: documents, appVersion: info?["CFBundleShortVersionString"] as? String ?? "Unknown",
                              build: info?["CFBundleVersion"] as? String ?? "Unknown", date: now, agreed: agreed,
                              termsChecked: terms, risksChecked: risks, timeZone: TimeZone.current.identifier)
        guard let data = try? JSONEncoder().encode(answer) else { return }
        defaults.set(data, forKey: Self.key)
        if #available(iOS 26.2, *), agreed { defaults.set(true, forKey: Self.adultKey) }
        switchingRider = false
        defaults.removeObject(forKey: "switchingRider")
        markUpdatesRead()
        decision = answer
        reviewing = false
    }
}
