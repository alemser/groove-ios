import XCTest
@testable import Groove

/// The pressing Oceano chose by itself (`/status` `edition_notice`): what the app
/// says about it, which pressings it offers instead, and what Change and Keep send.
final class EditionNoticeTests: XCTestCase {
    override func tearDown() {
        StubProtocol.reset()
        super.tearDown()
    }

    /// The two releases the record could be, as the question and the notice both carry them.
    private static let candidates = """
    [{"source": "user", "release_id": "lp-2016", "album": "The Division Bell", "year": "2016",
      "release_format": "vinyl", "artwork_url": "/art/lp", "tracklist_count": 11, "position": "A1"},
     {"source": "discogs", "release_id": "cd-1994", "album": "The Division Bell", "year": "1994",
      "release_format": "cd", "artwork_url": "/art/cd", "tracklist_count": 11, "position": "1"}]
    """

    private static let notice = """
    "edition_notice": {"artist": "Pink Floyd", "album": "The Division Bell", "track_id": 176,
        "chosen_at": "2026-12-05T13:00:00Z", "source": "user", "release_id": "lp-2016",
        "why": "the detector hears vinyl, which rules out every other release",
        "candidates": \(candidates)}
    """

    private static let question = """
    "edition_question": {"artist": "Pink Floyd", "album": "The Division Bell", "track_id": 176,
        "candidates": \(candidates)}
    """

    /// `/status` as groove-catalog answers it while a record plays, with `members` beside `playback`.
    private func statusJSON(_ members: [String] = []) -> String {
        "{" + (["\"playback\": {\"active\": true}"] + members).joined(separator: ", ") + "}"
    }

    private func status(_ members: [String] = []) throws -> CatalogStatus {
        try APIClient.decoder.decode(CatalogStatus.self, from: Data(statusJSON(members).utf8))
    }

    private func option(format: String? = nil, year: String? = nil) -> EditionOption {
        EditionOption(source: "user", releaseId: "rel-1", year: year, releaseFormat: format)
    }

    // MARK: What the notice says

    func testStatusCarriesTheNoticeOfAChosenPressing() throws {
        let notice = try XCTUnwrap(status([Self.notice]).shownEditionNotice)
        XCTAssertEqual(notice.heading, "Playing the VINYL · 2016 pressing")
        XCTAssertEqual(notice.albumLabel, "Pink Floyd — The Division Bell")
        XCTAssertEqual(notice.why, "the detector hears vinyl, which rules out every other release")
        XCTAssertEqual(notice.chosen?.id, "user/lp-2016")
    }

    func testTheOtherPressingsLeaveOutTheChosenOne() throws {
        let notice = try XCTUnwrap(status([Self.notice]).shownEditionNotice)
        XCTAssertEqual(notice.others.map(\.id), ["discogs/cd-1994"])
        XCTAssertEqual(notice.others.map(\.label), ["CD · 1994"])
    }

    func testAnOpenQuestionHidesTheNotice() throws {
        let both = try status([Self.question, Self.notice])
        XCTAssertNotNil(both.editionQuestion)
        XCTAssertNil(both.shownEditionNotice)
    }

    func testWithoutAChoiceThereIsNoNotice() throws {
        XCTAssertNil(try status().shownEditionNotice)
    }

    /// The question's options and the notice's buttons name a pressing the same way.
    func testAPressingIsNamedByItsFormatAndYear() {
        let cases: [(format: String?, year: String?, label: String)] = [
            ("vinyl", "2016", "VINYL · 2016"),
            ("cd", nil, "CD"),
            (nil, "1994", "1994"),
            ("", " ", "Edition"),
            (nil, nil, "Edition"),
        ]
        for c in cases {
            XCTAssertEqual(option(format: c.format, year: c.year).label, c.label, "\(c)")
        }
    }

