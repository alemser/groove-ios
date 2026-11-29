import XCTest
@testable import Groove

/// The owner's backup (groove-system docs/backup.md): the download and the restore as
/// the app sends them, and what the app says about them.
final class BackupTests: XCTestCase {
    override func tearDown() {
        StubProtocol.reset()
        super.tearDown()
    }

    private let archive = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff, 1, 2, 3])

    private func downloadBackup() async throws -> URL {
        try await StubProtocol.withCatalog { try await $0.downloadBackup(into: StubProtocol.scratch("backup")) }
    }

    private func restore(_ file: URL) async throws {
        try await StubProtocol.withCatalog { try await $0.restoreBackup(file) }
    }

    private func fileToRestore() throws -> URL {
        let dir = StubProtocol.scratch("restore")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("oceano-backup-oceano-0003-20261129-2030.tar.gz")
        try archive.write(to: file)
        return file
    }

    // MARK: Backing up

    func testTheBackupKeepsTheBoardsNameAndOnlyTheLatestStays() async throws {
        StubProtocol.answer = (200, ["Content-Disposition": "attachment; filename=oceano-backup-oceano-0003-20261129-2030.tar.gz"], archive)
        _ = try await downloadBackup()
        StubProtocol.answer = (200, ["Content-Disposition": "attachment; filename=oceano-backup-oceano-0003-20261129-2045.tar.gz"], archive)
        let file = try await downloadBackup()
        XCTAssertEqual(StubProtocol.lastPath, "/system/backup/download")
        XCTAssertEqual(file.lastPathComponent, "oceano-backup-oceano-0003-20261129-2045.tar.gz")
        XCTAssertEqual(try Data(contentsOf: file), archive)
        let kept = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        XCTAssertEqual(kept, [file.lastPathComponent], "an earlier backup stays on the phone")
    }

    func testABackupWithoutANameGetsOne() async throws {
        StubProtocol.answer = (200, [:], archive)
        let file = try await downloadBackup()
        XCTAssertEqual(file.lastPathComponent, "oceano-backup.tar.gz")
    }

    /// One download at a time on the board: a second one is refused in its own words.
    func testABusyBoardSaysWhy() async {
        StubProtocol.answer = (409, [:], Data(#"{"error":"A backup is already being made."}"#.utf8))
        do {
            _ = try await downloadBackup()
            XCTFail("a 409 read as a backup")
        } catch {
            XCTAssertEqual(error.localizedForDisplay, "A backup is already being made.")
        }
    }

    func testTheLastBackupLine() throws {
        let never = try APIClient.decoder.decode(BackupStatus.self, from: Data(#"{"last_backup_at":null}"#.utf8))
        XCTAssertEqual(BackupSection.lastBackupLine(never.lastBackupAt), "Never backed up")
        let done = try APIClient.decoder.decode(BackupStatus.self, from: Data(#"{"last_backup_at":"2026-11-29T20:30:00Z"}"#.utf8))
        XCTAssertEqual(BackupSection.lastBackupLine(done.lastBackupAt), "Last backup: \(Format.absolute("2026-11-29T20:30:00Z"))")
    }

    // MARK: Restoring

    func testTheRestoreSendsTheFileAsItIs() async throws {
        StubProtocol.answer = (202, ["Content-Type": "application/json"], Data("{}".utf8))
        try await restore(try fileToRestore())
        XCTAssertEqual(StubProtocol.lastPath, "/system/restore")
        XCTAssertEqual(StubProtocol.lastMethod, "POST")
        XCTAssertEqual(StubProtocol.lastContentType, "application/gzip")
        XCTAssertEqual(StubProtocol.lastBody, archive)
    }

    /// The board's refusals (a record playing, a file it can't restore) read as it says them.
    func testARefusedRestoreSaysWhy() async throws {
        let file = try fileToRestore()
        for (status, sentence) in [(409, "A record is playing: restore once it ends."), (422, "This file is not an Oceano backup.")] {
            StubProtocol.answer = (status, [:], Data(#"{"error":"\#(sentence)"}"#.utf8))
            do {
                try await restore(file)
                XCTFail("a \(status) read as a restore")
            } catch {
                XCTAssertEqual(error.localizedForDisplay, sentence)
            }
        }
    }

    func testABoardWithoutTheUpdaterSaysItCantRestore() async throws {
        let file = try fileToRestore()
        for status in [502, 503] {
            StubProtocol.answer = (status, [:], Data("updater unreachable\n".utf8))
            do {
                try await restore(file)
                XCTFail("a \(status) read as a restore")
            } catch {
                XCTAssertEqual(error.localizedForDisplay, "This Oceano can't restore a backup right now: its update service isn't running.")
            }
        }
    }

    // MARK: How the restore ended

    private func status(lastRestore: String?, phase: String = "idle") throws -> UpdateStatus {
        let json = """
        {"preference":"ask_first","phase":"\(phase)","waiting_for":"","installed":{"release":"2026.11.5"},
         "available":null,"approved_release":"","ask_user":false,"last_check":null,"last_result":null,
         "time_zone":"","last_restore":\(lastRestore ?? "null")}
        """
        return try APIClient.decoder.decode(UpdateStatus.self, from: Data(json.utf8))
    }

    private let restored = #"{"at":"2026-11-29T20:40:00Z","outcome":"restored","created_at":"2026-11-29T20:30:00Z"}"#

    func testARestoreIsToldOnce() throws {
        let s = try status(lastRestore: restored)
        let notice = UpdateNotice.next(for: s, seen: UpdateNoticeMemory(), questionDeferred: false)
        XCTAssertEqual(notice?.title, "Backup restored")
        XCTAssertEqual(notice?.message, "Oceano has the data and settings of the backup again.")
        XCTAssertNil(UpdateNotice.next(
            for: s, seen: UpdateNoticeMemory(acknowledgedRestore: s.lastRestore?.key), questionDeferred: false
        ))
    }

    func testARestoreThatDidNotComeUpSaysTheBoardIsAsItWas() throws {
        let s = try status(lastRestore: #"{"at":"2026-11-29T20:40:00Z","outcome":"rolled_back","created_at":"2026-11-29T20:30:00Z"}"#)
        let notice = UpdateNotice.next(for: s, seen: UpdateNoticeMemory(), questionDeferred: false)
        XCTAssertEqual(notice?.title, "Restore didn't work")
        XCTAssertEqual(notice?.message, "The restore didn't work; Oceano is back as it was.")
    }

    /// An outcome a newer updater adds says nothing rather than something wrong.
    func testAnUnknownOutcomeIsNotTold() throws {
        let s = try status(lastRestore: #"{"at":"2026-11-29T20:40:00Z","outcome":"partly","created_at":null}"#)
        XCTAssertEqual(s.lastRestore?.outcome, .unknown)
        XCTAssertNil(UpdateNotice.next(for: s, seen: UpdateNoticeMemory(), questionDeferred: false))
    }

    /// An updater older than the field reports no restore.
    func testAnUpdaterWithoutTheFieldReportsNoRestore() throws {
        XCTAssertNil(try status(lastRestore: nil).lastRestore)
    }

    /// Any phone sees a restore running on the board (groove-updater's `restoring` phase),
    /// and keeps reading the status until it ends.
    func testARestoringBoardSaysSoInUpdates() throws {
        let s = try status(lastRestore: nil, phase: "restoring")
        XCTAssertEqual(s.phase, .restoring)
        XCTAssertEqual(s.statusLine(seen: UpdateNoticeMemory()), "Restoring — Oceano will be unreachable for a minute")
        XCTAssertTrue(s.isChanging)
        XCTAssertFalse(s.canApprove, "nothing installs while a backup is restored")
    }

    func testTheRestoreIsOverOnceTheBoardReportsAnotherOne() throws {
        let latest = try status(lastRestore: restored).lastRestore
        XCTAssertFalse(restoreFinished(before: nil, latest: nil), "the board isn't answering yet")
        XCTAssertFalse(restoreFinished(before: "2026-11-29T20:40:00Z", latest: latest), "still the one from before")
        XCTAssertTrue(restoreFinished(before: nil, latest: latest))
        XCTAssertTrue(restoreFinished(before: "2026-11-01T10:00:00Z", latest: latest))
    }
}
