import SwiftUI

/// The styli: the one on each turntable and its life left, the others
/// (stored or worn out), and vinyl that counts for none until the owner says. Wear is
/// computed server-side from vinyl play time and the owner's mount periods
/// (groove-catalog `/catalog/styli`, docs/stylus-policy.md there); the screen
/// shows it as life left (`StylusMetrics.lifeLeftPercent`).
///
/// A tap that only opens something ends in "›". A tap that changes something
/// is never loose on the screen: it is the card's one primary button, or in
/// the "⋯" menu, and it always asks first (`StylusConfirmSheet`); the result
/// is then told with Undo. Before the first stylus is registered, the screen
/// is the add form.
struct StylusView: View {
    /// Opened from a turntable with no stylus on: once the styli are read,
    /// asks which turntable the stylus that is on is on, or, with that known,
    /// shows this one's Change stylus sheet.
    var turntable: String?

    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(\.locale) private var locale
    @State private var model = StylusModel()

    /// Takes the screen's locale when the screen appears.
    @State private var firstDraft = StylusDraft(locale: .autoupdatingCurrent)
    /// Nothing is registered yet, so nothing is mounted: the first stylus goes on by default.
    @State private var firstMount = true
    @State private var firstTurntable: String?
    @State private var showListenings = false
    @State private var isSaving = false
    @State private var route: StylusRoute?
    @State private var historyID: Int64?
    @State private var gapChoice: [StylusGap: Int64] = [:]
    @AppStorage(StylusReminderSettings.enabledKey) private var reminderEnabled = StylusReminderSettings.enabledDefault
    @AppStorage(StylusReminderSettings.thresholdKey) private var reminderThreshold = StylusReminderSettings.thresholdDefault
    @AppStorage(StylusReminderSettings.lastProfileKey) private var reminderLastProfileID = 0

