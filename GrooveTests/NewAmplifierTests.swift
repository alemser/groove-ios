import XCTest
@testable import Groove

/// An amplifier added from scratch, as groove-rig receives it, and added or copied against a
/// board that has "nad_c_316" and uses "old".
final class NewAmplifierTests: XCTestCase {
    override func tearDown() {
        StubProtocol.reset()
        super.tearDown()
    }

    private static let list = "/rig/amplifier/profiles"

    /// The board's list, and its answer to a write there.
    private static func profiles(active: String) -> (status: Int, headers: [String: String], body: Data) {
        let saved = ["old", "nad_c_316"].map { #"{"id":"\#($0)","name":"\#($0)","origin":"custom","config":{}}"# }
        return (200, [:], Data(#"{"ok":true,"active_profile_id":"\#(active)","profiles":[\#(saved.joined(separator: ","))]}"#.utf8))
    }

    /// What was saved: the ids posted to the list.
    private var posted: [String] {
        StubProtocol.requests.filter { $0.method == "POST" && $0.path == Self.list }.compactMap {
            ($0.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["id"] as? String
        }
    }

    @MainActor
    private func withModel(_ call: (AmplifierConfigModel, MessageCenter) async throws -> Void) async throws {
        StubProtocol.answer = (200, [:], Data(#"{"ok":true}"#.utf8))
        StubProtocol.answers[Self.list] = Self.profiles(active: "old")
        try await StubProtocol.withSettings { settings in
            let (model, messages) = (AmplifierConfigModel(), MessageCenter())
            model.configure(settings, messages: messages)
            await model.load()
            try await call(model, messages)
        }
    }

    @MainActor
    func testNothingIsSavedWhileTheBoardsProfilesCantBeRead() async throws {
        let build = try XCTUnwrap(RigProfileCreateRequest.newAmplifier(maker: "NAD", model: "C 316", inputMode: .direct, inputNames: ["CD"]))
        try await withModel { model, messages in
            StubProtocol.answers[Self.list] = (500, [:], Data())
            await model.addAmplifier(build) { _ in XCTFail("added") }
            await model.duplicateProfile(model.profiles[0], name: "NAD C 316") { _ in XCTFail("copied") }
            XCTAssertEqual(posted, [])
            XCTAssertNotNil(messages.current)
        }
    }

    @MainActor
    func testAnAddedAmplifierIsInUseOnScreenBeforeItsFormCloses() async throws {
        let build = try XCTUnwrap(RigProfileCreateRequest.newAmplifier(maker: "NAD", model: "C 316", inputMode: .direct, inputNames: ["CD"]))
        try await withModel { model, _ in
            StubProtocol.beforeAnswer = {
                if StubProtocol.lastPath == Self.list + "/activate" {
                    StubProtocol.answers[Self.list] = Self.profiles(active: "nad_c_316_2")
                }
            }
            var onScreen: String?
            await model.addAmplifier(build) { _ in onScreen = model.activeProfileId }
            XCTAssertEqual(posted, ["nad_c_316_2"])
            XCTAssertEqual(onScreen, "nad_c_316_2")
        }
    }

    @MainActor
    func testACopyMadeByRetryIsOfferedToo() async throws {
        try await withModel { model, messages in
            var offered: String?
            StubProtocol.answers[Self.list] = (500, [:], Data())
            await model.duplicateProfile(model.profiles[0], name: "Copy") { offered = $0.id }
            XCTAssertNil(offered)
            StubProtocol.answers[Self.list] = Self.profiles(active: "old")
            await messages.current?.action?.run()
            XCTAssertEqual(offered, "copy")
            XCTAssertEqual(posted, ["copy"])
        }
    }

    private func request(_ maker: String, _ model: String, _ inputs: [String], taken: [String] = []) -> RigProfileCreateRequest? {
        RigProfileCreateRequest.newAmplifier(maker: maker, model: model, inputMode: .direct, inputNames: inputs)?(taken)
    }

    func testANewAmplifierCarriesItsInputsEachWithItsOwnId() throws {
        let made = try XCTUnwrap(request(" NAD ", "C 316", ["PHONO", " ", "Aux 1", "aux-1"], taken: ["nad_c_316"]))
        let sent = try JSONSerialization.jsonObject(with: APIClient.encoder.encode(made)) as? NSDictionary
        XCTAssertEqual(sent, [
            "id": "nad_c_316_2", "name": "NAD C 316", "origin": "custom",
            "config": [
                "maker": "NAD", "model": "C 316", "input_mode": "direct",
                "inputs": [
                    ["id": "phono", "label": "PHONO", "visible": true, "recognition_policy": "library"],
                    ["id": "aux_1", "label": "Aux 1", "visible": true, "recognition_policy": "library"],
                    ["id": "aux_1_2", "label": "aux-1", "visible": true, "recognition_policy": "library"],
                ],
            ],
        ] as NSDictionary)
    }

    func testAnAmplifierWithNoMakerModelOrInputIsNotSent() {
        XCTAssertNil(request("", "C 316", ["CD"]))
        XCTAssertNil(request("NAD", " ", ["CD"]))
        XCTAssertNil(request("NAD", "C 316", [" "]))
    }

    func testSlugsAreIdsUniqueAmongWhatExists() {
        XCTAssertEqual(uniqueSlug("Vinyl Session!", fallback: "panel") { _ in false }, "vinyl_session")
        XCTAssertEqual(uniqueSlug("★", fallback: "panel") { _ in false }, "panel")
        XCTAssertEqual(uniqueSlug("a", fallback: "x") { ["a", "a_2"].contains($0) }, "a_3")
    }
}
