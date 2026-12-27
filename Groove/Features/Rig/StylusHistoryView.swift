import SwiftUI

/// One stylus's mount periods, newest first: when it went on and came off the
/// turntable, and the vinyl hours each period wore. Each period can be
/// corrected or removed, and a forgotten one added.
struct StylusHistoryView: View {
    let model: StylusModel
    let stylusID: Int64

    private enum PeriodEdit: Identifiable {
        case add
        case edit(StylusMountPeriod)

        var id: Int64 {
            if case .edit(let m) = self { return m.id }
            return 0
        }
    }

    @State private var editing: PeriodEdit?
    @State private var removing: StylusMountPeriod?

    /// The period being removed, as the change the owner confirms.
    private var removal: StylusChange? {
        guard let removing, let entry = model.inventory?.entry(stylusID) else { return nil }
        return .removePeriod(removing, of: entry)
    }

    var body: some View {
        Form {
            if let entry = model.inventory?.entry(stylusID) {
                Section {
                    if entry.mounts.isEmpty {
                        Text("Never on the turntable.")
                            .foregroundStyle(Brand.muted)
                    }
                    ForEach(entry.mounts) { period in
                        Button { editing = .edit(period) } label: { periodRow(period) }
                            .swipeActions {
                                Button("Remove", role: .destructive) { removing = period }
                            }
                            .contextMenu {
                                Button("Remove", systemImage: "trash", role: .destructive) { removing = period }
                            }
                    }
                } header: {
                    Text(entry.profile.displayName)
                } footer: {
                    Text("Tap a period to correct it; swipe it to remove it.")
                        .foregroundStyle(Brand.muted)
                }

                Section {
                    Button("Add a past period", systemImage: "plus") { editing = .add }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .grooveScreenBackground()
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { edit in
            switch edit {
            case .add:
                // Only offered with the inventory on screen.
                if let start = model.inventory?.pastPeriodDefault(now: Date()) {
                    StylusPeriodSheet(
                        title: "Add a past period",
                        from: start.from,
                        to: start.to,
                        turntables: model.turntables,
                        turntable: model.turntables.several ? nil : model.turntables.all.first?.id
                    ) { from, to, turntable in
                        guard let entry = model.inventory?.entry(stylusID) else { return false }
                        return await model.addPeriod(to: entry, from: from, to: to ?? Date(), turntable: turntable)
                    }
                }
            case .edit(let period):
                StylusPeriodSheet(
                    title: "Edit period",
                    from: Format.date(period.mountedAt) ?? Date(),
                    to: period.unmountedAt == nil ? nil : (Format.date(period.unmountedAt) ?? Date()),
                    requiresChange: true,
                    turntables: model.turntables,
                    turntable: period.turntableId
                ) { from, to, turntable in
                    guard let entry = model.inventory?.entry(stylusID) else { return false }
                    return await model.editPeriod(of: entry, period, from: from, to: to, turntable: turntable)
                }
            }
        }
        .confirmationDialog(
            removal?.confirmation.title ?? "",
            isPresented: $removing.isPresent(),
            titleVisibility: .visible,
            presenting: removal
        ) { change in
            Button(change.confirmation.confirm, role: .destructive) {
                Task { await model.perform(change) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            Text(change.confirmation.bullets.joined(separator: " "))
        }
    }

    private func periodRow(_ period: StylusMountPeriod) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Format.absolute(period.mountedAt))
                    .foregroundStyle(Brand.text)
                Text(period.unmountedAt == nil ? "still on" : "→ \(Format.absolute(period.unmountedAt))")
                    .font(.caption)
                    .foregroundStyle(period.unmountedAt == nil ? Brand.ok : Brand.muted)
                    .accessibilityLabel(period.unmountedAt == nil ? "still on" : "until \(Format.absolute(period.unmountedAt))")
                if let id = period.turntableId {
                    Text(model.turntables.heading(id))
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                }
            }
            Spacer()
            Text(Format.hours(period.vinylHours))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Brand.muted)
        }
    }
}