    /// Same words as Android when the chosen pressing has no name to give.
    func testAChosenPressingWithoutANameIsStillAnnounced() {
        let neitherFormatNorYear = EditionNotice(source: "user", releaseId: "rel-1", candidates: [option()])
        XCTAssertEqual(neitherFormatNorYear.heading, "Playing this pressing")

        let notAmongTheCandidates = EditionNotice(source: "user", releaseId: "another",
                                                  candidates: [option(format: "vinyl", year: "2016")])
        XCTAssertEqual(notAmongTheCandidates.heading, "Playing this pressing")
    }

    /// A release's own screen carries the question or the notice only when it is a candidate.
    func testTheNoticeAndTheQuestionBelongToTheirCandidates() throws {
        let both = try status([Self.question, Self.notice])
        let subjects: [any EditionCandidates] = [try XCTUnwrap(both.editionQuestion), try XCTUnwrap(both.editionNotice)]
        for subject in subjects {
            XCTAssertTrue(subject.offers(source: "user", releaseId: "lp-2016"))
            XCTAssertTrue(subject.offers(source: "discogs", releaseId: "cd-1994"))
            XCTAssertFalse(subject.offers(source: "user", releaseId: "another-album"))
        }
    }

    // MARK: Changing it, keeping it

    @MainActor
    private func modelShowingTheNotice() throws -> NowPlayingModel {
        let model = NowPlayingModel()
        model.status = try status([Self.notice])
        return model
    }

    @MainActor
    func testTheModelShowsNoNoticeWhileAQuestionIsOpen() throws {
        let model = try modelShowingTheNotice()
        XCTAssertNotNil(model.editionNotice)
        model.status = try status([Self.question, Self.notice])
        XCTAssertNil(model.editionNotice)
    }

    @MainActor
    func testChangingThePressingSendsThatCandidateAndTheNoticeGoes() async throws {
        let model = try modelShowingTheNotice()
        let other = try XCTUnwrap(model.editionNotice?.others.first)
        let messages = MessageCenter()
        // The status read after the choice carries no notice.
        StubProtocol.answer = (200, [:], Data(statusJSON().utf8))

        try await StubProtocol.withSettings { await model.chooseEdition(other, settings: $0, messages: messages) }

        let sent = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertEqual(sent.method, "POST")
        XCTAssertEqual(sent.path, "/identity/album-programme/choose-edition")
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: XCTUnwrap(sent.body)),
                       ["source": "discogs", "release_id": "cd-1994"])
        XCTAssertNil(model.editionNotice)
        XCTAssertNil(messages.current)
    }

    @MainActor
    func testKeepSendsTheDismissalAndTheNoticeGoes() async throws {
        let model = try modelShowingTheNotice()
        let messages = MessageCenter()
        StubProtocol.answer = (200, [:], Data(statusJSON().utf8))

        try await StubProtocol.withSettings { await model.keepEdition(settings: $0, messages: messages) }

        let sent = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertEqual(sent.method, "POST")
        XCTAssertEqual(sent.path, "/identity/album-programme/dismiss-edition-question")
        XCTAssertNil(model.editionNotice)
        XCTAssertNil(messages.current)
    }

    /// A refusal is told in the board's words, as for the question, and the notice stays to act on.
    @MainActor
    func testAFailedChangeIsToldAndTheNoticeStays() async throws {
        let model = try modelShowingTheNotice()
        let other = try XCTUnwrap(model.editionNotice?.others.first)
        let messages = MessageCenter()
        StubProtocol.answer = (409, ["Content-Type": "application/json"], Data(#"{"error":"No album is playing."}"#.utf8))

        try await StubProtocol.withSettings { await model.chooseEdition(other, settings: $0, messages: messages) }

        XCTAssertEqual(StubProtocol.requests.map(\.path), ["/identity/album-programme/choose-edition"])
        XCTAssertEqual(messages.current?.text, "No album is playing.")
        XCTAssertEqual(messages.current?.isError, true)
        XCTAssertEqual(messages.current?.action?.title, "Retry")
        XCTAssertNotNil(model.editionNotice)
    }
}
