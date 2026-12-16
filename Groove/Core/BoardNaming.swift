import Foundation

/// Reads and changes the connected board's name, and keeps it in `AppSettings`
/// for every screen that shows it. The board owns the name.
@MainActor
struct BoardNaming {
    let settings: AppSettings
    private var service: CatalogService { CatalogService(settings: settings) }

    /// Nil when the board didn't answer or its release has no names: the last
    /// name read stays.
    @discardableResult
    func read() async -> BoardName? {
        guard settings.isConfigured else { return nil }
        let host = settings.host
        guard let answer = try? await service.boardName() else { return nil }
        return keep(answer, from: host)
    }

    /// "" goes back to the default name.
    @discardableResult
    func rename(_ name: String) async throws -> BoardName? {
        let host = settings.host
        return keep(try await service.renameBoard(name), from: host)
    }

    /// An answer that comes after the app moved to another board is not that board's name.
    private func keep(_ answer: BoardName, from host: String) -> BoardName? {
        guard settings.host == host else { return nil }
        settings.boardName = answer.name
        return answer
    }
}
