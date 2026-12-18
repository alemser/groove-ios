import XCTest
@testable import Groove

final class ReleaseNotesTests: XCTestCase {
    /// The example of groove-updater's docs/contracts.md, "Release notes".
    private let contractExample = """
    New
    - Play Next: Tell Oceano which record goes on next.
      Start from its release page, or swipe in All Releases.
      Oceano waits 5 minutes for it.
    - Backup: Keep a copy of your library.

    Improved
    - Search: Type the artist and album however you like.

    Fixed
    - Bluetooth: Notification sounds no longer wake the amplifier.
    """

    func testReadsTheContractExample() throws {
        let notes = try XCTUnwrap(ReleaseNotes(contractExample))
        XCTAssertEqual(notes.groups, [
            .init(kind: .new, items: [
                .init(
                    title: "Play Next", summary: "Tell Oceano which record goes on next.",
                    details: "Start from its release page, or swipe in All Releases. Oceano waits 5 minutes for it."
                ),
                .init(title: "Backup", summary: "Keep a copy of your library."),
            ]),
            .init(kind: .improved, items: [
                .init(title: "Search", summary: "Type the artist and album however you like."),
            ]),
            .init(kind: .fixed, items: [
                .init(title: "Bluetooth", summary: "Notification sounds no longer wake the amplifier."),
            ]),
        ])
    }

    func testANoticeShowsTheFirstThreeItems() throws {
        let notes = try XCTUnwrap(ReleaseNotes(contractExample))
        XCTAssertEqual(notes.highlights.map(\.item.title), ["Play Next", "Backup", "Search"])
        XCTAssertEqual(notes.highlights.map(\.kind), [.new, .new, .improved])
    }

    func testOffersTheFullListOnlyWhenItSaysMore() throws {
        XCTAssertTrue(try XCTUnwrap(ReleaseNotes("New\n- A: 1.\n- B: 2.\n- C: 3.\n- D: 4.")).hasMore, "a fourth item")
        XCTAssertTrue(try XCTUnwrap(ReleaseNotes("New\n- Search: Faster.\n  It answers in seconds.")).hasMore, "details")
        XCTAssertFalse(try XCTUnwrap(ReleaseNotes("New\n- A: 1.\n- B: 2.\nFixed\n- C: 3.")).hasMore)
    }

    /// Released before the format, or empty: shown as they are.
    func testOtherTextIsNotLaidOut() {
        for text in [
            "",
            "Fixes the screen staying dim after Bluetooth pauses.",
            "Oceano 1.0.3\n\n- Improved needle drop\n- Bug fixes",
            "Fixed\n- Bug fixes",
            "New",
            "New\n  Details of nothing",
        ] {
            XCTAssertNil(ReleaseNotes(text), text)
        }
    }

    /// A line that wraps to a group's name is still details: a group starts at the line's start.
    func testAnIndentedGroupNameIsDetails() throws {
        let notes = try XCTUnwrap(ReleaseNotes("New\n- Cover art: Sharper.\n  The blur is\n  Fixed\n- Search: Faster."))
        XCTAssertEqual(notes.groups, [.init(kind: .new, items: [
            .init(title: "Cover art", summary: "Sharper.", details: "The blur is Fixed"),
            .init(title: "Search", summary: "Faster."),
        ])])
    }

    func testOnlyTheFirstColonEndsTheTitle() throws {
        let notes = try XCTUnwrap(ReleaseNotes("New\n- Side B: Two sides: one record."))
        XCTAssertEqual(notes.groups[0].items, [.init(title: "Side B", summary: "Two sides: one record.")])
    }
}
