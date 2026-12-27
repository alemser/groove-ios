import SwiftUI

/// What the stylus form holds while it is filled in: a seeded catalog model or
/// a custom one, and the hours it had already played.
struct StylusDraft {
    enum SourceMode: String, CaseIterable, Identifiable {
        case catalog = "Pick the model"
        case custom = "Type it in"
        var id: String { rawValue }
    }

    var sourceMode: SourceMode = .catalog
    var selectedCatalogID: Int64?
    var customBrand = ""
    var customModel = ""
    var customProfile = ""
    var customLifetimeText = ""
    var isNew = true
    var initialHoursText = ""
    /// The screen's (`\.locale`): hours are typed, shown and read back with its decimal mark.
    var locale: Locale

    init(locale: Locale) {
        self.locale = locale
    }

    /// The form filled in with a stylus's model and its use as registered;
    /// `asNew`: the same model, brand new (a replacement).
    init(profile p: StylusProfile, asNew: Bool = false, locale: Locale) {
        self.locale = locale
        if !p.isCustom, let cid = p.catalogId {
            sourceMode = .catalog
            selectedCatalogID = cid
        } else {
            sourceMode = .custom
            customBrand = p.brand
            customModel = p.model
            customProfile = p.stylusProfile
            customLifetimeText = String(p.lifetimeHours)
        }
        isNew = asNew || p.initialUsedHours <= 0
        // Two decimals at most, as groove-android ("0.##"): a stylus saved
        // elsewhere with 12.55 h goes back unchanged when only its model is edited.
        initialHoursText = !asNew && p.initialUsedHours > 0
            ? p.initialUsedHours.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(locale))
            : ""
    }

    /// A number as a person types it: digits (in any script) and at most one
    /// decimal mark, the locale's or a point. No sign, exponent, hex, "inf"
    /// or "nan", which a parser would take and the board can't. Nil otherwise.
    private func plainNumber(_ raw: String) -> Double? {
        let marks: Set<Character> = Set(["."] + Array(locale.decimalSeparator ?? "."))
        var ascii = ""
        for c in raw.trimmed {
            if let digit = c.wholeNumberValue, c.isNumber, c.unicodeScalars.count == 1 {
                ascii += String(digit)
            } else if marks.contains(c), !ascii.contains(".") {
                ascii += "."
            } else {
                return nil
            }
        }
        return Double(ascii)
    }

    /// The hours already played as typed ("12,5" and "12.5" on a pt-BR
    /// phone). Nil when it can't be read.
    var initialHours: Double? { plainNumber(initialHoursText) }

    /// What is wrong with the hours already played, said under the field;
    /// nil when they can be saved (or the stylus is brand new).
    var hoursProblem: String? {
        guard !isNew else { return nil }
        if initialHoursText.trimmed.isEmpty { return "Type the hours it has already played" }
        guard initialHours != nil else { return "Type the hours as a number, e.g. 12.5" }
        return nil
    }

    /// The typed-in rated lifetime, when it is a whole number above 0.
    private var lifetimeHours: Int? {
        // Chosen bound: a billion hours is past any stylus, and keeps Int() from trapping.
        guard let hours = plainNumber(customLifetimeText), hours > 0, hours == hours.rounded(), hours < 1e9
        else { return nil }
        return Int(hours)
    }

    /// A typed-in rated lifetime that can't be saved, said under the field.
    var lifetimeProblem: String? {
        guard sourceMode == .custom, !customLifetimeText.trimmed.isEmpty, lifetimeHours == nil else { return nil }
        return "Lifetime hours must be more than 0"
    }

    var canSave: Bool {
        guard hoursProblem == nil else { return false }
        switch sourceMode {
        case .catalog:
            return selectedCatalogID != nil
        case .custom:
            return !customBrand.trimmed.isEmpty && !customModel.trimmed.isEmpty
                && !customProfile.trimmed.isEmpty && lifetimeHours != nil
        }
    }

    var request: StylusSaveRequest {
        StylusSaveRequest(
            catalogId: sourceMode == .catalog ? selectedCatalogID : nil,
            brand: sourceMode == .custom ? customBrand.trimmed : nil,
            model: sourceMode == .custom ? customModel.trimmed : nil,
            stylusProfile: sourceMode == .custom ? customProfile.trimmed : nil,
            lifetimeHours: sourceMode == .custom ? lifetimeHours : nil,
            initialUsedHours: isNew ? nil : initialHours,
            isNew: isNew
        )
    }
}

