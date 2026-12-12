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
                    Text("Tap a period to correct its dates; swipe it to remove it.")
                        .foregroundStyle(Brand.muted)
                }

                Section {
                    Button("Add a Past Period", systemImage: "plus") { editing = .add }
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
                StylusPeriodSheet(
                    title: "Add a Past Period",
                    from: Date().addingTimeInterval(-stylusEarlierDefault),
                    to: Date()
                ) { from, to in
                    await model.addPeriod(id: stylusID, from: from, to: to ?? Date())
                }
            case .edit(let period):
                StylusPeriodSheet(
                    title: "Edit Period",
                    from: Format.date(period.mountedAt) ?? Date(),
                    to: period.unmountedAt == nil ? nil : (Format.date(period.unmountedAt) ?? Date()),
                    requiresChange: true
                ) { from, to in
                    await model.editPeriod(id: stylusID, period, from: from, to: to)
                }
            }
        }
        .confirmationDialog(
            "Remove this period?",
            isPresented: $removing.isPresent(),
            titleVisibility: .visible,
            presenting: removing
        ) { period in
            Button("Remove", role: .destructive) {
                Task { await model.deletePeriod(id: stylusID, mountId: period.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The records heard in it will count toward no stylus.")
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
            }
            Spacer()
            Text(Format.hours(period.vinylHours))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Brand.muted)
        }
    }
}
