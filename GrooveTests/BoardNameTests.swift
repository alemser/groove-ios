import XCTest
@testable import Groove

/// The board's name (groove-catalog `/system/name`): what the app sends, what it
/// keeps, and what it calls the board. Android pins the same in `BoardNameTest`.
@MainActor
final class BoardNameTests: XCTestCase {
    override func tearDown() async throws { StubProtocol.reset() }

    private let sala = #"{"name":"Oceano Sala","default_name":"Oceano 8c72"}"#

    /// The app's naming on settings connected to the stub as a board found by
    /// discovery; the settings are put back afterwards.
    private func withBoard<T>(
        called boardName: String = "", _ call: (AppSettings, BoardNaming, MessageCenter) async throws -> T
    ) async throws -> T {
        try await StubProtocol.withSettings { settings in
            let saved = (settings.deviceName, settings.boardName)
            defer { (settings.deviceName, settings.boardName) = saved }
            (settings.deviceName, settings.boardName) = ("oceano-8c72", boardName)
            let messages = MessageCenter()
            let naming = BoardNaming()
            naming.configure(settings, messages: messages)
            return try await call(settings, naming, messages)
        }
    }

    private func answer(_ status: Int, _ json: String) {
        StubProtocol.answer = (status, ["Content-Type": "application/json"], Data(json.utf8))
    }

    func testTheNameReadIsWhatTheAppShows() async throws {
        answer(200, sala)
        try await withBoard { settings, naming, _ in
            await naming.refresh()
            XCTAssertEqual(StubProtocol.lastPath, "/system/name")
            XCTAssertEqual(naming.current?.chosen, "Oceano Sala")
            XCTAssertEqual(settings.boardTitle, "Oceano Sala")
            XCTAssertEqual(settings.deviceName, "oceano-8c72", "a rename must not change what the board is known by")
        }
    }

