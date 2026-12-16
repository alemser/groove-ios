import XCTest
@testable import Groove

/// The board's name (groove-catalog `/system/name`): what the app sends, what it
/// keeps, and what it calls the board. Android pins the same in `BoardNameTest`.
@MainActor
final class BoardNameTests: XCTestCase {
    override func tearDown() async throws { StubProtocol.reset() }

    /// Settings connected to the stub as a board found by discovery, put back afterwards.
    private func withBoard<T>(called boardName: String = "", _ call: (AppSettings) async throws -> T) async throws -> T {
        try await StubProtocol.withSettings { settings in
            let saved = (settings.deviceName, settings.boardName)
            defer { (settings.deviceName, settings.boardName) = saved }
            (settings.deviceName, settings.boardName) = ("oceano-8c72", boardName)
            return try await call(settings)
        }
    }

    private func answer(_ status: Int, _ json: String) {
        StubProtocol.answer = (status, ["Content-Type": "application/json"], Data(json.utf8))
    }

    func testTheNameReadIsWhatTheAppShows() async throws {
        answer(200, #"{"name":"Oceano Sala","default_name":"Oceano 8c72"}"#)
        try await withBoard { settings in
            let read = await BoardNaming(settings: settings).read()
            XCTAssertEqual(StubProtocol.lastPath, "/system/name")
            XCTAssertEqual(read?.chosen, "Oceano Sala")
            XCTAssertEqual(settings.boardTitle, "Oceano Sala")
            XCTAssertEqual(settings.deviceName, "oceano-8c72", "a rename must not change what the board is known by")
        }
    }

    func testAnEmptyNameGoesBackToTheDefault() async throws {
        answer(200, #"{"name":"Oceano 8c72","default_name":"Oceano 8c72"}"#)
        try await withBoard(called: "Oceano Sala") { settings in
            let renamed = try await BoardNaming(settings: settings).rename("")
            XCTAssertEqual(StubProtocol.lastMethod, "PUT")
            XCTAssertEqual(StubProtocol.lastBody.map { String(decoding: $0, as: UTF8.self) }, #"{"name":""}"#)
            XCTAssertEqual(renamed?.chosen, "")
            XCTAssertEqual(settings.boardTitle, "Oceano 8c72")
        }
    }

    func testARefusedNameSaysWhyAndKeepsTheOldOne() async throws {
        answer(409, #"{"error":"Another Oceano on your network already has this name."}"#)
        try await withBoard(called: "Oceano Sala") { settings in
            do {
                _ = try await BoardNaming(settings: settings).rename("Oceano Quarto")
                XCTFail("a 409 read as a rename")
            } catch {
                XCTAssertEqual(error.localizedForDisplay, "Another Oceano on your network already has this name.")
            }
            XCTAssertEqual(settings.boardTitle, "Oceano Sala")
        }
    }

    /// A board a release behind has no `/system/name`: the app shows what it always did.
    func testABoardWithoutNamesIsCalledByItsServiceName() async throws {
        answer(404, "404 page not found")
        try await withBoard { settings in
            let read = await BoardNaming(settings: settings).read()
            XCTAssertNil(read)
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
