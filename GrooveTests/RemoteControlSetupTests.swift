import XCTest
@testable import Groove

/// Remote control's setup steps and the Hi-Fi row's status line, from what
/// groove-rig answers, and the per-input recognition policy on the wire.
final class RemoteControlSetupTests: XCTestCase {
    /// oceano-0003's `GET /rig/status`, 2026-11-29, trimmed to the fields
    /// read here: a paired Broadlink and a DeviceLink amplifier (control
    /// endpoint, nothing to teach).
    private let devBoard = """
    {"schema_version": 1,
     "backends": [{"id": "broadlink", "driver": "broadlink", "paired": true, "healthy": true,
                   "capabilities": {"transmit": true, "learn": true, "pair": true, "discover": true, "install_deps": false}}],
     "targets": [{"id": "amplifier", "actions": {"power_on": {"learned": true}, "volume_up": {"learned": true}}}],
     "amplifier": {"profile_id": "devicelink_mr780_d8a4", "model": "Magnat MR 780", "input_mode": "direct",
                   "active_input_id": "cd", "active_input_label": "CD",
                   "inputs": [{"id": "cd", "label": "CD", "visible": true}],
                   "control_endpoint": true, "use_input_for_format": true, "active_input_format": "cd"}}
    """

    /// A new installation with the switch on: the bridge driver is there,
    /// not paired, and no amplifier is set up.
    private let newBoard = """
    {"schema_version": 1,
     "backends": [{"id": "broadlink", "driver": "broadlink", "paired": false, "healthy": false,
                   "capabilities": {"transmit": true, "learn": true, "pair": true, "discover": true, "install_deps": false}}],
     "targets": []}
    """

    /// A paired bridge and an IR amplifier with two of three buttons taught.
    private let teaching = """
    {"schema_version": 1,
     "backends": [{"id": "broadlink", "driver": "broadlink", "paired": true, "healthy": true,
                   "capabilities": {"transmit": true, "learn": true, "pair": true, "discover": true, "install_deps": false}}],
     "targets": [{"id": "amplifier", "actions": {"power_on": {"learned": true}, "power_off": {"learned": true}, "volume_up": {"learned": false}}}],
     "amplifier": {"profile_id": "acoustic_solutions_sp103", "maker": "Acoustic Solutions", "model": "SP103",
                   "inputs": [{"id": "tape_aux", "label": "Turntable", "visible": true}]}}
    """

    private func snapshot(_ json: String) throws -> RigSnapshot {
        try APIClient.decoder.decode(RigSnapshot.self, from: Data(json.utf8))
    }

    /// A /rig/status that couldn't be read says nothing about the bridge: a configured
    /// board must not read "Needs an IR bridge" (review, 2026-11-29).
    func testAnUnreadStatusClaimsNoMissingBridge() {
        let setup = RemoteControlSetup(enabled: true, snapshot: nil, deviceLinkAvailable: false)
        XCTAssertEqual(setup.statusText, "Unavailable")
    }

    /// Writing one input back sends every input as it was stored: "auto" stays "auto" and a
    /// value a newer rig adds is never replaced (review, 2026-11-29).
    func testAnUntouchedPolicyGoesBackAsStored() throws {
        let json = """
        {"inputs": [{"id": "cd", "label": "CD", "visible": true, "recognition_policy": "auto"},
                    {"id": "fm", "label": "FM", "visible": true, "recognition_policy": "future_mode"}]}
        """
        let config = try APIClient.decoder.decode(RigAmplifierConfig.self, from: Data(json.utf8))
        let sent = String(decoding: try JSONEncoder().encode(RigAmplifierConfig(inputs: config.inputs)), as: UTF8.self)
        XCTAssertTrue(sent.contains("\"auto\""), sent)
        XCTAssertTrue(sent.contains("\"future_mode\""), sent)
        XCTAssertFalse(sent.contains("\"library\""), sent)
    }

    func testSwitchOffReadsOff() throws {
        let setup = RemoteControlSetup(enabled: false, snapshot: try snapshot(devBoard), deviceLinkAvailable: true)
        XCTAssertEqual(setup.statusText, "Off")
    }

    func testNewBoardStartsWithTheBridgeAndLocksTheRest() throws {
        let setup = RemoteControlSetup(enabled: true, snapshot: try snapshot(newBoard), deviceLinkAvailable: false)
        XCTAssertFalse(setup.isReady)
        XCTAssertEqual(setup.state(of: .bridge), .current)
        XCTAssertEqual(setup.state(of: .amplifier), .locked)
        XCTAssertEqual(setup.state(of: .teach), .locked)
        XCTAssertEqual(setup.statusText, "Needs an IR bridge")
    }

    /// A board with DeviceLink controls its devices through their own
    /// bridges: the amplifier and equipment show without an IR bridge.
    func testDeviceLinkBoardIsReadyWithoutABridge() throws {
        let setup = RemoteControlSetup(enabled: true, snapshot: try snapshot(newBoard), deviceLinkAvailable: true)
        XCTAssertTrue(setup.isReady)
        XCTAssertEqual(setup.state(of: .amplifier), .current)
        XCTAssertEqual(setup.statusText, "Choose your amplifier")
    }

    func testTeachingCountsButtons() throws {
        let setup = RemoteControlSetup(enabled: true, snapshot: try snapshot(teaching), deviceLinkAvailable: false)
        XCTAssertEqual(setup.state(of: .bridge), .done)
        XCTAssertEqual(setup.state(of: .amplifier), .done)
        XCTAssertEqual(setup.state(of: .teach), .current)
        XCTAssertFalse(setup.isComplete)
        XCTAssertEqual(setup.statusText, "2 of 3 buttons taught")
    }

    func testControlEndpointAmplifierNeedsNoTeaching() throws {
        let setup = RemoteControlSetup(enabled: true, snapshot: try snapshot(devBoard), deviceLinkAvailable: true)
        XCTAssertTrue(setup.isComplete)
        XCTAssertEqual(setup.statusText, "Ready")
    }

    /// oceano-0003 stores "auto" on every input: it reads as Save to Library,
    /// as groove-identity applies it; the other values round-trip.
    func testRecognitionPolicyOnTheWire() throws {
        let json = """
        {"inputs": [{"id": "cd", "label": "CD", "visible": true, "recognition_policy": "auto"},
                    {"id": "fm", "label": "FM", "visible": true, "recognition_policy": "display_only"},
                    {"id": "dab", "label": "DAB", "visible": false, "recognition_policy": "off"},
                    {"id": "aux1", "label": "AUX 1", "visible": true}]}
        """
        let config = try APIClient.decoder.decode(RigAmplifierConfig.self, from: Data(json.utf8))
        XCTAssertEqual(config.inputs?.map(\.policy), [.library, .displayOnly, .off, .library])

        let sent = try JSONEncoder().encode(RigAmplifierConfig(inputs: [config.inputs![1]]))
        XCTAssertTrue(String(decoding: sent, as: UTF8.self).contains("\"display_only\""))
    }
}
