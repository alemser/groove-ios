import Foundation

// The owner's backup of a board's data and settings (groove-system docs/backup.md):
// groove-catalog makes it, groove-updater restores it. Android has the same models.

/// `GET /system/backup`.
struct BackupStatus: Decodable, Equatable {
    /// When the last whole backup was downloaded from this board; nil before the first.
    var lastBackupAt: String?

    /// What the Backup section says under "Back Up Now".
    var lastBackupLine: String {
        guard let lastBackupAt else { return "Never backed up" }
        return "Last backup: \(Format.absolute(lastBackupAt))"
    }
}

/// Why a backup or a restore didn't happen, when the board's own answer isn't the reason.
enum BackupError: LocalizedError {
    /// The board's updater, which restores, is off or doesn't answer.
    case unavailable
    /// The phone couldn't keep the downloaded file.
    case onPhone

    var errorDescription: String? {
        switch self {
        case .unavailable: "This Oceano can't restore a backup right now: its update service isn't running."
        case .onPhone: "This phone couldn't keep the backup file."
        }
    }
}

/// How a restore ended (groove-updater's `last_restore.outcome`).
enum RestoreOutcome: String, UnknownTolerantDecodable {
    case restored
    /// The restored board did not come up; the copy taken before runs again.
    case rolledBack = "rolled_back"
    case unknown
}

/// groove-updater's last restore (`last_restore` in the update status).
struct RestoreResult: Decodable, Equatable {
    var at: String
    var outcome: RestoreOutcome
    /// When the restored backup was made.
    var createdAt: String?

    /// Tells this restore apart from any other, so the phone tells it once.
    var key: String { at }
}

/// The restore this phone sent is over once the board reports a restore other than
/// the one it reported before (`before`, the last restore's key then, nil for none).
func restoreFinished(before: String?, latest: RestoreResult?) -> Bool {
    guard let latest else { return false }
    return latest.key != before
}
