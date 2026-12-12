import SwiftUI

/// The frame every stylus sheet shares: a form under a title, with Cancel,
/// and Save when the sheet has one. Save runs `save` and closes the sheet
/// when it succeeded; a failure is told by `MessageCenter` and the sheet stays.
struct StylusSheet<Content: View>: View {
    let title: String
    var canSave = true
    var save: (() async -> Bool)? = nil
    @ViewBuilder let content: () -> Content

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form { content() }
                .scrollContentBackground(.hidden)
                .grooveScreenBackground()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    if let save {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                Task {
                                    isSaving = true
                                    defer { isSaving = false }
                                    if await save() { dismiss() }
                                }
                            }
                            .disabled(isSaving || !canSave)
                        }
                    }
                }
        }
    }
}

/// Chosen: how far back an "earlier" moment starts, in the "when?" sheet and
/// for a new past period: an hour, already in the past and a few turns of the
/// picker from most corrections the same day. Same value in groove-android.
let stylusEarlierDefault: TimeInterval = 60 * 60

/// A stylus move that asks when it happened: now, or an earlier moment the
/// owner forgot to register (a swap made yesterday).
struct StylusWhenAsk: Identifiable {
    let id = UUID()
    let title: String
    let confirm: String
    var message: String? = nil
    var destructive = false
    /// `at` is nil for now.
    let run: (_ at: Date?) async -> Bool
}

struct StylusWhenSheet: View {
    let ask: StylusWhenAsk

    @Environment(\.dismiss) private var dismiss
    @State private var earlier = false
    @State private var at = Date().addingTimeInterval(-stylusEarlierDefault)
    @State private var isSaving = false

    var body: some View {
        StylusSheet(title: ask.title) {
            Section {
                Picker("When", selection: $earlier) {
                    Text("Now").tag(false)
                    Text("Earlier").tag(true)
                }
                .pickerStyle(.segmented)
                if earlier {
                    DatePicker("At", selection: $at, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                }
            } footer: {
                if let message = ask.message {
                    Text(message).foregroundStyle(Brand.muted)
                }
            }
            Section {
                Button(role: ask.destructive ? .destructive : nil) {
                    Task {
                        isSaving = true
                        defer { isSaving = false }
                        if await ask.run(earlier ? at : nil) { dismiss() }
                    }
                } label: {
                    Text(ask.confirm).fontWeight(.semibold).frame(maxWidth: .infinity)
                }
                .disabled(isSaving)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// One period a stylus was on the turntable: a new past one, or one being
/// corrected. An open period (still on) keeps no end. A correction saves only
/// once something was changed.
struct StylusPeriodSheet: View {
    let title: String
    let from: Date
    /// Nil: the period is open, the stylus still on.
    let to: Date?
    var requiresChange = false
    let save: (_ from: Date, _ to: Date?) async -> Bool

    @State private var fromValue = Date()
    @State private var toValue = Date()

    var body: some View {
        StylusSheet(
            title: title,
            canSave: (to == nil || toValue > fromValue) && (!requiresChange || changed),
            save: { await save(fromValue, to == nil ? nil : toValue) }
        ) {
            Section {
                DatePicker("On", selection: $fromValue, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                if to != nil {
                    DatePicker("Off", selection: $toValue, in: fromValue...Date(), displayedComponents: [.date, .hourAndMinute])
                } else {
                    LabeledContent("Off", value: "Still on")
                }
            } footer: {
                Text("Times are when the stylus went on and came off the turntable. Records heard in that period count toward it.")
                    .foregroundStyle(Brand.muted)
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            fromValue = from
            toValue = to ?? Date()
        }
    }

    private var changed: Bool { fromValue != from || (to.map { toValue != $0 } ?? false) }
}