    var body: some View {
        Group {
            switch model.phase {
            case .loading:
                LoadingView()
            case .error(let message):
                ErrorStateView(message: message) { Task { await model.load() } }
            case .loaded:
                content
            }
        }
        .grooveScreenBackground()
        .navigationTitle("Stylus")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            firstDraft.locale = locale
            model.configure(settings, messages: messages)
        }
        .onChange(of: model.phase) { _, phase in
            guard phase == .loaded else { return }
            firstTurntable = firstTurntable ?? turntable
            evaluateReminder()
            if let turntable, model.hasAnyStylus, model.turntables.stylus(on: turntable) == nil {
                route = model.turntables.unplaced.map(StylusRoute.place) ?? .change(turntable: turntable)
            }
        }
        .onChange(of: model.mounted?.metrics.lifeLeftPercent) { _, _ in evaluateReminder() }
        .onChange(of: model.mounted?.profile.id) { _, _ in evaluateReminder() }
        .onChange(of: reminderEnabled) { _, _ in evaluateReminder() }
        .onChange(of: reminderThreshold) { _, _ in evaluateReminder() }
        .stylusSheets($route, model: model)
        .navigationDestination(isPresented: $showListenings) { StylusListeningsView(model: model) }
        .navigationDestination(item: $historyID) { StylusHistoryView(model: model, stylusID: $0) }
    }

    @ViewBuilder
    private var content: some View {
        Form {
            if !model.hasAnyStylus {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No stylus yet")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Brand.text)
                        Text("Add the stylus on your turntable and Oceano counts its wear from the vinyl it hears.")
                            .font(.subheadline)
                            .foregroundStyle(Brand.muted)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                }
                StylusFormSections(draft: $firstDraft, catalog: model.catalog, catalogFailed: model.catalogFailed)
                if model.inventory != nil {
                    StylusMountToggleSection(mount: $firstMount, turntables: model.turntables, turntable: $firstTurntable)
                }
                firstSaveSection
            } else {
                if let inventory = model.inventory, inventory.unattributed.vinylHours > 0 {
                    unattributedSection(inventory)
                }
                if let hours = model.inventory?.unattributed.undecidedVinylHours, hours > 0 {
                    undecidedSection(hours)
                }
                ForEach(model.turntables.cards) { cardSection($0) }
                if let inventory = model.inventory {
                    if !inventory.others.isEmpty {
                        othersSection(inventory)
                    }
                    Section {
                        StylusOpenRow(title: "Add a stylus") { route = .form(.add(putOn: model.mounted == nil || !model.turntables.free.isEmpty)) }
                        if model.turntables.several {
                            StylusOpenRow(title: StylusListeningsView.title, subtitle: "Which turntable each record played on") {
                                showListenings = true
                            }
                        }
                    }
                }
                if model.mounted != nil {
                    reminderSection
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    // MARK: - Vinyl with no stylus

    private func unattributedSection(_ inventory: StylusInventory) -> some View {
        Section {
            ForEach(inventory.unattributed.gaps, id: \.self) { gap in
                let choice = Binding<Int64?>(
                    get: { gapChoice[gap] ?? inventory.styli.first?.id },
                    set: { gapChoice[gap] = $0 }
                )
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(Format.hours(gap.vinylHours))\(gap.turntableId.map { " on the \(model.turntables.label($0))" } ?? "") \(gap.span)")
                        .foregroundStyle(Brand.text)
                    Picker("It was", selection: choice) {
                        ForEach(inventory.styli) { entry in
                            Text(entry.pickerLabel).tag(Optional(entry.id))
                        }
                    }
                    .pickerStyle(.menu)
                    Button("Record it…") {
                        guard let entry = choice.wrappedValue.flatMap(inventory.entry) else { return }
                        route = .confirm(.record(gap, to: entry))
                    }
                    .fontWeight(.semibold)
                    .disabled(choice.wrappedValue == nil)
                }
                .buttonStyle(.borderless)
                .padding(.vertical, 4)
            }
        } header: {
            Text("Vinyl with no stylus")
        } footer: {
            Text("Records played while no stylus was on the turntable count for no stylus until you say which one it was.")
                .foregroundStyle(Brand.muted)
        }
    }

    /// Styli were on several turntables and nothing says which one played.
    private func undecidedSection(_ hours: Double) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(Format.hours(hours)) of records on a turntable Oceano couldn't tell").foregroundStyle(Brand.text)
                Button("Say which…") { showListenings = true }
                    .fontWeight(.semibold)
                    .buttonStyle(.borderless)
            }
            .padding(.vertical, 4)
        } footer: {
            Text("They count for no stylus until you say which turntable they played on.")
                .foregroundStyle(Brand.muted)
        }
    }

    // MARK: - On the turntable

    /// One turntable: the stylus on it, or none.
    private func cardSection(_ card: TurntableCard) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                switch card {
                case .mounted(let entry):
                    mountedCard(entry)
                    inputHint(entry.turntableId)
                case .empty(let table):
                    let place = model.turntables.place(table?.id)
                    Text(place.isNamed ? "No stylus on \(place.words)" : StylusText.noneOnTitle)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Brand.text)
                    Text(place.isNamed ? "Records you play there count for no stylus." : StylusText.noneOnLine)
                        .font(.subheadline)
                        .foregroundStyle(Brand.muted)
                        .padding(.top, 6)
                    StylusPrimaryButton(title: "Put a stylus on") { route = .change(turntable: table?.id) }
                        .padding(.top, 20)
                    inputHint(table?.id)
                }
            }
            .padding(.vertical, 12)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        } footer: {
            Text(StylusText.countedFrom)
                .foregroundStyle(Brand.muted)
        }
    }

    @ViewBuilder
    private func inputHint(_ turntable: String?) -> some View {
        if let hint = model.turntables.inputHint(turntable) {
            Label(hint, systemImage: "cable.connector")
                .font(.subheadline)
                .foregroundStyle(Brand.warn)
                .padding(.top, 16)
        }
    }

    @ViewBuilder
    private func mountedCard(_ entry: StylusEntry) -> some View {
        let p = entry.profile
        let m = entry.metrics
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.turntables.heading(entry.turntableId))
                    .textCase(.uppercase)
                    .font(.footnote.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(Brand.ok)
                Text(p.displayName)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Brand.text)
                    .padding(.top, 8)
                Text("\(p.stylusProfile) · since \(Format.day(entry.mountedSince))")
                    .font(.subheadline)
                    .foregroundStyle(Brand.muted)
                    .padding(.top, 4)
            }
            Spacer()
            // A board without the inventory: Edit only, no history or Undo.
            StylusMoreMenu(entry: entry, route: $route, olderBoard: model.inventory == nil) { historyID = entry.id }
        }

        LifeLeftRing(metrics: m)
            .frame(width: 200, height: 200)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)

        VStack(spacing: 12) {
            StylusStatRow.hours("Played", m.stylusHoursTotal)
            StylusStatRow.hours("Life left", m.remainingHours)
            StylusStatRow(label: "Status", value: m.state.title, valueColor: m.state.color)
        }

        if StylusReminderSettings.isDue(m, enabled: reminderEnabled, thresholdLeftPercent: reminderThreshold) {
            Label(m.reminderText, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Brand.warn)
                .padding(.top, 16)
        }

        if let hours = entry.inferredVinylHours {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(Format.hours(hours)) of it is Oceano's best guess, from the amplifier's input.")
                    .foregroundStyle(Brand.muted)
                Button("Check it") { showListenings = true }.buttonStyle(.borderless)
            }
            .font(.subheadline)
            .padding(.top, 16)
        }

        if model.turntables.unplaced?.id == entry.id {
            VStack(alignment: .leading, spacing: 4) {
                Text("Which turntable is it on? Each one counts the records played on it.")
                    .foregroundStyle(Brand.muted)
                Button("Choose the turntable") { route = .place(entry) }.buttonStyle(.borderless)
            }
            .font(.subheadline)
            .padding(.top, 16)
        }

        // A board a release behind the inventory replaces its stylus through
        // `/catalog/stylus`, as before the inventory.
        Group {
            if model.inventory != nil {
                StylusPrimaryButton(title: "Change stylus") { route = .change(turntable: entry.turntableId) }
            } else {
                StylusPrimaryButton(title: StylusFormSheet.replaceNow) { route = .form(.replace(p)) }
            }
        }
        .padding(.top, 20)
    }

    // MARK: - Other styli

    private func othersSection(_ inventory: StylusInventory) -> some View {
        Section("Other styli") {
            ForEach(inventory.others) { entry in
                NavigationLink {
                    StylusDetailView(model: model, stylusID: entry.id)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.profile.displayName).foregroundStyle(Brand.text)
                        Text(entry.usageLine)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Brand.muted)
                    }
                }
            }
        }
    }

    // MARK: - First stylus

    /// What the first stylus's button does: open the put-on confirmation, add
    /// it, or (a board without the inventory) save it as its one stylus.
    private var firstSaveTitle: String {
        guard model.inventory != nil else { return "Save stylus" }
        return StylusFormSheet.addTitle(putOn: firstMount)
    }

    private var firstSaveSection: some View {
        Section {
            Button {
                guard !isSaving else { return }
                if let candidate = model.toPutOn(firstDraft.request, mount: firstMount) {
                    // Over the form, which stays filled in if it is cancelled.
                    route = .putOn(candidate, turntable: firstTurntable)
                    return
                }
                isSaving = true
                Task {
                    defer { isSaving = false }
                    if await model.add(model.newStylus(firstDraft.request)) {
                        firstDraft = StylusDraft(locale: locale)
                    }
                }
            } label: {
                HStack {
                    Spacer()
                    if isSaving { ProgressView().tint(Brand.accent).padding(.trailing, 6) }
                    Text(isSaving ? "Saving…" : firstSaveTitle).fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(isSaving || !firstDraft.canSave)
        } footer: {
            // A board without the inventory always mounts its one stylus.
            Text(model.inventory == nil || firstMount
                 ? "It goes on the turntable now and wears from the records you play."
                 : "It is stored until you put it on the turntable.")
                .foregroundStyle(Brand.muted)
        }
    }

    // MARK: - Replacement reminder

    private var reminderSection: some View {
        Section {
            Toggle("Replacement alert", isOn: $reminderEnabled)
            if reminderEnabled {
                Stepper(value: $reminderThreshold, in: StylusReminderSettings.thresholdRange, step: 1) {
                    Text("Remind me at \(reminderThreshold)% life left")
                }
            }
        } footer: {
            Text(
                reminderEnabled
                    ? "You will be warned when remaining stylus life reaches this threshold."
                    : "Enable to receive replacement reminders."
            )
            .foregroundStyle(Brand.muted)
        }
    }

    /// Posts the reminder once per stylus each time it crosses the threshold,
    /// keyed on the mounted stylus's id. Permission to notify is asked here,
    /// once the reminder is on and a stylus is mounted, never on an empty screen.
    private func evaluateReminder() {
        guard reminderEnabled, let mounted = model.mounted else { return }
        Task { await Notifier.requestPermissionIfNeeded() }

        let profileID = Int(mounted.profile.id)
        if StylusReminderSettings.isDue(mounted.metrics, enabled: reminderEnabled, thresholdLeftPercent: reminderThreshold) {
            guard reminderLastProfileID != profileID else { return }
            reminderLastProfileID = profileID
            Task {
                await Notifier.post(
                    id: "stylus-replacement-\(profileID)",
                    title: "Stylus replacement reminder",
                    body: mounted.metrics.reminderText,
                    destination: .stylus
                )
            }
        } else if reminderLastProfileID == profileID {
            // Rearm the reminder for the same stylus if its life left moves back above the threshold.
            reminderLastProfileID = 0
        }
    }
}

/// The one primary button of a stylus card or detail screen: full width,
/// filled. What it changes, it asks first.
struct StylusPrimaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(Brand.accent)
    }
}