    func testAnEmptyNameGoesBackToTheDefault() async throws {
        answer(200, #"{"name":"Oceano 8c72","default_name":"Oceano 8c72"}"#)
        try await withBoard(called: "Oceano Sala") { settings, naming, _ in
            await naming.rename("")
            XCTAssertEqual(StubProtocol.lastMethod, "PUT")
            XCTAssertEqual(StubProtocol.lastBody.map { String(decoding: $0, as: UTF8.self) }, #"{"name":""}"#)
            XCTAssertEqual(naming.draft, "")
            XCTAssertEqual(settings.boardTitle, "Oceano 8c72")
        }
    }

    func testARefusedNameSaysWhyAndKeepsTheOldOne() async throws {
        answer(409, #"{"error":"Another Oceano on your network already has this name."}"#)
        try await withBoard(called: "Oceano Sala") { settings, naming, messages in
            await naming.rename("Oceano Quarto")
            XCTAssertEqual(messages.current?.text, "Another Oceano on your network already has this name.")
            XCTAssertNil(messages.current?.action, "the same name would be refused again")
            XCTAssertEqual(naming.draft, "Oceano Quarto", "the field lost what was typed")
            XCTAssertEqual(settings.boardTitle, "Oceano Sala")
            XCTAssertFalse(naming.isRenaming)
        }
    }

    /// The answer comes while the app is already on another board.
    func testALateAnswerIsNotTheNewBoardsName() async throws {
        answer(200, sala)
        try await withBoard { settings, naming, _ in
            StubProtocol.beforeAnswer = {
                DispatchQueue.main.sync {
                    XCTAssertTrue(naming.isRenaming)
                    settings.host = StubProtocol.otherHost
                    settings.boardName = "Oceano Quarto"
                    XCTAssertFalse(naming.isRenaming, "the new board reads as being renamed")
                }
            }
            await naming.rename("Oceano Sala")
            XCTAssertEqual(settings.boardTitle, "Oceano Quarto")
            XCTAssertNil(naming.current)
        }
    }

    func testTheFieldOpensOnTheLastNameThatWasNotSaved() async throws {
        try await withBoard { _, naming, _ in
            answer(409, #"{"error":"Another Oceano on your network already has this name."}"#)
            await naming.rename("Oceano Quarto")
            answer(503, #"{"error":"Oceano is still changing its name. Try again in a minute."}"#)
            await naming.rename("Oceano Sala")
            XCTAssertEqual(naming.draft, "Oceano Sala")
        }
    }

    /// Two failures that read the same show one message, the first one's.
    func testRetrySendsTheLastNameTyped() async throws {
        answer(502, #"{"error":"no answer"}"#)
        try await withBoard { _, naming, messages in
            await naming.rename("Oceano Quarto")
            await naming.rename("Oceano Sala")
            let sent = StubProtocol.requestCount
            let retry = try XCTUnwrap(messages.current?.action)
            await retry.run()
            XCTAssertEqual(StubProtocol.requestCount, sent + 1)
            XCTAssertEqual(naming.draft, "Oceano Sala", "Retry sent the name typed before")
        }
    }

    /// Each board's field keeps its own text.
    func testARenameOfAnotherBoardLeavesWhatWasTypedForThisOne() async throws {
        try await withBoard { settings, naming, _ in
            answer(409, #"{"error":"Another Oceano on your network already has this name."}"#)
            await naming.rename("Oceano Sala")
            settings.host = StubProtocol.otherHost
            answer(200, sala)
            await naming.rename("Oceano Quarto")
            settings.host = StubProtocol.host
            XCTAssertEqual(naming.draft, "Oceano Sala")
        }
    }

    func testRetryOfAFailureBeforeDoesNothingBesideOrAfterANewerRename() async throws {
        answer(502, #"{"error":"no answer"}"#)
        try await withBoard { settings, naming, messages in
            await naming.rename("Oceano Quarto")
            let retry = try XCTUnwrap(messages.current?.action)
            answer(200, sala)
            let sent = StubProtocol.requestCount
            let newer = Task { await naming.rename("Oceano Sala") }
            while !naming.isRenaming { await Task.yield() }
            await retry.run()
            await newer.value
            await retry.run()
            XCTAssertEqual(StubProtocol.requestCount, sent + 1, "the board was asked again")
            XCTAssertEqual(settings.boardTitle, "Oceano Sala")
        }
    }

    func testRetryDoesNotRenameAnotherBoard() async throws {
        answer(502, #"{"error":"no answer"}"#)
        try await withBoard { settings, naming, messages in
            await naming.rename("Oceano Sala")
            let sent = StubProtocol.requestCount
            settings.host = StubProtocol.otherHost
            let retry = try XCTUnwrap(messages.current?.action)
            await retry.run()
            XCTAssertEqual(StubProtocol.requestCount, sent, "the other board was asked to take the name")
        }
    }

    func testTypingTheAddressOfTheSameBoardKeepsItsName() async throws {
        try await withBoard(called: "Oceano Sala") { settings, _, _ in
            let trial = AppSettings()
            trial.host = StubProtocol.host.uppercased()
            settings.moveTo(trial, found: nil)
            XCTAssertEqual(settings.boardTitle, "Oceano Sala")
            XCTAssertEqual(settings.deviceName, "oceano-8c72")
            XCTAssertEqual(settings.host, StubProtocol.host, "an answer on its way would not be this board's")
            trial.host = StubProtocol.otherHost
            settings.moveTo(trial, found: nil)
            XCTAssertEqual(settings.boardTitle, "Oceano")
        }
    }

    /// A board a release behind has no `/system/name`: the app shows what it always did.
    func testABoardWithoutNamesIsCalledByItsServiceName() async throws {
        answer(404, "404 page not found")
        try await withBoard { settings, naming, _ in
            await naming.refresh()
            XCTAssertNil(naming.current)
            XCTAssertEqual(settings.boardTitle, "oceano-8c72")
            settings.deviceName = ""
            XCTAssertEqual(settings.boardTitle, "Oceano")
        }
    }

    func testAFoundBoardShowsItsNameOrItsServiceName() {
        var found = DiscoveredCatalogHost(id: "x", serviceName: "oceano-8c72", boardName: "Oceano Sala", host: "oceano-8c72.local", port: 7073)
        XCTAssertEqual(found.displayName, "Oceano Sala")
        found.boardName = ""
        XCTAssertEqual(found.displayName, "oceano-8c72")
    }
}
