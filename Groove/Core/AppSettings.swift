import SwiftUI
import Observation

/// User-configurable connection settings, persisted in UserDefaults. The base
/// URL points at a groove-catalog server on the LAN (default port 7073).
@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard
    private static let hostKey = "catalog.host"
    private static let portKey = "catalog.port"
    private static let schemeKey = "catalog.scheme"
    private static let deviceNameKey = "catalog.deviceName"
    private static let recognitionSetupPutOffKey = "recognitionSetupPutOff"
    private static let nowPlayingDisplayKey = "nowPlaying.display"
    private static let nowPlayingKeepScreenOnKey = "nowPlaying.keepScreenOn"
    private static let acknowledgedUpdateResultKey = "updates.acknowledgedResult"
    private static let dismissedUpdateFailureKey = "updates.dismissedFailure"
    private static let acknowledgedRestoreKey = "backup.acknowledgedRestore"

    var host: String {
        didSet { defaults.set(host, forKey: Self.hostKey) }
    }
    var port: Int {
        didSet { defaults.set(port, forKey: Self.portKey) }
    }
    var scheme: String {
        didSet { defaults.set(scheme, forKey: Self.schemeKey) }
    }
    /// Friendly name from Bonjour discovery (e.g. "oceano"), shown on the
    /// Settings device card instead of a raw IP. Empty when connected via
    /// manual entry, where there's no discovered name to carry over.
    var deviceName: String {
        didSet { defaults.set(deviceName, forKey: Self.deviceNameKey) }
    }

    /// "Not Now" on Home's setup card: stop asking for a recognition provider.
    var recognitionSetupPutOff: Bool {
        didSet { defaults.set(recognitionSetupPutOff, forKey: Self.recognitionSetupPutOffKey) }
    }

    /// Now Playing opens as a full-screen display that mirrors the board's
    /// panel (`NowPlayingDisplayView`), for a phone left in the room as its
    /// screen, instead of the sheet.
    var nowPlayingDisplay: Bool {
        didSet { defaults.set(nowPlayingDisplay, forKey: Self.nowPlayingDisplayKey) }
    }

    /// The phone does not sleep while that display is open.
    var nowPlayingKeepScreenOn: Bool {
        didSet { defaults.set(nowPlayingKeepScreenOn, forKey: Self.nowPlayingKeepScreenOnKey) }
    }

    /// Per board (`updateBoardKey`): the last install whose outcome was shown (`UpdateResult.key`).
    private var acknowledgedUpdateResult: [String: String] {
        didSet { defaults.set(acknowledgedUpdateResult, forKey: Self.acknowledgedUpdateResultKey) }
    }

    /// Per board: the failed install dismissed from Settings → Updates (`UpdateResult.key`).
    private var dismissedUpdateFailure: [String: String] {
        didSet { defaults.set(dismissedUpdateFailure, forKey: Self.dismissedUpdateFailureKey) }
    }

    /// Per board: the last restore whose outcome was shown (`RestoreResult.key`).
    private var acknowledgedRestore: [String: String] {
        didSet { defaults.set(acknowledgedRestore, forKey: Self.acknowledgedRestoreKey) }
    }

    /// The board the update memory belongs to: the stored host is its Bonjour name
    /// (or the address entered by hand), which stays the same across DHCP leases.
    var updateBoardKey: String { host.trimmingCharacters(in: .whitespaces) }

    /// What this phone remembers about the connected board's update notices.
    var updateNoticeMemory: UpdateNoticeMemory {
        get {
            UpdateNoticeMemory(
                acknowledgedResult: acknowledgedUpdateResult[updateBoardKey],
                dismissedFailure: dismissedUpdateFailure[updateBoardKey],
                acknowledgedRestore: acknowledgedRestore[updateBoardKey]
            )
        }
        set {
            acknowledgedUpdateResult[updateBoardKey] = newValue.acknowledgedResult
            dismissedUpdateFailure[updateBoardKey] = newValue.dismissedFailure
            acknowledgedRestore[updateBoardKey] = newValue.acknowledgedRestore
        }
    }

    init() {
        host = defaults.string(forKey: Self.hostKey) ?? ""
        let storedPort = defaults.integer(forKey: Self.portKey)
        port = storedPort == 0 ? 7073 : storedPort
        scheme = defaults.string(forKey: Self.schemeKey) ?? "http"
        deviceName = defaults.string(forKey: Self.deviceNameKey) ?? ""
        recognitionSetupPutOff = defaults.bool(forKey: Self.recognitionSetupPutOffKey)
        nowPlayingDisplay = defaults.bool(forKey: Self.nowPlayingDisplayKey)
        // On until turned off: a display that sleeps after a minute is no display.
        nowPlayingKeepScreenOn = defaults.object(forKey: Self.nowPlayingKeepScreenOnKey) as? Bool ?? true
        acknowledgedUpdateResult = defaults.dictionary(forKey: Self.acknowledgedUpdateResultKey) as? [String: String] ?? [:]
        dismissedUpdateFailure = defaults.dictionary(forKey: Self.dismissedUpdateFailureKey) as? [String: String] ?? [:]
        acknowledgedRestore = defaults.dictionary(forKey: Self.acknowledgedRestoreKey) as? [String: String] ?? [:]
    }

    /// True once a host has been entered — gates the app onto the setup screen.
    var isConfigured: Bool { !host.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Base URL for the catalog API, or nil when unconfigured / malformed.
    var baseURL: URL? {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = scheme
        components.host = trimmed
        components.port = port
        return components.url
    }

    /// Resolve an artwork reference: absolute URLs pass through, relative paths
    /// (e.g. `/catalog/artwork/tracks/12`) are joined onto the catalog base.
    func resolveArtwork(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
            return URL(string: raw)
        }
        guard let baseURL else { return nil }
        return URL(string: raw, relativeTo: baseURL)?.absoluteURL
    }
}
