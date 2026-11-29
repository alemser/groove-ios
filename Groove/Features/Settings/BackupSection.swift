import SwiftUI
import Observation
import UniformTypeIdentifiers

/// The owner's backup of the board (groove-system docs/backup.md): one tap downloads
/// the data and settings to the phone, where the person saves it; another sends one
/// back. Nothing stays on the board. Absent on a board that can't make one.
///
/// The screen that shows it owns `model` and loads it: this view exists only once the
/// board answered, so it can't start the loading itself.
struct BackupSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(UpdateCenter.self) private var updates
    @Bindable var model: BackupModel
    @State private var choosingFile = false

    var body: some View {
        if let status = model.status {
            content(status)
                .sheet(item: $model.exported, onDismiss: { model.discardExport() }) { file in
                    ShareSheet(file: file)
                }
                .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.gzip, .data]) { result in
                    if case let .success(url) = result { Task { await model.choose(url) } }
                }
                .confirmationDialog(
                    "Restore this backup?",
                    isPresented: Binding(get: { model.pending != nil }, set: { if !$0 { model.pending = nil } }),
                    titleVisibility: .visible,
                    presenting: model.pending
                ) { pending in
                    Button("Restore", role: .destructive) {
                        Task { await model.restore(pending.file, updates: updates) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { pending in
                    Text(Self.restoreQuestion(pending.info, connectedName: settings.deviceName))
                }
        }
    }

    /// The line under "Back Up Now". Android says the same.
    static func lastBackupLine(_ at: String?) -> String {
        guard let at else { return "Never backed up" }
        return "Last backup: \(Format.absolute(at))"
    }

    /// What the confirmation says about the backup picked: whose and when, a warning when
    /// it is another board's, then what restoring does. Android says the same.
    static func restoreQuestion(_ info: BackupInfo, connectedName: String) -> String {
        let made = "The backup of \(info.hostname), made \(Format.absolute(info.createdAt))."
        let other = info.isFromAnotherBoard(connectedName: connectedName)
            ? " It comes from another Oceano: this one's library and settings become that one's."
            : ""
        return made + other + " Oceano restarts, and its current data and settings are replaced by the backup's. It can't be reached for about a minute."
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

/// A backup file picked to restore, and what it says of itself.
struct PendingRestore: Identifiable {
    let file: URL
    let info: BackupInfo
    var id: URL { file }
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
    /// The backup picked to restore, while the confirmation asks.
    var pending: PendingRestore?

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

    /// The share sheet closed: the file is the person's now, or they chose not to keep
    /// it. Tens of MB go off the main thread.
    func discardExport() {
        let directory = Self.directory
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: directory) }
    }

    /// The person picked `file` to restore: what it says of itself is read first, so the
    /// confirmation can name it, and a file that isn't a backup is refused on the phone.
    func choose(_ file: URL) async {
        let info = await Task.detached(priority: .userInitiated) { Self.info(of: file) }.value
        guard let info else {
            messages?.error(BackupError.notABackup)
            return
        }
        pending = PendingRestore(file: file, info: info)
    }

    /// The `backup.json` of `file`, from its first bytes.
    nonisolated private static func info(of file: URL) -> BackupInfo? {
        // A file from the Files picker is readable only while its access is open.
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: BackupInfo.prefixLength)).flatMap(BackupInfo.decode(prefix:))
    }

    /// Sends `file` to the board, which restores it and restarts; `updates` then reads
    /// the board until it says how the restore ended. A failure offers no Retry: an
    /// answer lost on the way would restart the board a second time unconfirmed, so
    /// trying again goes through the confirmation.
    func restore(_ file: URL, updates: UpdateCenter) async {
        guard let settings, let messages else { return }
        isUploading = true
        defer { isUploading = false }
        // A file from the Files picker is readable only while its access is open.
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        do {
            updates.restoreStarted(try await CatalogService(settings: settings).restoreBackup(file))
        } catch {
            messages.error(error)
        }
    }
}

extension BackupInfo {
    /// What a backup file says of itself, from its first bytes, decoded as every board
    /// answer is; nil for a file that isn't an Oceano backup.
    static func decode(prefix: Data) -> BackupInfo? {
        inventory(prefix: prefix).flatMap { try? APIClient.decoder.decode(BackupInfo.self, from: $0) }
    }
}
