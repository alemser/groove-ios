import Foundation
import Observation

/// One thing to tell the person: an action that failed, or a short acknowledgement. A screen
/// whose own data didn't load keeps `ErrorStateView`, and a wrong form value stays under its field.
struct Message: Identifiable {
    let id = UUID()
    let text: String
    let isError: Bool
    /// A button beside the text: Retry on a failure, Undo after a change.
    var action: MessageAction? = nil

    /// How long it stays on screen; nil: until it is dismissed or replaced.
    /// While VoiceOver runs, a message with an action stays, so the person
    /// can reach Undo or Retry at their own pace (Android: an indefinite
    /// snackbar with TalkBack on).
    func displayDuration(voiceOverRunning: Bool) -> Duration? {
        if action != nil, voiceOverRunning { return nil }
        if isError { return Self.errorDuration }
        return action != nil ? Self.undoDuration : Self.infoDuration
    }

    /// Chosen: an error stays long enough to be read and acted on; an acknowledgement
    /// only needs a glance. Android's snackbar durations (Long, Short) are of the same order.
    private static let errorDuration: Duration = .seconds(8)
    private static let infoDuration: Duration = .seconds(4)
    /// Chosen: a change told with Undo stays about 6 s, long enough to read the
    /// result and reach Undo, short enough not to linger. Same in groove-android.
    private static let undoDuration: Duration = .seconds(6)
}

struct MessageAction {
    let title: String
    let run: @MainActor () async -> Void
}

/// The app's one channel for messages. They show one at a time, in order, as a banner in a
/// window of their own above every sheet (`MessageBannerWindow`). Android has the same API
/// (`MessageCenter.kt`); only the presentation differs.
@MainActor
@Observable
final class MessageCenter {
    private var queue: [Message] = []

    /// The message on screen, until it times out or is dismissed.
    var current: Message? { queue.first }

    /// An action failed. The text is `localizedForDisplay`'s: no screen words an error itself.
    /// `subject` names what failed where several things can fail alike, so each is told.
    func error(_ error: Error, subject: String? = nil, retry: (@MainActor () async -> Void)? = nil) {
        let text = [subject, error.localizedForDisplay].compactMap(\.self).joined(separator: ": ")
        post(Message(text: text, isError: true, action: retry.map { MessageAction(title: "Retry", run: $0) }))
    }

    /// An action failed on the phone itself, with no error to word.
    func error(_ text: String) {
        post(Message(text: text, isError: true))
    }

    func info(_ text: String) {
        post(Message(text: text, isError: false))
    }

    /// A change made, told in words with Undo. The message is returned so the
    /// caller can take it away once Undo no longer applies.
    @discardableResult
    func undoable(_ text: String, undo: @escaping @MainActor () async -> Void) -> Message {
        let message = Message(text: text, isError: false, action: MessageAction(title: "Undo", run: undo))
        post(message)
        return message
    }

    func dismiss(_ message: Message) {
        queue.removeAll { $0.id == message.id }
    }

    /// Runs something the person asked for: its result, or nil when it failed. A failure is
    /// told here, and its Retry runs the same thing again; `retry` false: no Retry, for
    /// something that would fail the same way again (an undo refused) or must not run twice
    /// (a write that timed out may have happened).
    @discardableResult
    func attempt<T>(retry: Bool = true, _ action: @escaping @MainActor () async throws -> T) async -> T? {
        do {
            return try await action()
        } catch {
            let again: (@MainActor () async -> Void)? = { [weak self] in await self?.attempt(action) }
            self.error(error, retry: retry ? again : nil)
            return nil
        }
    }

    /// The same text already waiting or on screen isn't queued again: five taps on a rig
    /// that doesn't answer say so once.
    private func post(_ message: Message) {
        guard !queue.contains(where: { $0.text == message.text && $0.isError == message.isError }) else { return }
        queue.append(message)
    }
}
