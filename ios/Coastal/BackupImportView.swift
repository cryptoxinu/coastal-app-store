import Foundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

struct BackupImportButton: View {
    let session: BoardSession
    @State private var picking = false
    @State private var reading: Task<Void, Never>?
    @State private var importing = false
    @State private var selection: Selection?
    @State private var result: String?

    private struct Selection: Identifiable {
        let id = UUID()
        let backup: BackupImport
        let preview: BackupImport.Preview
    }

    var body: some View {
        Button { picking = true } label: {
            Label(importing ? "Importing…" : reading == nil ? "Import a backup" : "Reading backup…", systemImage: "square.and.arrow.down")
        }
        .accessibilityIdentifier("importBackup")
        .disabled(reading != nil || importing || session.riderDataUnavailable || !session.canSwitchBoard || session.demo)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { choice in
            reading = Task {
                defer { reading = nil }
                do {
                    let url = try choice.get()
                    let backup = try await Task.detached(priority: .userInitiated) { try Self.read(url) }.value
                    try Task.checkCancellation()
                    selection = Selection(backup: backup, preview: backup.preview(in: session.prefs))
                } catch {
                    guard !Task.isCancelled, (error as? CocoaError)?.code != .userCancelled else { return }
                    Logger(subsystem: "Coastal", category: "Import").error("Backup read failed, code \((error as NSError).code)")
                    result = "Couldn’t read this file. Choose a Coastal version 1 JSON backup up to 64 MB."
                }
            }
        }
        .onDisappear { reading?.cancel() }
        .sheet(item: $selection) { item in
            NavigationStack {
                List {
                    Section("To add") {
                        LabeledContent("Boards", value: String(item.preview.boards))
                        LabeledContent("Wheel setups", value: String(item.preview.setups))
                        LabeledContent("Rides", value: String(item.preview.rides))
                        LabeledContent("Trips", value: String(item.preview.trips))
                    }
                    Section {
                        Text("\(item.preview.skipped) items already saved. Your existing items stay as they are.")
                        Text("Photos and routes come with new boards and rides. Pair your board, then choose Same board, new controller in Garage.")
                        Text("Pairing, permissions, agreements, heart rate, recent places and phone settings stay on the original phone.")
                    }
                    if !item.preview.empty {
                        Button("Import new items") {
                            selection = nil
                            Task { await restore(item) }
                        }
                            .accessibilityIdentifier("confirmBackupImport")
                    }
                }
                .navigationTitle("Review backup")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(item.preview.empty ? "Done" : "Cancel") { selection = nil }
                    }
                }
            }
        }
        if let result { Text(result).foregroundStyle(Color.quiet).accessibilityIdentifier("backupResult") }
    }

    private func restore(_ item: Selection) async {
        guard !importing else { return }
        importing = true
        result = nil
        defer { importing = false }
        do {
            try await session.restore(item.backup, preview: item.preview)
            result = "New items added. Open Garage to see your boards."
        } catch {
            Logger(subsystem: "Coastal", category: "Import").error("Backup not saved, code \((error as NSError).code)")
            result = "Couldn’t add these items. Check free space and review the backup again."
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
