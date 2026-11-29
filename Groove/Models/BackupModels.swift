import Compression
import Foundation

// The owner's backup of a board's data and settings (groove-system docs/backup.md):
// groove-catalog makes it, groove-updater restores it. Android has the same models.

/// What a backup says of itself: its `backup.json`, the archive's first entry.
struct BackupInfo: Decodable, Equatable {
    var format: Int
    var createdAt: String
    /// The board it was made on.
    var hostname: String
    var release: String
    var catalogSchema: Int

    /// How many bytes from the start of a file `read(prefix:)` needs: `backup.json` is
    /// the first entry, a few hundred bytes compressed.
    static let prefixLength = 64 * 1024

    /// The `backup.json` at the start of a backup file (a gzip'd tar whose first entry
    /// it is), from the file's first bytes; nil for a file that isn't an Oceano backup.
    static func read(prefix: Data) -> BackupInfo? {
        let bytes = [UInt8](prefix)
        guard let start = gzipPayloadStart(bytes) else { return nil }
        let tar = inflateRaw(Data(bytes[start...]), limit: tarBlock + maxInventory)
        guard tar.count >= tarBlock,
              tarString(tar[0..<100]) == "backup.json",
              let size = Int(tarString(tar[124..<136]).trimmingCharacters(in: .whitespaces), radix: 8),
              size <= maxInventory, tar.count >= tarBlock + size
        else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try? decoder.decode(BackupInfo.self, from: tar[tarBlock..<(tarBlock + size)])
    }

    /// The backup was made on another board than the one connected, by the name it was
    /// found by on the network (`connectedName`; empty when its address was typed in, and
    /// then nothing can be told). A name found on the network can carry the "-2" a name
    /// clash adds to the board's hostname.
    func isFromAnotherBoard(connectedName: String) -> Bool {
        let connected = connectedName.trimmingCharacters(in: .whitespaces).lowercased()
        let host = hostname.lowercased()
        guard !connected.isEmpty, connected != host else { return false }
        let suffix = connected.dropFirst(host.count + 1)
        return !(connected.hasPrefix(host + "-") && !suffix.isEmpty && suffix.allSatisfy(\.isNumber))
    }
}

/// A tar header block.
private let tarBlock = 512
/// Bounds what is read of `backup.json`: a few hundred bytes on a board.
private let maxInventory = 16 * 1024

/// A NUL-terminated field of a tar header.
private func tarString(_ field: Data) -> String {
    String(decoding: field.prefix { $0 != 0 }, as: UTF8.self)
}

/// Where the deflate stream starts in gzip `bytes` (RFC 1952), past its header; nil when
/// they aren't gzip.
private func gzipPayloadStart(_ bytes: [UInt8]) -> Int? {
    guard bytes.count > 10, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { return nil }
    let flags = bytes[3]
    var i = 10
    if flags & 0x04 != 0 { // FEXTRA
        guard i + 2 <= bytes.count else { return nil }
        i += 2 + (Int(bytes[i]) | Int(bytes[i + 1]) << 8)
    }
    for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 { // FNAME, FCOMMENT
        while i < bytes.count, bytes[i] != 0 { i += 1 }
        i += 1
    }
    if flags & 0x02 != 0 { i += 2 } // FHCRC
    return i < bytes.count ? i : nil
}

/// The first `limit` bytes (about) that raw deflate `input` inflates to; as much as it
/// holds when cut short.
private func inflateRaw(_ input: Data, limit: Int) -> Data {
    let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    defer { stream.deallocate() }
    guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
        return Data()
    }
    defer { compression_stream_destroy(stream) }
    let chunk = 16 * 1024
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
    defer { buffer.deallocate() }
    var out = Data()
    input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
        stream.pointee.src_ptr = base
        stream.pointee.src_size = raw.count
        while out.count < limit {
            stream.pointee.dst_ptr = buffer
            stream.pointee.dst_size = chunk
            let status = compression_stream_process(stream, 0)
            let produced = chunk - stream.pointee.dst_size
            out.append(buffer, count: produced)
            if status != COMPRESSION_STATUS_OK || produced == 0 { break }
        }
    }
    return out
}

/// `GET /system/backup`.
struct BackupStatus: Decodable, Equatable {
    /// When the last whole backup was downloaded from this board; nil before the first.
    var lastBackupAt: String?
}

/// Why a backup or a restore didn't happen, when the board's own answer isn't the reason.
enum BackupError: LocalizedError {
    /// The board's updater, which restores, is off or doesn't answer.
    case unavailable
    /// The phone couldn't keep the downloaded file.
    case onPhone
    /// The file picked to restore has no `backup.json` first: it isn't an Oceano backup.
    case notABackup

    var errorDescription: String? {
        switch self {
        case .unavailable: "This Oceano can't restore a backup right now: its update service isn't running."
        case .onPhone: "This phone couldn't keep the backup file."
        case .notABackup: "This file isn't an Oceano backup."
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

    /// Tells this restore apart from any other, so the phone tells it once.
    var key: String { at }
}

/// What the app says while the board restores a backup: Settings' Updates line and its
/// Backup section say the same. Android too.
let restoringLine = "Restoring — Oceano will be unreachable for a minute"

/// The restore this phone sent is over once the board reports a restore other than
/// the one it reported before (`before`, the last restore's key then, nil for none).
func restoreFinished(before: String?, latest: RestoreResult?) -> Bool {
    guard let latest else { return false }
    return latest.key != before
}
