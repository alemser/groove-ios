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
    /// The model list didn't load, and none was loaded before.
    var catalogFailed = false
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
        // The reference catalog only feeds the model picker; without it, a
        // stylus is typed in. A reload keeps the list it already had.
        if let loaded = try? await catalogTask {
            catalog = loaded
            catalogFailed = false
        } else {
            catalogFailed = catalog.isEmpty
        }
        phase = .loaded
    }

    // MARK: Writes

    /// A stylus from the add form, named as sentences name it: its model, from
    /// the reference catalog when one was picked.
    func newStylus(_ req: StylusSaveRequest) -> StylusNewStylus {
        let model = req.model ?? catalog.first { $0.id == req.catalogId }?.model ?? ""
        return StylusNewStylus(request: req, sentenceName: model, hours: req.initialUsedHours ?? 0)
    }

    /// The confirmation a new stylus from the add form goes through when it
    /// is put on; nil when it is written at once (kept off, or a board without
    /// the inventory, which mounts its one stylus through `add`).
    func putOnConfirmation(_ req: StylusSaveRequest, mount: Bool) -> StylusChange? {
        guard mount, inventory != nil else { return nil }
        return .putOn(.new(newStylus(req)), replacing: mounted)
    }

    /// A new stylus kept off the turntable: written at once, then Undo. A
    /// board without the inventory registers and mounts it as its one stylus.
    /// One put on goes through `perform(.putOn(.new…))`, confirmed first.
    @discardableResult
    func add(_ new: StylusNewStylus) async -> Bool {
        guard inventory != nil else { return await store { try await $0.putStylusProfile(new.request) } }
        return await write({ try await $0.registerStylus(StylusRegisterRequest(stylus: new.request, mount: false)) }) { _ in
            StylusChange.added(new)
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
        case let .putOn(.existing(b), _): request = { try await $0.stylusAction(id: b.id, .mount, at: at) }
        case let .putOn(.new(n), _):
            request = { try await $0.registerStylus(StylusRegisterRequest(stylus: n.request, mount: true, at: at.map(Format.wire))) }
        case let .removePeriod(period, x): request = { try await $0.deleteStylusMount(id: x.id, mountId: period.id) }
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
    func addPeriod(to x: StylusEntry, from: Date, to: Date) async -> Bool {
        await write({ try await $0.addStylusMount(id: x.id, from: from, to: to) }) { _ in StylusChange.periodAdded(to: x) }
    }

    @discardableResult
    func editPeriod(of x: StylusEntry, _ period: StylusMountPeriod, from: Date, to: Date?) async -> Bool {
        let req = StylusPeriodRequest(editing: period, from: from, to: to)
        return await write({ try await $0.editStylusMount(id: x.id, mountId: period.id, req) }) { _ in
            StylusChange.periodSaved(of: x)
        }
    }

    // MARK: Undo

    /// The Undo bar on screen, while its undo still applies.
    private var undoMessage: Message?

    /// Takes the last change back: the undo goes back exactly as the write
    /// answered it; the answer is the inventory as it was, told "Undone.".
    /// A refusal tells the catalog's reason, with no Retry: the inventory
    /// changed since, and the same undo would be refused again.
    func undo(_ undo: StylusUndo) async {
        dropUndo()
        _ = await attempt { service in
            self.inventory = try await service.undoStylus(undo)
            self.messages?.info(StylusChange.undone)
        }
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

    /// Every stylus write, told by `MessageCenter` when it fails, with no
    /// Retry: a write that timed out may have happened, and sending it again
    /// would register a stylus twice; a refused one would be refused again.
    /// The sheet stays as it was, for the owner to look and save again.
    private func attempt(_ body: @escaping @MainActor (CatalogService) async throws -> Void) async -> Bool {
        guard let settings, let messages else { return false }
        return await messages.attempt(retry: false) {
            try await body(CatalogService(settings: settings))
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } != nil
    }
}
