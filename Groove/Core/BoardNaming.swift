import Foundation
import Observation

/// The connected board's name, app-wide: read and changed here, and kept in
/// `AppSettings` for every screen that shows it. The board owns the name.
/// What was read, not saved or is being changed belongs to one board
/// (`AppSettings.host`): after the app moves to another, none of it counts.
@MainActor
@Observable
final class BoardNaming {
    private var answer: (host: String, name: BoardName)?
    /// Per board (`AppSettings.host`), the last name it didn't take: the field opens on it,
    /// so it isn't typed again.
    private var unsaved: [String: String] = [:]
    private var renamingHost: String?

    private var settings: AppSettings?
    private var messages: MessageCenter?

    /// groove-catalog's answers about the name itself: another board has it, or
    /// it can't be a name.
    private static let refusedStatuses: Set<Int> = [409, 422]

    func configure(_ settings: AppSettings, messages: MessageCenter) {
        self.settings = settings
        self.messages = messages
    }

    /// Nil until the connected board answers, and on a board whose release has no names.
    var current: BoardName? { answer?.host == settings?.host ? answer?.name : nil }

    /// What the rename field starts with.
    var draft: String { settings.flatMap { unsaved[$0.host] } ?? current?.chosen ?? "" }

    var isRenaming: Bool { renamingHost != nil && renamingHost == settings?.host }

    /// When the board doesn't answer, the last name read stays.
    func refresh() async {
        guard let settings, settings.isConfigured else { return }
        let host = settings.host
        guard let name = try? await CatalogService(settings: settings).boardName() else { return }
        keep(name, from: host)
    }

    /// "" goes back to the default name.
    func rename(_ name: String) async {
        guard let settings else { return }
        await rename(name, on: settings.host)
    }

    /// Sends the last name not saved: the message offering this stays up through later
    /// renames, so the name it was made for may be replaced, on its way or saved.
    private func retryRename(on host: String) async {
        guard renamingHost != host, let name = unsaved[host] else { return }
        await rename(name, on: host)
    }

    private func rename(_ name: String, on host: String) async {
        // Retry after the app moved to another board must not rename that one.
        guard let settings, settings.host == host else { return }
        renamingHost = host
        defer { if renamingHost == host { renamingHost = nil } }
        do {
            keep(try await CatalogService(settings: settings).renameBoard(name), from: host)
            unsaved[host] = nil
        } catch {
            unsaved[host] = name
            if case let .http(status, _)? = error as? APIError, Self.refusedStatuses.contains(status) {
                messages?.error(error) // The same name would be refused again: no Retry.
            } else {
                messages?.error(error, retry: { [weak self] in await self?.retryRename(on: host) })
            }
        }
    }

    /// An answer that comes after the app moved to another board is not that board's name.
    private func keep(_ name: BoardName, from host: String) {
        guard let settings, settings.host == host else { return }
        answer = (host, name)
        settings.boardName = name.name
    }
}
