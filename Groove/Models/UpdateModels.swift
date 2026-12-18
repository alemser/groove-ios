import Foundation

// MARK: - Board updates (`/system/updates`, groove-updater's status forwarded by groove-catalog)

/// Who decides when the board installs a release. `unset` until someone answers
/// the first-use question; the board checks and installs nothing until then.
enum UpdatePreference: String, Encodable, UnknownTolerantDecodable, Identifiable {
    case unset
    case automatic
    case askFirst = "ask_first"
    case unknown

    var id: Self { self }

    /// The two answers, in the order the first-use question and Settings offer them.
    static let choices: [UpdatePreference] = [.automatic, .askFirst]

    /// The answer preselected in the first-use question: automatic installation
    /// is never the default (groove-system#13).
    static let preselected: UpdatePreference = .askFirst

    var title: String {
        switch self {
        case .automatic: "Install automatically"
        case .askFirst: "Ask me first"
        case .unset, .unknown: ""
        }
    }

    var subtitle: String {
        switch self {
        case .automatic: "When nothing is playing"
        case .askFirst: "The app tells you when a new version is available"
        case .unset, .unknown: ""
        }
    }
}

/// What the updater is doing right now.
enum UpdatePhase: String, UnknownTolerantDecodable {
    case idle
    case checking
    case downloading
    case waitingForIdle = "waiting_for_idle"
    case installing
    case verifying
    case rollingBack = "rolling_back"
    /// A backup is being restored (groove-system docs/backup.md): no install starts meanwhile.
    case restoring
    case unknown

    /// The install has touched the board: an approval can no longer be withdrawn.
    /// groove-updater's `Phase.InstallStarted` decides the same, and refuses
    /// `DELETE /approval` from here on.
    var installStarted: Bool {
        switch self {
        case .installing, .verifying, .rollingBack: true
        case .idle, .checking, .downloading, .waitingForIdle, .restoring, .unknown: false
        }
    }

    /// The release is being fetched, switched in or rolled back, or a backup is being
    /// restored: nothing can be approved, and the app keeps reading the status.
    var isInstalling: Bool { self == .downloading || self == .restoring || installStarted }
}

/// What holds back a release that would install now (`waiting_for`).
enum UpdateWaitingFor: String, UnknownTolerantDecodable {
    case nothing = ""
    /// A record, an AirPlay or a Bluetooth stream plays: the install starts when it ends.
    case playback
    case unknown
}

/// How the last install ended.
enum UpdateOutcome: String, UnknownTolerantDecodable {
    case installed
    /// The release did not come up; the previous one runs again.
    case rolledBack = "rolled_back"
    /// Even the rollback did not bring the stack up.
    case failed
    case unknown

    var isFailure: Bool { self == .rolledBack || self == .failed }
}

struct UpdateStatus: Decodable, Equatable {
    var preference: UpdatePreference
    var phase: UpdatePhase
    /// Nil from an updater older than the field (until the release that brings it).
    var waitingFor: UpdateWaitingFor?
    var installed: InstalledRelease
    var available: AvailableRelease?
    var approvedRelease: String
    /// The board asks the person about `available` now: it awaits approval and nobody
    /// put it off ("Remind me tomorrow" less than 24 h ago, "Don't ask again", a
    /// withdrawn approval). The board decides it.
    var askUser: Bool
    var lastCheck: UpdateCheck?
    var lastResult: UpdateResult?
    /// The last restore of a backup; nil before the first, and from an updater older
    /// than the field.
    var lastRestore: RestoreResult?
    /// The IANA zone the board reads its night install window in, as a phone sent it
    /// (`PUT /system/updates/time_zone`); `""` until one did.
    var timeZone: String

    struct InstalledRelease: Decodable, Equatable {
        /// `""` on a board written from an image that was not a release.
        var release: String
        /// Nil unless the board installed the running release itself.
        var name: String?

        var label: String { releaseLabel(release, name: name) }
    }

    struct AvailableRelease: Decodable, Equatable, Identifiable {
        var release: String
        var name: String?
        var notes: String
        var security: Bool

        var id: String { release }
        var label: String { releaseLabel(release, name: name) }
        /// The "What's new" sheet's title.
        var notesTitle: String { whatsNewIn(label) }
    }

    struct UpdateCheck: Decodable, Equatable {
        var at: String
        /// `""` when the check succeeded.
        var error: String
    }