/// The life left gauge: a track circle with the life left drawn clockwise
/// from 12 o'clock (full when new, shrinking as it wears), the whole percent
/// in the middle. Full size on Stylus, compact on the Hi-Fi card. VoiceOver
/// reads it as one: "82 percent life left".
struct LifeLeftRing: View {
    let metrics: StylusMetrics
    var compact = false

    /// The number follows Dynamic Type, but never grows past the ring's middle.
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 44
    @ScaledMetric(relativeTo: .title3) private var compactNumberSize: CGFloat = 20

    var body: some View {
        let line: CGFloat = compact ? 8 : 14
        let percent = metrics.lifeLeftPercent
        GeometryReader { geo in
            ZStack {
                Circle()
                    .stroke(Brand.cardElevated, lineWidth: line)
                Circle()
                    .trim(from: 0, to: CGFloat(min(percent, 100)) / 100)
                    .stroke(metrics.state.color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: compact ? 2 : 6) {
                    // Chosen: the number takes at most about a third of the
                    // ring's width, so the caption still fits inside it.
                    Text("\(percent)%")
                        .font(.system(size: min(compact ? compactNumberSize : numberSize, geo.size.width * 0.3),
                                      weight: .semibold).monospacedDigit())
                        .foregroundStyle(Brand.text)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                    Text("life left")
                        .textCase(.uppercase)
                        .font((compact ? Font.caption2 : .caption).weight(.semibold))
                        .tracking(0.6)
                        .foregroundStyle(Brand.muted)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                }
                .padding(.horizontal, compact ? 8 : 24)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(percent) percent life left")
    }
}

extension StylusCondition {
    var color: Color {
        switch self {
        case .overdue: Brand.err
        case .soon: Brand.warn
        case .plan: Brand.gold
        case .healthy: Brand.ok
        }
    }
}

extension StylusLifecycle {
    var color: Color {
        switch self {
        case .mounted: Brand.ok
        case .stored: Brand.teal
        case .retired: Brand.muted
        }
    }
}

/// One figure of a stylus: its label and value in an outlined box. VoiceOver
/// reads it as one: "Played, 135 hours".
struct StylusStatRow: View {
    var label: String
    var value: String
    var valueColor: Color = Brand.text
    /// How VoiceOver says the value, when it differs from what is shown.
    var spokenValue: String? = nil

    /// Whole hours: "135 h", said "135 hours".
    static func hours(_ label: String, _ hours: Double) -> StylusStatRow {
        StylusStatRow(label: label, value: Format.hours(hours, fractionDigits: 0),
                      spokenValue: Format.hoursSpoken(hours, fractionDigits: 0))
    }

    var body: some View {
        HStack {
            Text(label)
                .textCase(.uppercase)
                .font(.footnote.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(Brand.muted)
            Spacer()
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(valueColor)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Brand.text.opacity(0.85), lineWidth: 1.5)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(spokenValue ?? value)")
    }
}
