import SwiftUI

/// What the stylus form holds while it is filled in: a seeded catalog model or
/// a custom one, and the hours it had already played.
struct StylusDraft {
    enum SourceMode: String, CaseIterable, Identifiable {
        case catalog = "Catalog"
        case custom = "Custom"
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

    init() {}

    /// The form filled in with a stylus's model and its use as registered;
    /// `asNew`: the same model, brand new (a replacement).
    init(profile p: StylusProfile, asNew: Bool = false) {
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
        initialHoursText = !asNew && p.initialUsedHours > 0 ? String(format: "%.1f", p.initialUsedHours) : ""
    }

    var canSave: Bool {
        switch sourceMode {
        case .catalog:
            return selectedCatalogID != nil
        case .custom:
            return !customBrand.trimmed.isEmpty && !customModel.trimmed.isEmpty
                && !customProfile.trimmed.isEmpty && Int(customLifetimeText.trimmed) != nil
        }
    }

    var request: StylusSaveRequest {
        StylusSaveRequest(
            catalogId: sourceMode == .catalog ? selectedCatalogID : nil,
            brand: sourceMode == .custom ? customBrand.trimmed : nil,
            model: sourceMode == .custom ? customModel.trimmed : nil,
            stylusProfile: sourceMode == .custom ? customProfile.trimmed : nil,
            lifetimeHours: sourceMode == .custom ? Int(customLifetimeText.trimmed) : nil,
            initialUsedHours: (!isNew && !initialHoursText.trimmed.isEmpty) ? Double(initialHoursText.trimmed) : nil,
            isNew: isNew
        )
    }
}

/// The stylus model form: which cartridge, and its use before it was
/// registered. One form for the first stylus, adding another and editing one.
struct StylusFormSections: View {
    @Binding var draft: StylusDraft
    let catalog: [StylusCatalogItem]

    var body: some View {
        Section("Stylus") {
            Picker("Source", selection: $draft.sourceMode) {
                ForEach(StylusDraft.SourceMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            if draft.sourceMode == .catalog {
                Picker("Model", selection: $draft.selectedCatalogID) {
                    Text("Select…").tag(Int64?.none)
                    ForEach(catalog) { item in
                        Text(item.displayLabel).tag(Optional(item.id))
                    }
                }
                .pickerStyle(.navigationLink)
            } else {
                TextField("Brand", text: $draft.customBrand).autocorrectionDisabled()
                TextField("Model", text: $draft.customModel).autocorrectionDisabled()
                TextField("Profile (e.g. Elliptical)", text: $draft.customProfile).autocorrectionDisabled()
                HStack {
                    Text("Lifetime hours")
                    Spacer()
                    TextField("800", text: $draft.customLifetimeText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                }
            }
        }

        Section {
            Toggle("Brand new stylus", isOn: $draft.isNew)
            if !draft.isNew {
                HStack {
                    Text("Hours already used")
                    Spacer()
                    TextField("0", text: $draft.initialHoursText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                }
            }
        } header: {
            Text("Usage at Install")
        } footer: {
            Text("If the stylus was previously used, enter the hours already logged before installing it.")
                .foregroundStyle(Brand.muted)
        }
    }
}

/// Whether a new stylus goes on the turntable, on a board with the inventory:
/// the first stylus and every one added after it. Starts on only when nothing
/// is mounted (the caller's initial value).
struct StylusMountToggleSection: View {
    @Binding var mount: Bool
    let hasMounted: Bool

    var body: some View {
        Section {
            Toggle("Put it on the turntable now", isOn: $mount)
        } footer: {
            if hasMounted {
                Text("The stylus on the turntable now is taken off and stored.")
                    .foregroundStyle(Brand.muted)
            }
        }
    }
}

/// Adding a stylus, editing one, or replacing the mounted one, in a sheet
/// over the stylus screen.
struct StylusFormSheet: View {
    enum Target: Identifiable {
        /// `putOn`: the "Put it on the turntable now" toggle starts on.
        case add(putOn: Bool)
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
    let catalog: [StylusCatalogItem]
    /// Whether a new stylus goes on the turntable is asked only when the board
    /// has an inventory to store it in.
    let offersMount: Bool
    /// Whether a stylus is on the turntable now, which a new one put on replaces.
    let hasMounted: Bool
    let save: (StylusSaveRequest, _ mount: Bool) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var draft = StylusDraft()
    @State private var mount = true
    @State private var confirmingReplace = false

    var body: some View {
        StylusSheet(title: title, saveTitle: saveTitle, canSave: draft.canSave, save: {
            // A replacement retires the mounted stylus: Save asks first.
            if case .replace = target {
                confirmingReplace = true
                return false
            }
            return await save(draft.request, mount)
        }) {
            StylusFormSections(draft: $draft, catalog: catalog)
            if case .add = target, offersMount {
                StylusMountToggleSection(mount: $mount, hasMounted: hasMounted)
            }
        }
        .confirmationDialog("Replace Stylus", isPresented: $confirmingReplace, titleVisibility: .visible) {
            Button("Replace Stylus Now", role: .destructive) {
                Task { if await save(draft.request, mount) { dismiss() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current stylus will be archived and the usage counter reset to zero.")
        }
        .onAppear {
            switch target {
            case .add(let putOn): mount = putOn
            case .edit(let p): draft = StylusDraft(profile: p)
            case .replace(let p): draft = StylusDraft(profile: p, asNew: true)
            }
        }
    }

    private var title: String {
        switch target {
        case .add: "Add a stylus"
        case .edit(let p): "Edit \(p.displayName)"
        case .replace: "Replace Stylus"
        }
    }

    /// A new stylus says what Save does: open the put-on confirmation, or add it.
    private var saveTitle: String {
        if case .add = target, offersMount { return Self.addTitle(putOn: mount) }
        return "Save"
    }

    /// The add button of a board with the inventory: opens the put-on
    /// confirmation, or adds the stylus kept off.
    static func addTitle(putOn: Bool) -> String { putOn ? "Put It on the Turntable…" : "Add Stylus" }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespaces) }
}
