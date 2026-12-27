import SwiftUI

/// A turntable to pick, in the stylus forms and sheets. `none` is the row for
/// no turntable, when that can be said.
struct StylusTurntablePicker: View {
    let turntables: StylusTurntables
    @Binding var selection: String?
    var none: String?

    var body: some View {
        Picker("Turntable", selection: $selection) {
            if let none { Text(none).tag(String?.none) }
            ForEach(turntables.all) { Text($0.label).tag(Optional($0.id)) }
            // A past period can name one that is gone.
            if let id = selection, !turntables.all.contains(where: { $0.id == id }) {
                Text(turntables.label(id)).tag(Optional(id))
            }
        }
    }
}

/// Asks which turntable a mounted stylus is on. `closes` is false inside
/// another step, which shows itself once the turntable is named.
struct StylusPlaceSheet: View {
    let model: StylusModel
    let entry: StylusEntry
    var closes = true

    @State private var chosen: String?

    var body: some View {
        StylusSheet(title: "Which turntable?", canSave: chosen != nil, save: {
            guard let chosen else { return false }
            return await model.place(entry, on: chosen) && closes
        }) {
            Section {
                Text("Which turntable is the \(entry.profile.sentenceName) on?")
                    .font(.headline)
                    .foregroundStyle(Brand.text)
                StylusTurntablePicker(turntables: model.turntables, selection: $chosen, none: "Choose…")
            } footer: {
                Text("The \(entry.profile.sentenceName) keeps its \(entry.hoursLabel). From now on it counts the records played on that turntable. \(Self.notListed)")
                    .foregroundStyle(Brand.muted)
            }
        }
        .presentationDetents([.medium, .large])
    }

    static let notListed = "Not listed? Add it in Hi-Fi › Remote Control first."
}

/// Puts a stylus on a turntable, step by step: the turntable of the stylus
/// that is on without one, which turntable this one goes on when there are
/// several, then the confirmation.
struct StylusPutOnSheet: View {
    let model: StylusModel
    let candidate: StylusCandidate
    /// The turntable already chosen, nil when it wasn't.
    let turntable: String?
    /// After the change was written.
    var onDone: () -> Void = {}

    @State private var picked: String?

    var body: some View {
        let tables = model.turntables
        if let unplaced = tables.unplaced {
            StylusPlaceSheet(model: model, entry: unplaced, closes: false)
        } else if turntable == nil, picked == nil, tables.several {
            StylusSheet(title: "Which turntable?") {
                Section("The \(candidate.sentenceName) goes on") {
                    ForEach(tables.all.filter { tables.stylus(on: $0.id)?.id != candidate.stylusID }) { table in
                        StylusOpenRow(
                            title: table.label,
                            subtitle: tables.stylus(on: table.id).map { "The \($0.profile.sentenceName) is on it" } ?? "No stylus on it"
                        ) { picked = table.id }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        } else {
            let id = turntable ?? picked ?? tables.defaultId
            StylusConfirmSheet(change: .putOn(candidate, replacing: tables.stylus(on: id), on: tables.place(id),
                                              leaving: candidate.turntableId.map(tables.place))) { change, at in
                let done = await model.perform(change, at: at)
                if done { onDone() }
                return done
            }
        }
    }
}

/// Which turntable the records played on, newest first: the ones Oceano
/// couldn't tell or only guessed, and the latest others, each to correct.
struct StylusListeningsView: View {
    let model: StylusModel

    var body: some View {
        let tables = model.turntables
        Form {
            Section {
                ForEach(model.listenings ?? []) { listening in
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Format.absolute(listening.from)) · \(Format.hours(listening.vinylHours))")
                                .foregroundStyle(Brand.text)
                            Text(tables.text(for: listening))
                                .font(.caption)
                                .foregroundStyle(listening.placement == .undecided ? Brand.warn : Brand.muted)
                        }
                        StylusTurntablePicker(
                            turntables: tables,
                            selection: Binding(
                                get: { listening.turntableId },
                                set: { choice in Task { await model.answer(listening, choice) } }
                            ),
                            none: listening.answered == true ? "As Oceano heard it"
                                : listening.turntableId == nil ? "Choose…" : nil
                        )
                        .pickerStyle(.menu)
                        if listening.placement == .inferred {
                            Button("That's right") { Task { await model.answer(listening, listening.turntableId) } }
                                .fontWeight(.semibold)
                        }
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("Correct one and its hours move to the stylus that was on that turntable.")
                    .foregroundStyle(Brand.muted)
            }
        }
        .scrollContentBackground(.hidden)
        .grooveScreenBackground()
        .navigationTitle(Self.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    static let title = "Records and turntables"
}

/// A turntable's stylus on its equipment screen, and the way to choose it.
struct TurntableStylusSection: View {
    let item: RigEquipmentItem
    let inventory: StylusInventory

    var body: some View {
        let on = inventory.allMounted.first { $0.turntableId == item.id }
        Section("Stylus") {
            NavigationLink {
                StylusView(turntable: item.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(on?.profile.displayName ?? "Not chosen yet").foregroundStyle(Brand.text)
                    Text(on?.metrics.lifeLeftLabel ?? "Choose its stylus")
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                }
            }
        }
    }
}
