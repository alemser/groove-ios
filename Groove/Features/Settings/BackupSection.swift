import SwiftUI
import Observation
import UniformTypeIdentifiers

/// The owner's backup of the board (groove-system docs/backup.md): one tap downloads
/// the data and settings to the phone, where the person saves it; another sends one
/// back. Nothing stays on the board. Absent on a board that can't make one.
struct BackupSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(UpdateCenter.self) private var updates
    @State private var model = BackupModel()
    @State private var choosingFile = false
    @State private var fileToRestore: URL?

    var body: some View {
        Group {
            if let status = model.status {
                content(status)
            }
        }
        .task {
            model.configure(settings, messages: messages)
            await model.load()
        }
        .sheet(item: $model.exported, onDismiss: { model.discardExport() }) { file in
            ShareSheet(file: file)
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.gzip, .data]) { result in
            if case let .success(url) = result { fileToRestore = url }
        }
        .confirmationDialog(
            "Restore this backup?",
            isPresented: Binding(get: { fileToRestore != nil }, set: { if !$0 { fileToRestore = nil } }),
            titleVisibility: .visible,
            presenting: fileToRestore
        ) { file in
            Button("Restore", role: .destructive) {
                Task { await model.restore(file, updates: updates) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Oceano restarts, and its current data and settings are replaced by the backup's. It can't be reached for about a minute.")
        }
    }

    /// The line under "Back Up Now". Android says the same.
    static func lastBackupLine(_ at: String?) -> String {
        guard let at else { return "Never backed up" }
        return "Last backup: \(Format.absolute(at))"
    }

    private func content(_ status: BackupStatus) -> some View {
        Section {
            Button {
                Task { await model.backUp() }
            } label: {
                Label(model.isBackingUp ? "Preparing Backup…" : "Back Up Now", systemImage: "externaldrive.badge.plus")
            }
            .disabled(model.isBusy || updates.isRestoring)
            Text(Self.lastBackupLine(status.lastBackupAt))
                .font(.subheadline)
                .foregroundStyle(Brand.muted)
            Button {
                choosingFile = true
            } label: {
                Label(model.isUploading ? "Sending Backup…" : "Restore from Backup…", systemImage: "arrow.counterclockwise.circle")
            }
            .disabled(model.isBusy || updates.isRestoring)
            if updates.isRestoring {
                Text(restoringLine)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Brand.text)
            }
        } header: {
            Text("Backup")
        } footer: {
            Text("Your library, plays, settings and taught remote codes, in one file for you to keep. Nothing stays on Oceano, and it doesn't back up on its own. The file holds your recognition providers' keys: keep it private.")
                .foregroundStyle(Brand.muted)
        }
    }
}

@MainActor
@Observable
final class BackupModel {
    /// Nil until the board answers, and on a board that can't make a backup.
    var status: BackupStatus?
    var isBackingUp = false
    var isUploading = false
    /// The downloaded backup, while the share sheet offers it.
    var exported: SharedFile?

    var isBusy: Bool { isBackingUp || isUploading }

    private var settings: AppSettings?
    private var messages: MessageCenter?

    /// Where a downloaded backup waits for the share sheet; emptied once it closes.
    private static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("backup", isDirectory: true)

    func configure(_ settings: AppSettings, messages: MessageCenter) {
        self.settings = settings
        self.messages = messages
    }

    func load() async {
        guard let settings, settings.isConfigured else { return }
        // A board without the route (older catalog) shows no Backup section; a
        // transient failure keeps what was shown.
        status = (try? await CatalogService(settings: settings).backupStatus()) ?? status
    }

    /// Downloads a backup and offers it to the share sheet, where the person saves it.
    /// Busy from inside the attempt, so the message's Retry shows it as the first try.
    func backUp() async {
        guard let settings, let messages else { return }
        let service = CatalogService(settings: settings)
        await messages.attempt {
            self.isBackingUp = true
            defer { self.isBackingUp = false }
            self.exported = SharedFile(url: try await service.downloadBackup(into: Self.directory))
            self.status = (try? await service.backupStatus()) ?? self.status
        }
    }

    /// The share sheet closed: the file is the person's now, or they chose not to keep it.
    func discardExport() {
        try? FileManager.default.removeItem(at: Self.directory)
    }

    /// Sends `file` to the board, which restores it and restarts; `updates` then reads
    /// the board until it says how the restore ended.
    func restore(_ file: URL, updates: UpdateCenter) async {
        guard let settings, let messages else { return }
        let service = CatalogService(settings: settings)
        await messages.attempt {
            self.isUploading = true
            defer { self.isUploading = false }
            // A file from the Files picker is readable only while its access is open.
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            try await service.restoreBackup(file)
            updates.restoreStarted()
        }
    }
}
