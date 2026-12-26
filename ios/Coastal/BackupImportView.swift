import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

struct BackupImportButton: View {
    let session: BoardSession
    let plan: PlanModel
    @State private var picking = false
    @State private var reading: Task<Void, Never>?
    @State private var selection: Selection?
    @State private var result: String?

    private struct Selection: Identifiable {
        let id = UUID()
        let backup: BackupImport
        let preview: BackupImport.Preview
    }

    var body: some View {
        Button { picking = true } label: {
            Text(session.importing ? "Importing…" : reading == nil ? "Import a backup" : "Reading backup…")
        }
        .tint(Color.ink)
        .accessibilityIdentifier("importBackup")
        .disabled(reading != nil || session.importing || session.riderDataUnavailable || !session.canSwitchBoard || session.demo)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { choice in
            reading = Task {
                defer { reading = nil }
                do {
                    let url = try choice.get()
                    let backup = try await Task.detached(priority: .userInitiated) { try Self.read(url) }.value
                    try Task.checkCancellation()
                    selection = Selection(backup: backup, preview: backup.preview(in: session.prefs, saved: plan.saved))
                } catch {
                    guard !Task.isCancelled, (error as? CocoaError)?.code != .userCancelled else { return }
                    Logger(subsystem: "Coastal", category: "Import").error("Backup read failed, code \((error as NSError).code)")
                    result = "Couldn’t read this file. Choose a Coastal backup up to 64 MB."
                }
            }
        }
        .onDisappear { reading?.cancel() }
        .sheet(item: $selection) { item in
            NavigationStack {
                List {
                    Section {
                        LabeledContent("Boards", value: String(item.preview.boards))
                        LabeledContent("Wheel setups", value: String(item.preview.setups))
                        LabeledContent("Rides", value: String(item.preview.rides))
                        LabeledContent("Trips", value: String(item.preview.trips))
                        LabeledContent("Saved places", value: String(item.preview.places))
                    } header: { Text("New") } footer: { Text("Heart rate, pairing and phone settings aren’t imported.") }
                    Section {
                        LabeledContent("Already saved", value: String(item.preview.skipped))
                        NavigationLink("What a backup brings") { FactsPage(title: "What a backup brings", facts: Facts.backup) }
                    }
                    if !item.preview.empty {
                        Button("Import new items") {
                            selection = nil
                            Task { await restore(item) }
                        }
                            .accessibilityIdentifier("confirmBackupImport")
                    }
                }
                .scrollContentBackground(.hidden).background(Color.road)
                .navigationTitle("Review backup")
                .navigationBarTitleDisplayMode(.inline)
                .solidTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(item.preview.empty ? "Done" : "Cancel") { selection = nil }
                    }
                }
            }
            .sessionAlerts(session)
        }
        if let result { Text(result).foregroundStyle(Color.quiet).accessibilityIdentifier("backupResult") }
    }

    private func restore(_ item: Selection) async {
        result = nil
        do {
            try await session.restore(item.backup, plan: plan, preview: item.preview)
            result = "New items added."
        } catch SavedPlaceStore.Problem.full {
            result = "Everything else was added, but Coastal keeps up to \(SavedPlaceStore.limit) saved places. Delete some, then import again."
        } catch {
            Logger(subsystem: "Coastal", category: "Import").error("Backup not saved, code \((error as NSError).code)")
            result = "Couldn’t add everything. Free some space and try again."
        }
    }

    private nonisolated static func read(_ url: URL) throws -> BackupImport {
        guard url.isFileURL else { throw BackupImport.Problem.invalid }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= BackupImport.byteLimit else {
            throw BackupImport.Problem.invalid
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: BackupImport.byteLimit + 1) else { throw BackupImport.Problem.invalid }
        return try BackupImport(data: bytes)
    }
}
