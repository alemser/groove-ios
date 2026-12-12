import SwiftUI
import Observation

/// The stylus screen's data: the mounted stylus (`/catalog/stylus`, the
/// primary fetch) and every stylus with its mount history (`/catalog/styli`).
/// A board a release behind the inventory answers only the first; the screen
/// then offers what that board can do (CLAUDE.md rule 4).
@MainActor
@Observable
final class StylusModel {
    /// Read only while there is no inventory: an inventory write doesn't refresh it.
    var state: StylusState?
    /// Nil on a board without the inventory (it answers 404), and before the first load.
    var inventory: StylusInventory?
    var catalog: [StylusCatalogItem] = []
    var phase: Phase = .loading

    enum Phase: Equatable { case loading, loaded, error(String) }

    private var settings: AppSettings?
    private var messages: MessageCenter?

    /// The stylus on the turntable.
    var mounted: StylusEntry? {
        if let inventory { return inventory.mounted }
        return state?.mountedEntry
    }

    /// False only before the first stylus is registered: the screen is then the add form.
    var hasAnyStylus: Bool {
        if let inventory { return !inventory.styli.isEmpty }
        return state?.profile != nil
    }

    func configure(_ settings: AppSettings, messages: MessageCenter) {
        if self.settings == nil {
            self.settings = settings
            self.messages = messages
            Task { await load() }
        }
    }

    func load() async {
        guard let settings else { return }
        dropUndo()
        if state == nil { phase = .loading }
        let service = CatalogService(settings: settings)
        async let stateTask = service.stylusState()
        async let inventoryTask = service.stylusInventory()
        async let catalogTask = service.stylusCatalog()
        do {
            state = try await stateTask
        } catch {
            if state == nil {
                phase = .error(error.localizedForDisplay)
            }
            return
        }
        // Only a 404 means a board without the inventory. Any other failure is
        // not one: read as one, a board with styli stored and none on would get
        // the first-stylus form, and its Save would register a duplicate. A
        // reload keeps the inventory it already had.
        do {
            inventory = try await inventoryTask
        } catch let APIError.http(status, _) where status == 404 {
            inventory = nil
        } catch {
            if inventory == nil {
                phase = .error(error.localizedForDisplay)
                return
            }
        }
        // The reference catalog only feeds the model picker.
        catalog = (try? await catalogTask) ?? catalog
        phase = .loaded
    }

    // MARK: Writes

    /// A new stylus, on the turntable now or stored. A board without the
    /// inventory registers and mounts it as its one stylus.
    @discardableResult
    func register(_ req: StylusSaveRequest, mount: Bool) async -> Bool {
        guard let before = inventory else { return await store { try await $0.putStylusProfile(req) } }
        return await write({ try await $0.registerStylus(StylusRegisterRequest(stylus: req, mount: mount)) }) { after in
            guard let added = after.styli.first(where: { before.entry($0.id) == nil }) else { return nil }
            return added.profile.lifecycle == .mounted
                ? "\(added.profile.sentenceName) is on."
                : "The \(added.profile.sentenceName) was added to your styli."
        }
    }

    /// A stylus's model edited: no Undo. A board without the inventory edits its mounted one.
    @discardableResult
    func update(id: Int64, _ req: StylusSaveRequest) async -> Bool {
        guard inventory != nil else { return await store { try await $0.putStylusProfile(req) } }
        return await write({ try await $0.updateStylus(id: id, req) }) { _ in nil }
    }

    /// The mounted stylus retired and a new one mounted now: a board without
    /// the inventory, which has no other way to change its stylus.
    @discardableResult
    func replace(_ req: StylusSaveRequest) async -> Bool {
        await store { try await $0.replaceStylusProfile(req) }
    }

    /// A change the owner confirmed, then told with Undo (a delete has none).
    /// `at` is nil for now.
    @discardableResult
    func perform(_ change: StylusChange, at: Date? = nil) async -> Bool {
        let request: (CatalogService) async throws -> StylusWriteAnswer
        switch change {
        case let .putOn(b, _): request = { try await $0.stylusAction(id: b.id, .mount, at: at) }
        case let .takeOff(a): request = { try await $0.stylusAction(id: a.id, .unmount, at: at) }
        case let .wearOut(a): request = { try await $0.stylusAction(id: a.id, .retire, at: at) }
        case let .bringBack(a): request = { try await $0.stylusAction(id: a.id, .unretire) }
        case let .delete(a): request = { try await $0.deleteStylus(id: a.id) }
        case let .record(gap, b):
            // The period the gap covers; an open gap: on from its start.
            guard let from = Format.date(gap.from) else { return false }
            if let to = Format.date(gap.to) {
                request = { try await $0.addStylusMount(id: b.id, from: from, to: to) }
            } else {
                request = { try await $0.stylusAction(id: b.id, .mount, at: from) }
            }
        }
        return await write(request) { change.doneMessage(after: $0) }
    }

    @discardableResult
    func addPeriod(id: Int64, from: Date, to: Date) async -> Bool {
        await write({ try await $0.addStylusMount(id: id, from: from, to: to) }) { _ in "The period was added." }
    }

    @discardableResult
    func editPeriod(id: Int64, _ period: StylusMountPeriod, from: Date, to: Date?) async -> Bool {
        let req = StylusPeriodRequest(editing: period, from: from, to: to)
        return await write({ try await $0.editStylusMount(id: id, mountId: period.id, req) }) { _ in "The period was saved." }
    }

    @discardableResult
    func deletePeriod(id: Int64, mountId: Int64) async -> Bool {
        await write({ try await $0.deleteStylusMount(id: id, mountId: mountId) }) { _ in
            "The period was removed. Its records count for no stylus."
        }
    }

    // MARK: Undo

    /// The Undo bar on screen, while its undo still applies.
    private var undoMessage: Message?

    /// Takes the last change back: the undo goes back exactly as the write
    /// answered it; the answer is the inventory as it was.
    func undo(_ undo: StylusUndo) async {
        dropUndo()
        _ = await attempt { self.inventory = try await $0.undoStylus(undo) }
    }

    /// An undo applies only to the inventory its write left: the next write
    /// or reload takes the bar away.
    private func dropUndo() {
        if let undoMessage { messages?.dismiss(undoMessage) }
        undoMessage = nil
    }

    /// An inventory write. `done` words its result from the inventory after
    /// it, told with Undo; nil: nothing told (a model edit, a delete).
    private func write(
        _ request: @escaping (CatalogService) async throws -> StylusWriteAnswer,
        done: @escaping (StylusInventory) -> String?
    ) async -> Bool {
        await attempt { service in
            let answer = try await request(service)
            self.dropUndo()
            self.inventory = answer.inventory
            if let undo = answer.undo, let text = done(answer.inventory) {
                self.undoMessage = self.messages?.undoable(text) { await self.undo(undo) }
            }
        }
    }

    /// A write on `/catalog/stylus`, which answers with the mounted stylus
    /// only: the inventory is read again after it.
    private func store(_ request: @escaping (CatalogService) async throws -> StylusState) async -> Bool {
        await attempt { service in
            self.state = try await request(service)
            self.inventory = (try? await service.stylusInventory()) ?? self.inventory
        }
    }

    private func attempt(_ body: @escaping @MainActor (CatalogService) async throws -> Void) async -> Bool {
        guard let settings, let messages else { return false }
        return await messages.attempt {
            try await body(CatalogService(settings: settings))
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } != nil
    }
}
