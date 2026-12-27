import SwiftUI

/// The frame every stylus sheet shares: a form under a title, with Cancel,
/// and a save button when the sheet has one. It runs `save` and closes the
/// sheet when it succeeded; a failure is told by `MessageCenter` and the sheet stays.
struct StylusSheet<Content: View>: View {
    let title: String
    var saveTitle = "Save"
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
                            Button(saveTitle) {
                                // Busy from the tap itself: a second tap before
                                // the write starts must not send it twice.
                                guard !isSaving else { return }
                                isSaving = true
                                Task {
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

/// A change the owner confirms before it happens: what happens to each
/// stylus's hours, when it happened (just now, or earlier), and the action in
/// words. Nothing changes until that button is tapped.
struct StylusConfirmSheet: View {
    /// As it was when the sheet opened: the write it makes changes the styli
    /// it was built from while the sheet is still closing.
    @State private var change: StylusChange
    /// `at` is nil for just now.
    let run: (_ change: StylusChange, _ at: Date?) async -> Bool

    init(change: StylusChange, run: @escaping (_ change: StylusChange, _ at: Date?) async -> Bool) {
        _change = State(initialValue: change)
        self.run = run
    }

    @Environment(\.dismiss) private var dismiss
    @State private var earlier = false
    @State private var at = Date().addingTimeInterval(-stylusEarlierDefault)
    @State private var isSaving = false

    var body: some View {
        let confirmation = change.confirmation
        StylusSheet(title: "Confirm") {
            Section {
                Text(confirmation.title)
                    .font(.headline)
                    .foregroundStyle(Brand.text)
                ForEach(confirmation.bullets, id: \.self) { bullet in
                    Label(bullet, systemImage: "circle.fill")
                        .labelStyle(StylusBulletLabelStyle())
                }
            }
            if let question = confirmation.whenQuestion {
                Section(question) {
                    Picker(question, selection: $earlier) {
                        Text("Just now").tag(false)
                        Text("Earlier…").tag(true)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if earlier {
                        DatePicker("At", selection: $at, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                    }
                }
            }
            Section {
                Button(role: confirmation.destructive ? .destructive : nil) {
                    guard !isSaving else { return }
                    isSaving = true
                    Task {
                        defer { isSaving = false }
                        if await run(change, earlier ? at : nil) { dismiss() }
                    }
                } label: {
                    HStack {
                        if isSaving { ProgressView().padding(.trailing, 6) }
                        Text(confirmation.confirm).fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(isSaving)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A small dot before each line of a confirmation.
private struct StylusBulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon
                .font(.system(size: 6))
                .foregroundStyle(Brand.muted)
            configuration.title
                .font(.subheadline)
                .foregroundStyle(Brand.text)
        }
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
    /// The turntable it was on, asked when the hi-fi has turntables.
    let turntables: StylusTurntables
    let turntable: String?
    let save: (_ from: Date, _ to: Date?, _ turntable: String?) async -> Bool

    @State private var turntableValue: String?
    @State private var fromValue = Date()
    @State private var toValue = Date()

    var body: some View {
        StylusSheet(
            title: title,
            canSave: (to == nil || toValue > fromValue) && (!requiresChange || changed),
            save: { await save(fromValue, to == nil ? nil : toValue, turntableValue) }
        ) {
            Section {
                DatePicker("On", selection: $fromValue, in: ...Date(), displayedComponents: [.date, .hourAndMinute])
                if to != nil {
                    DatePicker("Off", selection: $toValue, in: fromValue...Date(), displayedComponents: [.date, .hourAndMinute])
                } else {
                    LabeledContent("Off", value: "Still on")
                }
                if !turntables.all.isEmpty || turntable != nil {
                    StylusTurntablePicker(turntables: turntables, selection: $turntableValue, none: "Not said")
                }
            } footer: {
                Text("Times are when the stylus went on and came off the turntable. Records heard in that period count for it.")
                    .foregroundStyle(Brand.muted)
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            turntableValue = turntable
            fromValue = from
            toValue = to ?? Date()
        }
    }

    private var changed: Bool { turntableValue != turntable || fromValue != from || (to.map { toValue != $0 } ?? false) }
}
