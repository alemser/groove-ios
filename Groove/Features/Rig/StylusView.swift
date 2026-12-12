import SwiftUI

/// The turntable's styli: the one on the turntable and its wear, the others
/// (stored or worn out), and vinyl heard while none was on. Wear is computed
/// server-side from vinyl play time and the owner's mount periods
/// (groove-catalog `/catalog/styli`, docs/stylus-policy.md there).
///
/// A tap that only opens something ends in "›". A tap that changes something
/// is never loose on the screen: it is the card's one primary button, or in
/// the "⋯" menu, and it always asks first (`StylusConfirmSheet`); the result
/// is then told with Undo. Before the first stylus is registered, the screen
/// is the add form.
struct StylusView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @State private var model = StylusModel()

    @State private var firstDraft = StylusDraft()
    /// Nothing is registered yet, so nothing is mounted: the first stylus goes on by default.
    @State private var firstMount = true
    @State private var isSaving = false
    @State private var route: StylusRoute?
    @State private var historyID: Int64?
    @State private var gapChoice: [StylusGap: Int64] = [:]
    @AppStorage("stylusAlertEnabled") private var stylusAlertEnabled = true
    @AppStorage("stylusAlertThresholdLeftPercent") private var stylusAlertThresholdLeftPercent = 15
    @AppStorage("stylusAlertLastProfileID") private var stylusAlertLastProfileID = 0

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
            model.configure(settings, messages: messages)
            if stylusAlertEnabled { await Notifier.requestPermissionIfNeeded() }
        }
        .onChange(of: model.phase) { _, phase in
            if phase == .loaded { evaluateStylusAlert() }
        }
        .onChange(of: model.mounted?.metrics.wearPercent) { _, _ in evaluateStylusAlert() }
        .onChange(of: model.mounted?.profile.id) { _, _ in evaluateStylusAlert() }
        .onChange(of: stylusAlertEnabled) { _, isEnabled in
            if isEnabled {
                Task { await Notifier.requestPermissionIfNeeded() }
            }
            evaluateStylusAlert()
        }
        .onChange(of: stylusAlertThresholdLeftPercent) { _, _ in evaluateStylusAlert() }
        .stylusSheets($route, model: model)
        .navigationDestination(item: $historyID) { StylusHistoryView(model: model, stylusID: $0) }
    }

    @ViewBuilder
    private var content: some View {
        Form {
            if !model.hasAnyStylus {
                StylusFormSections(draft: $firstDraft, catalog: model.catalog)
                if model.inventory != nil {
                    StylusMountToggleSection(mount: $firstMount, hasMounted: false)
                }
                firstSaveSection
            } else {
                if let inventory = model.inventory, inventory.unattributed.vinylHours > 0 {
                    unattributedSection(inventory)
                }
                turntableSection
                if let inventory = model.inventory {
                    if !inventory.others.isEmpty {
                        othersSection(inventory)
                    }
                    Section {
                        StylusOpenRow(title: "Add a stylus") { route = .form(.add(putOn: model.mounted == nil)) }
                    }
                }
                if model.mounted != nil {
                    alertSection
                    if shouldShowReplacementAlert, let left = currentLifeLeftPercent {
                        replacementAlertSection(leftPercent: left)
                    }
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
                    Text("\(Format.hours(gap.vinylHours)) \(gap.span)")
                        .foregroundStyle(Brand.text)
                    Picker("It was", selection: choice) {
                        ForEach(inventory.styli) { entry in
                            Text(entry.pickerLabel).tag(Optional(entry.id))
                        }
                    }
                    .pickerStyle(.menu)
                    Button("Record It…") {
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
            Text("Vinyl with No Stylus")
        } footer: {
            Text("Records played while no stylus was on the turntable count toward no stylus until you say which one it was.")
                .foregroundStyle(Brand.muted)
        }
    }

    // MARK: - On the turntable

    private var turntableSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                if let entry = model.mounted {
                    mountedCard(entry)
                } else {
                    Text("No stylus on the turntable")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Brand.text)
                    Text("Records you play now count for no stylus.")
                        .font(.subheadline)
                        .foregroundStyle(Brand.muted)
                        .padding(.top, 6)
                    StylusPrimaryButton(title: "Put a Stylus On") { route = .change }
                        .padding(.top, 20)
                }
            }
            .padding(.vertical, 12)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        } footer: {
            Text("Counted from recognized vinyl plays.")
                .foregroundStyle(Brand.muted)
        }
    }

    @ViewBuilder
    private func mountedCard(_ entry: StylusEntry) -> some View {
        let p = entry.profile
        let m = entry.metrics
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Text("ON THE TURNTABLE")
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

        WearRing(percent: m.wearPercent, color: m.state.color)
            .frame(width: 200, height: 200)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)

        VStack(spacing: 12) {
            StylusStatRow(label: "PLAYED", value: Format.hours(m.stylusHoursTotal, fractionDigits: 0))
            StylusStatRow(label: "REMAINING", value: Format.hours(m.remainingHours, fractionDigits: 0))
            StylusStatRow(label: "STATUS", value: m.state.title, valueColor: m.state.color)
        }

        // A board a release behind the inventory replaces its stylus through
        // `/catalog/stylus`, as before the inventory.
        Group {
            if model.inventory != nil {
                StylusPrimaryButton(title: "Change Stylus") { route = .change }
            } else {
                StylusPrimaryButton(title: "Replace Stylus Now") { route = .form(.replace(p)) }
            }
        }
        .padding(.top, 20)
    }

    // MARK: - Other styli

    private func othersSection(_ inventory: StylusInventory) -> some View {
        Section("Other Styli") {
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
        guard model.inventory != nil else { return "Save Stylus" }
        return StylusFormSheet.addTitle(putOn: firstMount)
    }

    private var firstSaveSection: some View {
        Section {
            Button {
                Task {
                    isSaving = true
                    defer { isSaving = false }
                    if let change = model.putOnConfirmation(firstDraft.request, mount: firstMount) {
                        route = .confirm(change)
                    } else if await model.add(model.newStylus(firstDraft.request)) {
                        firstDraft = StylusDraft()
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

    // MARK: - Notification alert

    private var alertSection: some View {
        Section {
            Toggle("Replacement alert", isOn: $stylusAlertEnabled)
            if stylusAlertEnabled {
                Stepper(value: $stylusAlertThresholdLeftPercent, in: 5...50, step: 1) {
                    HStack {
                        Text("Alert when life left is")
                        Spacer()
                        Text("\(stylusAlertThresholdLeftPercent)%")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(Brand.muted)
                    }
                }
            }
        } header: {
            Text("Notification")
        } footer: {
            Text(
                stylusAlertEnabled
                    ? "You will be warned when remaining stylus life reaches this threshold."
                    : "Enable to receive replacement reminders."
            )
            .foregroundStyle(Brand.muted)
        }
    }

    private func replacementAlertSection(leftPercent: Int) -> some View {
        Section {
            Label(
                "Stylus life reached the configured threshold (\(leftPercent)% left).",
                systemImage: "exclamationmark.triangle.fill"
            )
            .foregroundStyle(Brand.warn)
            Text(model.inventory == nil
                 ? "Recommendation: plan replacement now and use \"Replace Stylus Now\" after changing the stylus to reset tracking."
                 : "Recommendation: plan replacement now and use \"Change Stylus\" once the new one is on.")
                .font(.subheadline)
                .foregroundStyle(Brand.muted)
        } header: {
            Text("Replacement Reminder")
        }
    }

    private var currentLifeLeftPercent: Int? {
        guard let wear = model.mounted?.metrics.wearPercent else { return nil }
        return Int(max(0, 100 - wear).rounded())
    }

    private var shouldShowReplacementAlert: Bool {
        guard stylusAlertEnabled, let left = currentLifeLeftPercent else { return false }
        return left <= stylusAlertThresholdLeftPercent
    }

    /// Keys on the mounted stylus's profile id: one reminder per stylus.
    private func evaluateStylusAlert() {
        guard stylusAlertEnabled,
              let profileID = model.mounted?.profile.id,
              let left = currentLifeLeftPercent else { return }

        let profileIDInt = Int(profileID)
        if left <= stylusAlertThresholdLeftPercent {
            guard stylusAlertLastProfileID != profileIDInt else { return }
            stylusAlertLastProfileID = profileIDInt
            Task {
                await Notifier.post(
                    id: "stylus-replacement-\(profileIDInt)",
                    title: "Stylus Replacement Reminder",
                    body: "Only \(left)% stylus life left. Plan replacement soon.",
                    destination: .stylus
                )
            }
        } else if stylusAlertLastProfileID == profileIDInt {
            // Rearm the alert for the same profile if usage moves back above threshold.
            stylusAlertLastProfileID = 0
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

/// Wear gauge: a track circle with the worn fraction drawn clockwise from 12 o'clock.
/// The stylus wear ring: full size on Stylus, compact on the
/// Hi-Fi card.
struct WearRing: View {
    var percent: Double
    var color: Color
    var compact = false

    var body: some View {
        let line: CGFloat = compact ? 8 : 14
        ZStack {
            Circle()
                .stroke(Brand.cardElevated, lineWidth: line)
            Circle()
                .trim(from: 0, to: min(max(percent, 0), 100) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: compact ? 2 : 6) {
                Text(String(format: compact ? "%.0f%%" : "%.1f%%", percent))
                    .font(.system(size: compact ? 20 : 44, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Brand.text)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text("WORN")
                    .font((compact ? Font.caption2 : .caption).weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(Brand.muted)
            }
            .padding(.horizontal, compact ? 8 : 24)
        }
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

/// One figure of a stylus: its label and value in an outlined box.
struct StylusStatRow: View {
    var label: String
    var value: String
    var valueColor: Color = Brand.text

    var body: some View {
        HStack {
            Text(label)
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
    }
}
