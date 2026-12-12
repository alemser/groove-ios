import SwiftUI

/// The turntable's styli: the one on the turntable and its wear, the others
/// (stored or retired) with their hours, and vinyl heard while none was on.
/// Wear is computed server-side from vinyl play time and the owner's mount
/// periods (groove-catalog `/catalog/styli`, docs/stylus-policy.md there).
/// Before the first stylus is registered, the screen is the add form.
struct StylusView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @State private var model = StylusModel()

    @State private var firstDraft = StylusDraft()
    /// Nothing is registered yet, so nothing is mounted: the first stylus goes on by default.
    @State private var firstMount = true
    @State private var isSaving = false
    @State private var form: StylusFormSheet.Target?
    @State private var whenAsk: StylusWhenAsk?
    @State private var historyID: Int64?
    @State private var deleting: StylusEntry?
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
        .navigationTitle("Stylus Tracking")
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
        .sheet(item: $form) { target in
            StylusFormSheet(
                target: target,
                catalog: model.catalog,
                offersMount: model.inventory != nil,
                hasMounted: model.mounted != nil
            ) { req, mount in
                switch target {
                case .add: await model.register(req, mount: mount)
                case .edit(let p): await model.update(id: p.id, req)
                case .replace: await model.replace(req)
                }
            }
        }
        .sheet(item: $whenAsk) { StylusWhenSheet(ask: $0) }
        .navigationDestination(item: $historyID) { StylusHistoryView(model: model, stylusID: $0) }
        .confirmationDialog(
            "Delete \(deleting?.profile.displayName ?? "stylus")?",
            isPresented: $deleting.isPresent(),
            titleVisibility: .visible,
            presenting: deleting
        ) { entry in
            Button("Delete", role: .destructive) { Task { await model.delete(id: entry.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It never played a record, so no history is lost.")
        }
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
                if let mounted = model.mounted {
                    metricsSection(mounted)
                    mountedActionsSection(mounted)
                    alertSection
                    if shouldShowReplacementAlert, let left = currentLifeLeftPercent {
                        replacementAlertSection(leftPercent: left)
                    }
                } else {
                    noStylusOnSection
                }
                if let inventory = model.inventory {
                    if !inventory.others.isEmpty {
                        othersSection(inventory)
                    }
                    Section {
                        Button("Add Stylus", systemImage: "plus") { form = .add }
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
                    Text("\(Format.hours(gap.vinylHours)) between \(Format.absolute(gap.from)) and \(gap.to == nil ? "now" : Format.absolute(gap.to))")
                        .foregroundStyle(Brand.text)
                    Picker("It was", selection: choice) {
                        ForEach(inventory.styli) { entry in
                            Text(entry.pickerLabel).tag(Optional(entry.id))
                        }
                    }
                    .pickerStyle(.menu)
                    Button("Record It") {
                        guard let id = choice.wrappedValue else { return }
                        Task { await model.record(gap, to: id) }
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

    private func metricsSection(_ entry: StylusEntry) -> some View {
        let p = entry.profile
        let m = entry.metrics
        return Section {
            VStack(alignment: .leading, spacing: 0) {
                Text("ON THE TURNTABLE")
                    .font(.footnote.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(Brand.ok)
                Text(p.displayName)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Brand.text)
                    .padding(.top, 8)
                Text("Rated lifetime · \(p.lifetimeHours.formatted()) h")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Brand.muted)
                    .padding(.top, 4)

                WearRing(percent: m.wearPercent, color: m.state.color)
                    .frame(width: 200, height: 200)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)

                VStack(spacing: 12) {
                    StatRow(label: "PLAYED", value: Format.hours(m.stylusHoursTotal, fractionDigits: 0))
                    StatRow(label: "REMAINING", value: Format.hours(m.remainingHours, fractionDigits: 0))
                    StatRow(label: "STATUS", value: m.state.title, valueColor: m.state.color)
                }

                Text("Counted automatically from recognized vinyl plays while this stylus is on the turntable.")
                    .font(.footnote)
                    .foregroundStyle(Brand.muted)
                    .padding(.top, 20)
            }
            .padding(.vertical, 12)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
        }
    }

    private func mountedActionsSection(_ entry: StylusEntry) -> some View {
        Section {
            Button("Edit", systemImage: "pencil") { form = .edit(entry.profile) }
            if model.inventory != nil {
                Button("History", systemImage: "clock.arrow.circlepath") { historyID = entry.id }
                Button("Take Off", systemImage: "arrow.down.circle") { whenAsk = takeOffAsk(entry) }
                Button("Retire", systemImage: "archivebox", role: .destructive) { whenAsk = retireAsk(entry) }
            }
            Button("Replace Stylus Now", systemImage: "arrow.triangle.2.circlepath", role: .destructive) {
                form = .replace(entry.profile)
            }
        } footer: {
            Text("On the turntable since \(Format.absolute(entry.mountedSince)) · \(entry.profile.stylusProfile)")
                .foregroundStyle(Brand.muted)
        }
    }

    private var noStylusOnSection: some View {
        Section {
            Label("No stylus on the turntable", systemImage: "exclamationmark.circle")
                .foregroundStyle(Brand.warn)
            Text("Records played now count toward no stylus. Put one on below, or add a new one.")
                .font(.subheadline)
                .foregroundStyle(Brand.muted)
        }
    }

    // MARK: - Other styli

    private func othersSection(_ inventory: StylusInventory) -> some View {
        Section("Other Styli") {
            ForEach(inventory.others) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(entry.profile.displayName)
                            .font(.headline)
                            .foregroundStyle(Brand.text)
                        Spacer()
                        Badge(text: entry.profile.lifecycle.title, color: entry.profile.lifecycle.color)
                    }
                    Text(entry.profile.stylusProfile)
                        .font(.caption)
                        .foregroundStyle(Brand.muted)
                    Text(entry.usageLine)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Brand.muted)
                    HStack(spacing: 16) {
                        if entry.profile.lifecycle == .retired {
                            Button("Restore") { Task { await model.act(id: entry.id, .unretire) } }
                        } else {
                            Button(model.mounted == nil ? "Put on the Turntable" : "Swap onto the Turntable") {
                                whenAsk = mountAsk(entry)
                            }
                        }
                        Spacer()
                        Menu {
                            Button("History", systemImage: "clock.arrow.circlepath") { historyID = entry.id }
                            Button("Edit", systemImage: "pencil") { form = .edit(entry.profile) }
                            if entry.profile.lifecycle != .retired {
                                Button("Retire", systemImage: "archivebox", role: .destructive) { whenAsk = retireAsk(entry) }
                            }
                            if entry.canDelete {
                                Button("Delete", systemImage: "trash", role: .destructive) { deleting = entry }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .accessibilityLabel("More for \(entry.profile.displayName)")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .padding(.top, 4)
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Asks

    private func mountAsk(_ entry: StylusEntry) -> StylusWhenAsk {
        let name = entry.profile.displayName
        guard let current = model.mounted else {
            return StylusWhenAsk(title: "Put On", confirm: "Put \(name) on") { at in
                await model.act(id: entry.id, .mount, at: at)
            }
        }
        return StylusWhenAsk(
            title: "Swap",
            confirm: "Swap \(current.profile.displayName) for \(name)",
            message: "\(current.profile.displayName) is taken off and stored at the same moment."
        ) { at in
            await model.act(id: entry.id, .mount, at: at)
        }
    }

    private func takeOffAsk(_ entry: StylusEntry) -> StylusWhenAsk {
        StylusWhenAsk(
            title: "Take Off",
            confirm: "Take \(entry.profile.displayName) off and store it",
            message: "It keeps its hours. Records played while no stylus is on count toward no stylus."
        ) { at in
            await model.act(id: entry.id, .unmount, at: at)
        }
    }

    private func retireAsk(_ entry: StylusEntry) -> StylusWhenAsk {
        StylusWhenAsk(
            title: "Retire",
            confirm: "Retire \(entry.profile.displayName) (worn out)",
            message: "A retired stylus can be restored later.",
            destructive: true
        ) { at in
            await model.act(id: entry.id, .retire, at: at)
        }
    }

    // MARK: - First stylus

    private var firstSaveSection: some View {
        Section {
            Button {
                Task {
                    isSaving = true
                    defer { isSaving = false }
                    if await model.register(firstDraft.request, mount: firstMount) { firstDraft = StylusDraft() }
                }
            } label: {
                HStack {
                    Spacer()
                    if isSaving { ProgressView().tint(Brand.accent).padding(.trailing, 6) }
                    Text(isSaving ? "Saving…" : "Save Stylus").fontWeight(.semibold)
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
            Text("Recommendation: plan replacement now and use \"Replace Stylus Now\" after changing the stylus to reset tracking.")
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

/// Wear gauge: a track circle with the worn fraction drawn clockwise from 12 o'clock.
/// The stylus wear ring: full size on Stylus Tracking, compact on the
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

private struct StatRow: View {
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
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Brand.text.opacity(0.85), lineWidth: 1.5)
        )
    }
}