/// The stylus model form: which stylus, and its use before it was
/// registered. One form for the first stylus, adding another and editing one.
struct StylusFormSections: View {
    @Binding var draft: StylusDraft
    let catalog: [StylusCatalogItem]
    /// The model list didn't load: the form starts on "Type it in".
    let catalogFailed: Bool

    var body: some View {
        Section("Stylus") {
            Picker("Source", selection: $draft.sourceMode) {
                ForEach(StylusDraft.SourceMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            if draft.sourceMode == .catalog {
                if catalogFailed {
                    Text("Couldn't load the model list")
                        .font(.subheadline)
                        .foregroundStyle(Brand.warn)
                }
                Picker("Model", selection: $draft.selectedCatalogID) {
                    Text("Select…").tag(Int64?.none)
                    ForEach(catalog.byBrand, id: \.brand) { group in
                        Section(group.brand) {
                            ForEach(group.items) { item in
                                Text(item.pickerLabel).tag(Optional(item.id))
                            }
                        }
                    }
                }
                .pickerStyle(.navigationLink)
            } else {
                StylusTextField(label: "Brand", example: "e.g. Ortofon", text: $draft.customBrand)
                StylusTextField(label: "Model", example: "e.g. 2M Blue", text: $draft.customModel)
                StylusTextField(label: "Stylus profile", example: "e.g. Nude Elliptical", text: $draft.customProfile)
                StylusTextField(label: "Lifetime hours", example: "e.g. 800", text: $draft.customLifetimeText,
                                keyboard: .numberPad, problem: draft.lifetimeProblem)
            }
        }
        .onAppear(perform: startOnTypeItIn)
        .onChange(of: catalogFailed) { _, _ in startOnTypeItIn() }

        Section {
            Toggle("Brand new stylus (zero used hours)", isOn: $draft.isNew)
            if !draft.isNew {
                StylusTextField(label: "Hours it has already played", example: "e.g. 50", text: $draft.initialHoursText,
                                keyboard: .decimalPad, problem: draft.hoursProblem)
            }
        } header: {
            Text("Hours at install")
        } footer: {
            Text("If the stylus was previously used, enter the hours already logged before installing it.")
                .foregroundStyle(Brand.muted)
        }
    }

    /// With no model list, a new stylus can only be typed in. A stylus being
    /// edited keeps the model it was picked from.
    private func startOnTypeItIn() {
        if catalogFailed, draft.sourceMode == .catalog, draft.selectedCatalogID == nil {
            draft.sourceMode = .custom
        }
    }
}

/// A form field with its label shown beside it (not a placeholder only), an
/// example in the field, and what is wrong with the value under it.
private struct StylusTextField: View {
    let label: String
    let example: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var problem: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(label) {
                TextField(label, text: $text, prompt: Text(example))
                    .keyboardType(keyboard)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
            }
            if let problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(Brand.warn)
            }
        }
    }
}

/// Whether a new stylus goes on the turntable, on a board with the inventory:
/// the first stylus and every one added after it. Starts on only when nothing
/// is mounted (the caller's initial value).
struct StylusMountToggleSection: View {
    @Binding var mount: Bool
    let turntables: StylusTurntables
    /// The one it goes on, asked when the hi-fi has turntables.
    @Binding var turntable: String?

    /// Whether a stylus is on that turntable now: the label then says it is stored.
    private var hasMounted: Bool { turntables.unplaced != nil || turntables.stylus(on: turntable) != nil }

    var body: some View {
        Section {
            Toggle(hasMounted ? "Put it on the turntable now (the stylus there now is stored)" : "Put it on the turntable now",
                   isOn: $mount)
            if mount, !turntables.all.isEmpty {
                StylusTurntablePicker(turntables: turntables, selection: $turntable)
            }
        } footer: {
            if mount, !turntables.all.isEmpty {
                Text(StylusPlaceSheet.notListed).foregroundStyle(Brand.muted)
            }
        }
        // The first with no stylus on, until the owner picks one.
        .onAppear { turntable = turntable ?? turntables.startId }
    }
}

