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

    @discardableResult
    private func restore(_ file: URL) async throws -> UpdateStatus {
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
        StubProtocol.answer = (409, ["Content-Type": "application/json"], Data(#"{"error":"A backup is already being downloaded. Try again in a minute."}"#.utf8))
        do {
            _ = try await downloadBackup()
            XCTFail("a 409 read as a backup")
        } catch {
            XCTAssertEqual(error.localizedForDisplay, "A backup is already being downloaded. Try again in a minute.")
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
        StubProtocol.answer = (202, ["Content-Type": "application/json"], Data(statusJSON(lastRestore: nil, phase: "restoring").utf8))
        let accepted = try await restore(try fileToRestore())
        XCTAssertEqual(accepted.phase, .restoring, "the board's answer is its status")
        XCTAssertEqual(StubProtocol.lastPath, "/system/restore")
        XCTAssertEqual(StubProtocol.lastMethod, "POST")
        XCTAssertEqual(StubProtocol.lastContentType, "application/gzip")
        XCTAssertEqual(StubProtocol.lastBody, archive)
    }

    /// A backup is tens of MB: a successful answer is never read into memory, only a
    /// refusal's body (review of 2026-11-29: the download read every backup whole).
    func testASuccessfulAnswerIsNotReadIntoMemory() throws {
        var read = false
        func body() -> Data {
            read = true
            return Data(#"{"error":"A backup is already being downloaded. Try again in a minute."}"#.utf8)
        }
        let url = URL(string: "http://\(StubProtocol.host)/system/backup/download")!
        _ = try APIClient.validated(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, body: body())
        XCTAssertFalse(read, "a successful download was read into memory")
        XCTAssertThrowsError(try APIClient.validated(HTTPURLResponse(url: url, statusCode: 409, httpVersion: nil, headerFields: nil)!, body: body()))
        XCTAssertTrue(read, "a refusal's sentence is read")
    }

    /// A restore is never sent again by a Retry: a lost answer would restart the board a
    /// second time without the person confirming. Trying again goes through the dialog.
    @MainActor
    func testAFailedRestoreOffersNoRetry() async throws {
        let file = try fileToRestore()
        StubProtocol.answer = (409, [:], Data(#"{"error":"Something is playing. Restore once it ends."}"#.utf8))
        let messages = MessageCenter()
        try await StubProtocol.withSettings { settings in
            let model = BackupModel()
            model.configure(settings, messages: messages)
            await model.restore(file, updates: UpdateCenter())
        }
        XCTAssertEqual(messages.current?.text, "Something is playing. Restore once it ends.")
        XCTAssertNil(messages.current?.action, "a failed restore offers Retry")
    }

    /// The board answers the restore with its status: that is what the restore is over
    /// against, even when this phone never read the status before (review of 2026-11-29:
    /// the first read after the restart, still reporting the earlier restore, ended it).
    @MainActor
    func testTheRestoreIsNotOverWhileTheBoardReportsTheEarlierOne() async throws {
        let file = try fileToRestore()
        let earlier = #"{"at":"2026-11-01T10:00:00Z","outcome":"restored","created_at":"2026-10-30T09:00:00Z"}"#
        StubProtocol.answer = (202, ["Content-Type": "application/json"], Data(statusJSON(lastRestore: earlier).utf8))
        let updates = UpdateCenter()
        try await StubProtocol.withSettings { settings in
            let messages = MessageCenter()
            updates.configure(settings, messages: messages)
            let model = BackupModel()
            model.configure(settings, messages: messages)
            await model.restore(file, updates: updates)
            await updates.refresh()
        }
        updates.stop()
        XCTAssertTrue(updates.isRestoring, "the earlier restore read as this one's end")
    }

    /// The board's refusals read as it says them: groove-catalog's and groove-updater's
    /// `{"error"}` sentences, written for the owner.
    func testARefusedRestoreSaysWhy() async throws {
        let file = try fileToRestore()
        for (status, sentence) in [
            (409, "Something is playing. Restore once it ends."),
            (413, "This file is too large to be an Oceano backup."),
            (422, "This backup comes from a newer Oceano. Update this Oceano, then restore it."),
        ] {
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

    // MARK: The backup picked to restore

    /// The first 600 bytes of a backup made on oceano-0003 on 2026-11-29: its gzip
    /// header, `backup.json`, and the start of `catalog.db` (its schema; nothing private).
    /// groove-android reads the same bytes (`fixtures/backup-prefix-oceano-0003.bin`).
    private let boardBackupPrefix = Data(base64Encoded: [
        "H4sIAAAAAAAA/+y9C3hcVfU3vGbOTCZzb4ESCpSeppQmdpLsvc89iJC2aQkkvSTpLVCGycxJMu1c0plJm7RUnMm9VwoiIiIooiIgICIgInIVBB",
        "QBkYuIIiAKKoiCgOj3rDOTNJdJWhRf/5/OemDvdfbZZ6291/qttfc5c3LaGghu7uqs3JSMx+DfRYQQIouiURNCJtaEKgpQSSACpZQoBAilIiHA",
        "k3/biMZQVzIVSAD5l3VNnNz/T2iHg+dL2+KJaCBVWs1THx4GE3ogpYf8RlMpI0yuoLSCac2MVEtatSC3lBr9OuLJVCwQ1bFXPKgHYvEKQoiQPZ",
        "nQI3ogaZzLNgQDqUAk3u5PBjv0aACVyY6d/+np/89TWziiJ6u2BhJVkXBrVXsiHt+qV+RcVZWrK0Ot/5KOMfFPFWGkZlgLssCMcDkY/wwIlSVZ",
        "KcT//wtqWl0fTul8NgPwAswAkwlO43kAMAPYPjem6xIAsIw5Nh2GeDNUXvyQFS/0vo7H1d73vW973/S+br2Su9c8mxuCe2EP7Ml2ltxFJXXzTR",
        "COhfTu5JZIOKX7A12puHHs12OJcLDDvynemvTTMQeeTJPTVlJVZepbkwq0RvRooNMfjqUSAX9Cbw/HY8lJDa4ljbU1zbV8c83i+lp+0mm+zGEP",
        "h/i6Fc21y2sb+VWNdQ01jRv4M2s38DVrmlfWrVjSWNtQu6LZ57DjtclIPOUf03/FymZ+xZr6er6xdlltY+2KJbVN/Ei/ZFk4VM6vXMEvra2vba",
        "7ll9Q0LalZWutz2BGFKX+8rS2pp/zR",
    ].joined())!

    func testABoardBackupSaysWhoseAndWhen() throws {
        let info = try XCTUnwrap(BackupInfo.decode(prefix: boardBackupPrefix))
        XCTAssertEqual(info, BackupInfo(format: 1, createdAt: "2026-11-29T20:59:36Z", hostname: "oceano-0003", release: "", catalogSchema: 16))
    }

    /// A file that isn't a backup is refused on the phone, before anything is sent.
    func testAFileThatIsNotABackupHasNoInfo() {
        XCTAssertNil(BackupInfo.decode(prefix: Data("not a backup".utf8)))
        XCTAssertNil(BackupInfo.decode(prefix: archive), "gzip that doesn't hold backup.json first")
        XCTAssertNil(BackupInfo.decode(prefix: Data()))
    }

    /// The connected board is known by the name it was found by: its hostname, with the
    /// "-2" a name clash adds; a board entered by its address can't be told apart.
    func testABackupOfAnotherBoardIsTold() throws {
        let info = try XCTUnwrap(BackupInfo.decode(prefix: boardBackupPrefix))
        for same in ["oceano-0003", "OCEANO-0003", "oceano-0003-2", ""] {
            XCTAssertFalse(info.isFromAnotherBoard(connectedName: same), same)
        }
        for other in ["oceano-8efc", "oceano-0003x", "oceano-0003-a", "oceano-00"] {
            XCTAssertTrue(info.isFromAnotherBoard(connectedName: other), other)
        }
        let date = Format.absolute("2026-11-29T20:59:36Z")
        XCTAssertEqual(
            BackupSection.restoreQuestion(info, connectedName: "oceano-0003"),
            "The backup of oceano-0003, made \(date). Oceano restarts, and its current data and settings are replaced by the backup's. It can't be reached for about a minute."
        )
        XCTAssertEqual(
            BackupSection.restoreQuestion(info, connectedName: "oceano-8efc"),
            "The backup of oceano-0003, made \(date). It comes from another Oceano: this one's library and settings become that one's. Oceano restarts, and its current data and settings are replaced by the backup's. It can't be reached for about a minute."
        )
    }

    @MainActor
    func testAFilePickedThatIsNotABackupIsRefusedOnThePhone() async throws {
        let dir = StubProtocol.scratch("picked")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("notes.txt")
        try Data("not a backup".utf8).write(to: file)
        let messages = MessageCenter()
        let model = BackupModel()
        model.configure(AppSettings(), messages: messages)
        await model.choose(file)
        XCTAssertNil(model.pending)
        XCTAssertEqual(messages.current?.text, "This file isn't an Oceano backup.")
        let backup = dir.appendingPathComponent("oceano-backup.tar.gz")
        try boardBackupPrefix.write(to: backup)
        await model.choose(backup)
        XCTAssertEqual(model.pending?.info.hostname, "oceano-0003")
    }

    // MARK: How the restore ended

    /// groove-updater's status as the board sends it, `last_restore` and `phase` set.
    private func statusJSON(lastRestore: String?, phase: String = "idle") -> String {
        """
        {"preference":"ask_first","phase":"\(phase)","waiting_for":"","installed":{"release":"2026.11.5"},
         "available":null,"approved_release":"","ask_user":false,"last_check":null,"last_result":null,
         "time_zone":"\(TimeZone.current.identifier)","last_restore":\(lastRestore ?? "null")}
        """
    }

    private func status(lastRestore: String?, phase: String = "idle") throws -> UpdateStatus {
        try APIClient.decoder.decode(UpdateStatus.self, from: Data(statusJSON(lastRestore: lastRestore, phase: phase).utf8))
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