    struct UpdateResult: Decodable, Equatable {
        var release: String
        var name: String?
        var outcome: UpdateOutcome
        var at: String
        var notes: String

        /// Tells this install apart from any other, so the phone acknowledges it once.
        var key: String { release + "@" + at }
        var label: String { releaseLabel(release, name: name) }
    }
}

extension UpdateStatus {
    /// Approved and the install not started: the release downloads, or the updater
    /// waits for the board to be idle. The approval can still be withdrawn ("Cancel").
    var isWaitingToInstall: Bool { approvedRelease.nonEmpty != nil && !phase.installStarted }

    /// While this holds the status changes on its own within seconds, so the app
    /// keeps reading it: an install, an approval waiting for idle, a check running.
    var isChanging: Bool { phase.isInstalling || isWaitingToInstall || phase == .checking }

    /// "Update now" applies: a release is offered, nothing is approved or installing,
    /// and the question has an answer (the updater refuses an approval while unset).
    var canApprove: Bool {
        available != nil && approvedRelease.nonEmpty == nil && !phase.isInstalling && preference != .unset
    }

    /// The board's version, for Settings.
    var installedLabel: String { installed.label.nonEmpty ?? "Not a release" }

    /// Something plays and holds the approved release back, as the board says
    /// (`waiting_for`). An updater older than the field reports `waiting_for_idle`
    /// for an approved release only while something plays, so its phase says the same.
    var heldByPlayback: Bool {
        guard let waitingFor else { return phase == .waitingForIdle }
        return waitingFor == .playback
    }

    /// The install that did not come up which Settings still reports, or nil: no newer
    /// release is on offer (a failed one is never offered again, so any offer is newer)
    /// and the owner did not dismiss it on this phone (`seen.dismissedFailure`).
    func reportedFailure(seen: UpdateNoticeMemory) -> UpdateResult? {
        guard available == nil, !phase.installStarted,
              let lastResult, lastResult.outcome.isFailure,
              lastResult.key != seen.dismissedFailure
        else { return nil }
        return lastResult
    }

    /// The one line Settings shows for this status (groove-updater `docs/contracts.md`,
    /// "What the apps show"). It depends on the board's state, and on this phone only
    /// for a failure the owner dismissed here.
    func statusLine(seen: UpdateNoticeMemory) -> String {
        if phase == .restoring { return restoringLine }
        if phase.installStarted { return "Updating — Oceano will be unreachable for a few minutes" }
        if isWaitingToInstall {
            return heldByPlayback ? "Will install when the record ends" : "Starting the update…"
        }
        if let available { return "Available: \(available.label)" }
        if let failure = reportedFailure(seen: seen) {
            return didNotWork(failure.label, backOn: installed.label)
        }
        if let lastResult, lastResult.outcome == .installed, lastResult.release == installed.release {
            return updatedTo(lastResult.label)
        }
        if lastCheck == nil { return "Not checked yet" }
        return "Up to date"
    }
}

/// An answer to the "Update available" notice that puts the release off
/// (`POST /system/updates/reminder`). The board keeps it, so every phone reads it
/// through `ask_user`.
enum UpdateReminder: String, Encodable {
    /// Ask again about this release in 24 h.
    case tomorrow
    /// Never ask about this release again (a newer one asks). The board refuses it
    /// for a security release.
    case never

    /// The answers the notice offers: a security fix can't be put off for good.
    static func choices(security: Bool) -> [UpdateReminder] {
        security ? [.tomorrow] : [.tomorrow, .never]
    }

    var title: String {
        switch self {
        case .tomorrow: "Remind me tomorrow"
        case .never: "Don't ask again"
        }
    }
}

/// What this phone remembers about one board's updates, so a notice shows once.
struct UpdateNoticeMemory: Equatable {
    /// `UpdateResult.key` of the last install whose outcome was shown.
    var acknowledgedResult: String?
    /// `UpdateResult.key` of the failed install the owner dismissed from Settings. The
    /// board has no field for it: it is this phone's "I've read it", as the notice's.
    var dismissedFailure: String?
    /// `RestoreResult.key` of the last restore whose outcome was shown.
    var acknowledgedRestore: String?
}

