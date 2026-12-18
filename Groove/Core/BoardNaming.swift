import Foundation
import Observation

/// The names of the connected board and its receivers, app-wide: read and changed
/// here, and the board's kept in `AppSettings` for every screen that shows it. The
/// board owns them. What was read, not saved or is being changed belongs to one board
/// (`AppSettings.host`): after the app moves to another, none of it counts.
@MainActor
@Observable
final class BoardNaming {
    /// One name of one board (`AppSettings.host`).
    private struct Place: Hashable {
        var host: String
        var target: NameTarget
    }

    private var answer: (host: String, name: BoardName)?
    private var switchedOn: (host: String, receivers: [StreamingExtraName])?
    /// The last name each place didn't take: the field opens on it, so it isn't typed again.
    private var unsaved: [Place: String] = [:]
    /// The board takes one name at a time.
    private var renamingPlace: Place?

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

    /// The receivers that can be named: the ones switched on, once the board's names are read.
    var receivers: [StreamingExtraName] {
        guard current != nil, let switchedOn, switchedOn.host == settings?.host else { return [] }
        return switchedOn.receivers
    }

    /// What the name field starts with.
    func draft(_ target: NameTarget) -> String {
        settings.flatMap { unsaved[Place(host: $0.host, target: target)] } ?? current?.chosen(target) ?? ""
    }

    /// Nil while the connected board takes no name.
    var renaming: NameTarget? { renamingPlace?.host == settings?.host ? renamingPlace?.target : nil }

    /// When the board doesn't answer, the last names read stay.
    func refresh() async {
        guard let settings, settings.isConfigured else { return }
        let host = settings.host
        guard let name = try? await CatalogService(settings: settings).boardName() else { return }
        keep(name, from: host)
    }

    /// Which receivers are switched on; when the board doesn't answer, the last read stays.
    func refreshReceivers() async {
        guard let settings, settings.isConfigured else { return }
        let host = settings.host
        guard let extras = try? await CatalogService(settings: settings).streamingExtras(),
              settings.host == host else { return }
        switchedOn = (host, extras.switchedOn)
    }

    /// "" goes back to the name an empty field stands for (`BoardName.fallback`).
    func rename(_ target: NameTarget, to name: String) async {
        guard let settings else { return }
        await rename(Place(host: settings.host, target: target), to: name)
    }

    /// Sends the last name not saved: the message offering this stays up through later
    /// renames, so the name it was made for may be replaced, on its way or saved.
    private func retryRename(_ place: Place) async {
        guard renamingPlace?.host != place.host, let name = unsaved[place] else { return }
        await rename(place, to: name)
    }

    private func rename(_ place: Place, to name: String) async {
        // Retry after the app moved to another board must not rename that one.
        guard let settings, settings.host == place.host else { return }
        renamingPlace = place
        defer { if renamingPlace == place { renamingPlace = nil } }
        do {
            keep(try await CatalogService(settings: settings).rename(place.target, to: name), from: place.host)
            unsaved[place] = nil
        } catch {
            unsaved[place] = name
            if case let .http(status, _)? = error as? APIError, Self.refusedStatuses.contains(status) {
                messages?.error(error, subject: place.target.receiverTitle) // The same name would be refused again: no Retry.
            } else {
                messages?.error(error, subject: place.target.receiverTitle, retry: { [weak self] in await self?.retryRename(place) })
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