/// What the form's save did: written, failed (told by `MessageCenter`, the
/// sheet stays), or the stylus goes on the turntable once this is confirmed.
enum StylusFormOutcome {
    case saved, failed
    case putOn(StylusCandidate)
}

/// Adding a stylus, editing one, or replacing the mounted one, in a sheet
/// over the stylus screen. A stylus put on is confirmed in a sheet over the
/// form: cancelling it comes back to the form as it was filled in.
struct StylusFormSheet: View {
    enum Target: Identifiable {
        /// `putOn`: the "Put it on the turntable now" toggle starts on;
        /// `turntable`: the one it starts at.
        case add(putOn: Bool, turntable: String? = nil)
        case edit(StylusProfile)
        /// On a board without the inventory: the mounted stylus retired and a
        /// new one mounted now. The form starts at its model, brand new, and
        /// any model can be picked.
        case replace(StylusProfile)

        var id: Int64 {
            switch self {
            case .add: 0
            case .edit(let p): p.id
            case .replace(let p): -p.id
            }
        }
    }

    let target: Target
    let model: StylusModel
    let save: (StylusSaveRequest, _ mount: Bool) async -> StylusFormOutcome

    /// Whether a new stylus goes on the turntable is asked only when the board
    /// has an inventory to store it in.
    private var offersMount: Bool { model.inventory != nil }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    /// Filled in from `target`, with the screen's locale, when the sheet appears.
    @State private var draft = StylusDraft(locale: .autoupdatingCurrent)
    @State private var mount = true
    @State private var turntable: String?
    @State private var confirmingReplace = false
    @State private var isReplacing = false
    @State private var puttingOn: StylusCandidate?
    @State private var confirmed = false

    var body: some View {
        StylusSheet(title: title, saveTitle: saveTitle, canSave: draft.canSave, save: {
            // A replacement retires the mounted stylus: Save asks first.
            if case .replace = target {
                confirmingReplace = true
                return false
            }
            switch await save(draft.request, mount) {
            case .saved: return true
            case .failed: return false
            case .putOn(let candidate):
                puttingOn = candidate
                return false
            }
        }) {
            StylusFormSections(draft: $draft, catalog: model.catalog, catalogFailed: model.catalogFailed)
            if case .add = target, offersMount {
                StylusMountToggleSection(mount: $mount, turntables: model.turntables, turntable: $turntable)
            }
        }
        .confirmationDialog("Replace stylus", isPresented: $confirmingReplace, titleVisibility: .visible) {
            Button(Self.replaceNow, role: .destructive) {
                guard !isReplacing else { return }
                isReplacing = true
                Task {
                    defer { isReplacing = false }
                    if case .saved = await save(draft.request, mount) { dismiss() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current stylus will be retired and the new one put on the turntable, its usage counted from zero.")
        }
        .sheet(isPresented: $puttingOn.isPresent(), onDismiss: { if confirmed { dismiss() } }) {
            if let puttingOn {
                StylusPutOnSheet(model: model, candidate: puttingOn, turntable: turntable) { confirmed = true }
            }
        }
        .onAppear {
            switch target {
            case .add(let putOn, let on):
                mount = putOn
                turntable = on ?? turntable
                draft = StylusDraft(locale: locale)
            case .edit(let p): draft = StylusDraft(profile: p, locale: locale)
            case .replace(let p): draft = StylusDraft(profile: p, asNew: true, locale: locale)
            }
        }
    }

    private var title: String {
        switch target {
        case .add: "Add a stylus"
        case .edit(let p): "Edit \(p.displayName)"
        case .replace: "Replace stylus"
        }
    }

    /// Save says what it does: open the put-on confirmation, add the stylus,
    /// or open the replacement's confirmation.
    private var saveTitle: String {
        switch target {
        case .add where offersMount: return Self.addTitle(putOn: mount)
        case .replace: return "\(Self.replaceNow)…"
        default: return "Save"
        }
    }

    /// The button that retires the mounted stylus, and its confirmation's. Same in groove-android.
    static let replaceNow = "Replace stylus now"

    /// The add button of a board with the inventory: opens the put-on
    /// confirmation, or adds the stylus kept off.
    static func addTitle(putOn: Bool) -> String { putOn ? "Put it on the turntable…" : "Add stylus" }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespaces) }
}