/// The one thing the app puts in front of the person about updates when it
/// reaches a board, or nil when there is nothing to say.
enum UpdateNotice: Equatable, Identifiable {
    /// Nobody answered "automatic or ask first" yet.
    case question
    case available(UpdateStatus.AvailableRelease)
    /// `label`: what the owner sees the release called (`UpdateResult.label`).
    case installed(label: String, notes: String)
    /// `backOn`: the label of the release the board runs again (`installed.label`).
    case failed(label: String, backOn: String)
    /// How the last restore of a backup ended.
    case restore(RestoreResult)

    var id: String {
        switch self {
        case .question: "question"
        case let .available(available): "available-" + available.release
        case let .installed(label, _): "installed-" + label
        case let .failed(label, _): "failed-" + label
        case let .restore(result): "restore-" + result.key
        }
    }

    var title: String {
        switch self {
        case .question: "Oceano updates"
        case let .available(available): available.notesTitle
        case let .installed(label, _): updatedTo(label)
        case .failed: "Update didn't work"
        case let .restore(result): result.outcome == .restored ? "Backup restored" : "Restore didn't work"
        }
    }

    /// The text under the title of a notice that is only a message; `""` for the
    /// question and for a release, whose notes `ReleaseHighlights` lays out.
    var message: String {
        switch self {
        case .question, .available, .installed: ""
        case let .failed(label, backOn): didNotWork(label, backOn: backOn)
        case let .restore(result):
            result.outcome == .restored
                ? "Oceano has the data and settings of the backup again."
                : "The restore didn't work; Oceano is back as it was."
        }
    }

    /// The question first: until it has an answer the board does nothing else.
    /// Then how the last restore ended and how the last install ended, once each,
    /// then a release the board asks about (`ask_user`).
    /// `questionDeferred`: the question was put away during this connection.
    /// `remindingRelease`: a reminder for that release is on its way to the board
    /// (the notice was swiped away), so its notice stays closed until the board answers.
    static func next(
        for status: UpdateStatus,
        seen: UpdateNoticeMemory,
        questionDeferred: Bool,
        remindingRelease: String? = nil
    ) -> UpdateNotice? {
        if status.preference == .unset {
            return questionDeferred ? nil : .question
        }
        if let restore = status.lastRestore, restore.outcome != .unknown, restore.key != seen.acknowledgedRestore {
            return .restore(restore)
        }
        if let result = status.lastResult, result.key != seen.acknowledgedResult {
            switch result.outcome {
            case .installed: return .installed(label: result.label, notes: result.notes)
            case .rolledBack, .failed: return .failed(label: result.label, backOn: status.installed.label)
            case .unknown: break
            }
        }
        if status.askUser, let available = status.available, available.release != remindingRelease {
            return .available(available)
        }
        return nil
    }
}

/// The phone's time zone sent to one board (`PUT /system/updates/time_zone`):
/// groove-updater reads its night install window in it.
struct TimeZoneSend: Hashable {
    /// `AppSettings.updateBoardKey` of the board.
    var board: String
    /// IANA name, as `TimeZone.identifier` gives it.
    var zone: String

    /// The send to make now, or nil: the board's zone differs from the phone's and
    /// this pair is not in `tried` (on its way, or refused during this app session),
    /// so a board that refuses the zone is not asked on every read.
    static func next(boardZone: String, phoneZone: String, board: String, tried: Set<TimeZoneSend>) -> TimeZoneSend? {
        guard !phoneZone.isEmpty, boardZone != phoneZone else { return nil }
        let send = TimeZoneSend(board: board, zone: phoneZone)
        return tried.contains(send) ? nil : send
    }
}

/// What the owner sees a release called: its name from the tag it was built at
/// (1.0), or its number for a release without one.
func releaseLabel(_ release: String, name: String?) -> String { name?.nonEmpty ?? release }

/// The title of a release's notes, wherever the app shows all of them.
func whatsNewIn(_ release: String) -> String { "What's new in \(release)" }

/// "Updated to <release>": Settings' status line and the one-time notice say the same.
private func updatedTo(_ release: String) -> String { "Updated to \(release)" }

/// A release that did not come up, and what the board runs instead (`""` on a board
/// written from an image that was not a release): Settings and the notice say the same.
private func didNotWork(_ release: String, backOn: String) -> String {
    "The update to \(release) did not work; Oceano is back on \(backOn.nonEmpty ?? "the version it had")"
}
