import XCTest
@testable import Coastal

final class ReadyTests: XCTestCase {
    @MainActor func testAgreementIsVersionedAndDeclineDoesNotBlockReview() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = RiderAccess(defaults: defaults, arguments: [])
        XCTAssertTrue(access.firstRun)
        XCTAssertFalse(access.allowed)
        access.decide(false, terms: false, risks: false)
        let declined = RiderAccess(defaults: defaults, arguments: [])
        XCTAssertFalse(declined.allowed)
        XCTAssertFalse(declined.firstRun)
        let now = Date(timeIntervalSince1970: 1234567)
        declined.decide(true, terms: true, risks: true, at: now)
        let saved = RiderAccess(defaults: defaults, arguments: [])
        XCTAssertEqual(saved.decision?.date, now)
        XCTAssertTrue(saved.allowed)
        XCTAssertFalse(saved.firstRun)
        let documents = try XCTUnwrap(saved.decision?.documents)
        let updated = documents.map { doc in
            LegalDocument(id: doc.id, title: doc.title, version: "later", effectiveDate: doc.effectiveDate,
                          sha256: doc.sha256, requiresAgreement: doc.requiresAgreement)
        }
        let changed = RiderAccess(defaults: defaults, arguments: [], documents: updated)
        XCTAssertFalse(changed.allowed)
        XCTAssertTrue(changed.firstRun)
        XCTAssertEqual(Set(changed.updates.map(\.id)), Set(documents.map(\.id)))
        let policyOnly = zip(documents, updated).map { $0.id == "privacy" ? $1 : $0 }
        let notified = RiderAccess(defaults: defaults, arguments: [], documents: policyOnly)
        XCTAssertTrue(notified.allowed)
        XCTAssertEqual(notified.updates.map(\.id), ["privacy"])
        notified.markUpdatesRead()
        let reopened = RiderAccess(defaults: defaults, arguments: [], documents: policyOnly)
        XCTAssertTrue(reopened.updates.isEmpty)
        XCTAssertTrue(reopened.allowed)
        XCTAssertEqual(reopened.decision?.date, now)
        XCTAssertTrue(RiderAccess(defaults: defaults, arguments: [], documents: updated).firstRun)
    }

    /// Both apps ask for the same two things in the same words, and each sentence names the document it opens.
    func testTheTwoAgreementsSayWhatTheRiderAccepts() throws {
        XCTAssertEqual(AssentCopy.terms.sentence, "I’m 18 or older and agree to the Terms of Use.")
        XCTAssertEqual(AssentCopy.risks.sentence, "I accept the risks in the Risk Agreement and, as it explains, give up the right to sue for the publisher’s ordinary negligence.")
        let legal = try XCTUnwrap(LegalDocuments.bundled)
        XCTAssertEqual(Set([AssentCopy.terms, .risks].map(\.document)), Set(legal.documents.filter(\.agreement).map(\.id)))
    }

    @MainActor func testNeitherOneBoxNorDecliningWithBothCheckedUnlocksTheApp() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = RiderAccess(defaults: defaults, arguments: [])
        for (terms, risks) in [(false, false), (false, true), (true, false)] {
            access.decide(true, terms: terms, risks: risks)
            XCTAssertNil(access.decision)
            XCTAssertFalse(access.allowed)
        }
        access.decide(false, terms: true, risks: true)
        XCTAssertTrue(access.decision?.termsChecked == true && access.decision?.risksChecked == true)
        for entry in SetupGate.Entry.allCases { XCTAssertFalse(access.permits(entry)) }
        access.decide(true, terms: true, risks: true)
        XCTAssertTrue(access.allowed)
        XCTAssertEqual(access.decision?.timeZone, TimeZone.current.identifier)
        access.newRider()
        let reopened = RiderAccess(defaults: defaults, arguments: [])
        XCTAssertFalse(reopened.allowed)
        XCTAssertTrue(reopened.firstRun)
        XCTAssertFalse(defaults.bool(forKey: RiderAccess.adultKey))
    }

    /// Someone who agreed on an iOS that didn't ask about age passes the check once, not at every launch.
    @MainActor func testPassingTheAgeCheckIsRememberedOnlyForARiderWhoAgreed() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = RiderAccess(defaults: defaults, arguments: [])
        access.ageChecked()
        XCTAssertFalse(defaults.bool(forKey: RiderAccess.adultKey), "The agreement comes next and records it")
        access.decide(false, terms: false, risks: false)
        access.ageChecked()
        XCTAssertFalse(defaults.bool(forKey: RiderAccess.adultKey))
        access.decide(true, terms: true, risks: true)
        defaults.removeObject(forKey: RiderAccess.adultKey)
        let updated = RiderAccess(defaults: defaults, arguments: [])
        XCTAssertTrue(updated.allowed)
        updated.ageChecked()
        XCTAssertTrue(defaults.bool(forKey: RiderAccess.adultKey))
        updated.newRider()
        updated.ageChecked()
        XCTAssertFalse(defaults.bool(forKey: RiderAccess.adultKey), "The next rider answers for themselves")
    }

    func testBundledFilesMatchManifestAndVersionHistory() throws {
        let legal = try LegalDocuments(bundle: .main)
        // Append a pin for each new version. An existing version must keep its original bytes.
        let versions = [
            "terms@draft-1": "42a619626e5790711660ae82d1d1c383baa99ca99b9dcff41b4c45ca094741ec",
            "safety@draft-1": "b2afda1b8b36d8d7a12d42583cb26719af62c935ecba095d82c5ae442bb05869",
            "privacy@draft-1": "58f4b0ab845ad4e21a958134ba06fee266ea535ed7bcae1aacad398606353ca0",
            "health-data@draft-1": "2a0617ba9d759ce43c72937743a25a610fba459a15f7a9c2385b3d5a915dc92a",
            "notices@draft-1": "61b7ae114c10938848340b77fd01eaabba1f7153c2d63df66e76d6c5c09f850e",
            "terms@draft-2": "14a0fb4bf5808de78c2ac4e2087ca3f0385326677df98d4ca5ce4ac34b9bbf71",
            "terms@draft-3": "7293a2e7195eaa8b4c88aa625db76de13ef51057fa42f3ceac83338fa62f8b23",
            "safety@draft-2": "dc98753b9fbf53b4a539e522e659c74b757a3e4177aefcfc85a00b43a30ab093",
            "privacy@draft-2": "478b9ede9eca2149b5f60b86c10c5f9ac3cd3aae8c2a683916ba87f54c06276a",
            "health-data@draft-2": "f6aec2be57259b41b0082d4d26cde02cb337f9b39f5dfd20f530d355409603fd",
            "notices@draft-2": "42840d2bed76aea331a4201858237ddcda2a289ffda721ec41f50c18bd0763a4",
            "notices@draft-3": "9c4fa82929d93ae22f1758d8934ba050f039bb5a0e25a3661055999df5109f78",
            "notices@draft-4": "89105ca282e0b94032e72c5a2d3356329b90017116647dd91bf0f18ecc66adf0",
            "privacy@draft-4": "164e8cfbd6da70f9259b3c65d315225f7e02c712a1615569a3d9e238382e1697",
            "privacy@draft-5": "fba611f6f83918454b93e1638ff914db7e7eb0ded97bc1cd17dae7e9f911ed78",
            "health-data@draft-4": "c303f62d025034eec81c44edef984c940219609e2b40970abd678649cff304e2",
            "terms@1.0": "241434082c8b0db840fa0fe56cf30bf2014e7186f9294f965505503e592f0619",
            "safety@1.0": "0cc172ca830c97486595332c24e588ff01ad10c01f28b3ffad205c8d6ccf495a",
            "privacy@1.0": "243344a0b324686a71e72fb533ba7edca832fbfcff9547d254e505bc1d29c0d5",
            "health-data@1.0": "9179d483339ab0ef3198b928cdc4ace0bebd0ab5cf46069c9d8e0f408fe79f18",
            "notices@1.0": "f1cffa971ecce5f2e49b672eaaac4409decb670c2a7f6752d405df219b638b4d",
            "terms@1.1": "00d88b0ea8f7fd8eef81c72c6a2a77606ab5c6966cd76955a07f717bc9bbe4de",
            "safety@1.1": "9538e5acf4819a8d9a766d639a9116597418f2ec1b98eff4d1bf8b79f48cd1c0",
            "privacy@1.1": "08433a29e7861bd0fc6a0b21eb061cad355bb69d02f798750c35284c8a5e8e89",
        ]
        for doc in legal.documents {
            XCTAssertEqual(versions[doc.id + "@" + doc.version], doc.sha256)
        }
    }

    func testOnlyAnHTTPSContactIsShownAndABuildFromSourceNamesNobody() {
        let set = PublisherInfo(name: " u/example ", contact: "https://www.reddit.com/user/example")
        XCTAssertEqual(set.name, "u/example")
        XCTAssertEqual(set.contact?.host(), "www.reddit.com")
        XCTAssertEqual(set.messageLabel, "Message us on Reddit")
        for other in ["https://example.com/help", "https://notreddit.com/user/example"] {
            XCTAssertEqual(PublisherInfo(name: nil, contact: other).messageLabel, "Contact the publisher", other)
        }
        for contact in ["", "$(COASTAL_CONTACT)", "http://www.reddit.com/user/example", "mailto:someone@example.com", "https://"] {
            XCTAssertNil(PublisherInfo(name: nil, contact: contact).contact, contact)
        }
        for name in ["", "  ", "$(COASTAL_PUBLISHER)"] { XCTAssertNil(PublisherInfo(name: name, contact: nil).name) }
    }

    /// The documents send riders to the contact link, so no older way to reach the publisher may be left in them.
    func testDocumentsNameTheContactLinkAndNoEmail() throws {
        let legal = try LegalDocuments(bundle: .main)
        for doc in legal.documents {
            let text = try XCTUnwrap(legal.text[doc.id])
            for word in ["test build", "draft", "email", "pending"] { XCTAssertFalse(text.localizedCaseInsensitiveContains(word), doc.id) }
        }
        for id in ["terms", "privacy", "health-data"] {
            XCTAssertTrue(legal.text[id]?.contains("open **Garage**, then **Legal & privacy**") == true, id)
        }
    }

    func testAllLaunchPathsRequireSetupAndExistingRidesCanFinish() {
        let locked = SetupGate(approved: false)
        for entry in SetupGate.Entry.allCases {
            XCTAssertFalse(locked.permits(entry))
            XCTAssertTrue(SetupGate(approved: true).permits(entry))
        }
        XCTAssertTrue(locked.permits(.watch, continuing: true))
        XCTAssertTrue(locked.permits(.reconnect, continuing: true))
        XCTAssertFalse(locked.permits(.recording, continuing: true))
        XCTAssertFalse(locked.permits(.controls, continuing: true))
    }

    @MainActor func testSetupPrecedesWatchConnectionAndChargerChecks() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let access = RiderAccess(defaults: defaults, arguments: [])
        let command = WatchCommand(kind: .startRide, issuedAt: .now)
        var checked = false
        let denied = access.handleWatch(command, recording: false) {
            checked = true
            return .refused("Charging")
        }
        XCTAssertEqual(denied, .refused(SetupGate.instruction))
        XCTAssertFalse(checked)
        let end = WatchCommand(kind: .endRide, issuedAt: .now)
        XCTAssertEqual(access.handleWatch(end, recording: true) { .finishing }, .finishing)
        access.decide(true, terms: true, risks: true)
        XCTAssertEqual(access.handleWatch(command, recording: false) { .refused("Charging") }, .refused("Charging"))
        WatchReset.record(command.issuedAt, in: defaults)
        XCTAssertEqual(access.handleWatch(command, recording: false) { .starting }, .refused(SetupGate.instruction))
    }

    func testWatchRequiresTheBundledRevision() throws {
        var packet = WatchPacket(sentAt: .now, connected: false, recording: false, dashboard: WatchDashboard(),
                                 setup: "", readings: [:])
        XCTAssertFalse(SetupGate.watch(packet).permits(.watch))
        XCTAssertEqual(SetupGate.watchInstruction(packet), SetupGate.instruction)
        XCTAssertEqual(SetupGate.watchInstruction(nil), SetupGate.instruction)
        // Set up on iPhone, but only one of the two apps was updated.
        packet.setupRevision = "old"
        XCTAssertFalse(SetupGate.watch(packet).permits(.watch))
        XCTAssertEqual(SetupGate.watchInstruction(packet), "Update Coastal on your iPhone and Apple Watch")
        packet.setupRevision = try XCTUnwrap(SetupGate.revision)
        XCTAssertTrue(SetupGate.watch(packet).permits(.watch))
        XCTAssertEqual(SetupGate.watchInstruction(packet), SetupGate.instruction)
    }

    func testDelayedWatchDataCannotRestoreErasedHistory() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let time = Date(timeIntervalSince1970: 1000)
        WatchReset.record(time, in: defaults)
        WatchReset.record(time.addingTimeInterval(-60), in: defaults)
        XCTAssertFalse(WatchReset.accepts(time, in: defaults))
        XCTAssertFalse(WatchReset.accepts(time.addingTimeInterval(-10), in: defaults))
        XCTAssertTrue(WatchReset.accepts(time.addingTimeInterval(1), in: defaults))
    }

    @MainActor func testExportKeepsRouteAndSetupWithoutHardwareIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let routes = RouteStore(directory: root, thumbnails: root)
        let peripheral = UUID()
        var prefs = Preferences()
        GarageStore.scope(&prefs, to: peripheral)
        prefs.profile.name = "Harbor"
        prefs.profile.reported = .miniX
        prefs.saveSetup(WheelSetup(name: "Cruise", mm: 90, teeth: 56, color: .orange))
        let ride = try XCTUnwrap(Ride(board: .demo, source: peripheral.uuidString + "/private-pack", setup: prefs.setup, at: .now))
        prefs.rides = [ride]
        var history = PassiveCalibration()
        history.trips = [CalibrationTrip(source: ride.source, setup: prefs.setup, mode: 2, miles: 3.75, initial: 80,
                                         remaining: 55, start: ride.start, end: ride.end, hidden: 0, celsius: 14)]
        history.charges = [ChargeEvent(source: ride.source, date: ride.end, from: 55, to: 90, minutes: 42, kind: .seen)]
        prefs.calibration = history
        var route = RideRoute(rideID: ride.id, start: ride.start)
        route.points = [RoutePoint(time: ride.start, latitude: 1.25, longitude: 2.5, horizontalAccuracy: 5)]
        try routes.save(route)
        let data = try RiderArchive.data(prefs: prefs, recent: [PlanPlace(name: "Pier", spot: Spot(lat: 1, lon: 2))], routes: routes).data
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["version"] as? Int, 1)
        XCTAssertEqual((json["dashboard"] as? [String: Any])?["version"] as? Int, 1)
        let historyJSON = try XCTUnwrap(json["passiveHistory"] as? [String: Any])
        let trip = try XCTUnwrap((historyJSON["trips"] as? [[String: Any]])?.first)
        let charge = try XCTUnwrap((historyJSON["charges"] as? [[String: Any]])?.first)
        XCTAssertEqual(trip["board"] as? String, prefs.profile.id.uuidString)
        XCTAssertEqual(trip["miles"] as? Double, 3.75)
        XCTAssertEqual(charge["board"] as? String, prefs.profile.id.uuidString)
        XCTAssertEqual(charge["minutes"] as? Int, 42)
        XCTAssertNil(trip["source"])
        XCTAssertNil(charge["source"])
        XCTAssertNil(historyJSON["chains"])
        let recording = try XCTUnwrap((json["rides"] as? [[String: Any]])?.first)
        XCTAssertEqual(recording["id"] as? String, ride.id.uuidString)
        XCTAssertEqual(recording["board"] as? String, prefs.profile.id.uuidString)
        XCTAssertEqual((recording["setup"] as? [String: Any])?["id"] as? String, prefs.activeSetup?.id.uuidString)
        let text = String(decoding: data, as: UTF8.self)
        for word in ["Harbor", "Cruise", "Pier", "latitude", "1.25"] { XCTAssertTrue(text.contains(word)) }
        for word in [peripheral.uuidString, "private-pack", "peripheral", "controllerRecords"] { XCTAssertFalse(text.contains(word)) }
    }

    @MainActor func testRestoredBoardKeepsHistoryWithoutPairing() throws {
        var prefs = Preferences()
        prefs.profile.reported = .miniX
        let id = prefs.profile.id
        let source = "profile:" + id.uuidString
        prefs.rides = try [source, source + "/pack", "profile:" + UUID().uuidString].map {
            try XCTUnwrap(Ride(board: .demo, source: $0, setup: prefs.setup, at: .now))
        }
        let data = try RiderArchive.data(prefs: prefs, recent: []).data
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rides = try XCTUnwrap(json["rides"] as? [[String: Any]])
        XCTAssertEqual(rides.compactMap { $0["board"] as? String }, [id.uuidString, id.uuidString])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("profile:"))
    }

    @MainActor func testDeletionIncludesRecoveryCopiesAndKeepsUnrelatedFiles() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RiderData(support: root, caches: root, defaults: defaults, domain: suite, temporary: root, widget: root)
        let history = ["Rides.json", "Rides.json.next", "Rides-\(UUID()).json.next", "Rides.json.unreadable-old",
                       "Rides-\(UUID()).json", "Rides-\(UUID()).json.unreadable-old", "Routes/old.journal", "Routes/old.heart.json",
                       "CoastalExport/archive.json", "widget.json", "RouteThumbnails/old.png", "trip.json", "Plan/transitComparisons.json"]
        let other = ["Garage.open", "Plan/recent.json.unreadable", "Board-\(UUID()).png", "Plan/recent.json", "Plan/places.json", "Timetable/active.json", "Timetable-sf/active.json"]
        for name in history + other + ["unrelated"] {
            let file = root.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: file)
        }
        for key in [DashboardLayout.key, "inProgress", "garageBackup-old", "paired", "plan.checks"] { defaults.set(true, forKey: key) }
        try store.erase(everything: false)
        for name in history { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: name).path), name) }
        for name in other { XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: name).path), name) }
        XCTAssertNil(defaults.object(forKey: "inProgress"))
        XCTAssertNil(defaults.object(forKey: "garageBackup-old"))
        XCTAssertTrue(defaults.bool(forKey: "paired"))
        XCTAssertTrue(defaults.bool(forKey: DashboardLayout.key))
        try store.erase(everything: true)
        for name in other { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: name).path), name) }
        XCTAssertNil(defaults.object(forKey: "garageBackup-old"))
        XCTAssertNil(defaults.object(forKey: "paired"))
        XCTAssertNil(defaults.object(forKey: DashboardLayout.key))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "unrelated").path))
    }
}
