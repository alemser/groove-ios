import SwiftUI

/// The sheets the stylus screens open: the Change stylus sheet, the stylus
/// form, and a confirmation. One at a time; a sheet that leads to another
/// swaps itself for it, except the form, which keeps its put-on
/// confirmation over itself (`StylusFormSheet`).
enum StylusRoute: Identifiable {
    case change
    case form(StylusFormSheet.Target)
    case confirm(StylusChange)

    var id: String {
        switch self {
        case .change: "change"
        case .form(let target): "form-\(target.id)"
        case .confirm(let change): "confirm-\(change.confirmation.title)"
        }
    }
}

extension View {
    /// Presents `route` over a stylus screen, its writes going through `model`.
    func stylusSheets(_ route: Binding<StylusRoute?>, model: StylusModel) -> some View {
        sheet(item: route) { shown in
            StylusRouteSheet(route: shown, model: model) { route.wrappedValue = $0 }
        }
    }
}

private struct StylusRouteSheet: View {
    let route: StylusRoute
    let model: StylusModel
    let go: (StylusRoute) -> Void

    var body: some View {
        switch route {
        case .change:
            StylusChangeSheet(model: model, go: go)
        case .form(let target):
            StylusFormSheet(
                target: target,
                catalog: model.catalog,
                catalogFailed: model.catalogFailed,
                offersMount: model.inventory != nil,
                hasMounted: model.mounted != nil,
                save: { req, mount in
                    let written: Bool
                    switch target {
                    case .add:
                        if let change = model.putOnConfirmation(req, mount: mount) { return .confirm(change) }
                        written = await model.add(model.newStylus(req))
                    case .edit(let p): written = await model.update(id: p.id, req)
                    case .replace: written = await model.replace(req)
                    }
                    return written ? .saved : .failed
                },
                perform: { change, at in await model.perform(change, at: at) }
            )
        case .confirm(let change):
            StylusConfirmSheet(change: change) { at in await model.perform(change, at: at) }
        }
    }
}

/// Change stylus: what the owner did at the turntable. Every choice opens
/// its confirmation (or the form for a new stylus); nothing changes here.
private struct StylusChangeSheet: View {
    let model: StylusModel
    let go: (StylusRoute) -> Void

    var body: some View {
        let mounted = model.mounted
        let stored = model.inventory?.others.filter { $0.profile.lifecycle == .stored } ?? []
        StylusSheet(title: "Change stylus") {
            Section {
                Text(mounted.map { "The \($0.profile.sentenceName) is on the turntable. Pick what you did. Nothing changes until you confirm." }
                     ?? "No stylus is on the turntable. Pick what you did. Nothing changes until you confirm.")
                    .font(.subheadline)
                    .foregroundStyle(Brand.muted)
            }
            if !stored.isEmpty {
                Section("Put on one of your styli") {
                    ForEach(stored) { entry in
                        StylusOpenRow(title: entry.profile.displayName, subtitle: "\(entry.profile.lifecycle.title) · \(entry.hoursLabel)") {
                            go(.confirm(.putOn(.existing(entry), replacing: mounted)))
                        }
                    }
                }
            }
            Section("Or") {
                StylusOpenRow(title: "A new stylus") { go(.form(.add(putOn: true))) }
                if let mounted {
                    StylusOpenRow(title: "Take it off, put nothing on") { go(.confirm(.takeOff(mounted))) }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A row that only opens something: its title, a caption, and "›".
struct StylusOpenRow: View {
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Brand.text)
                    if let subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(Brand.muted)
                    }
                }
                Spacer()
                if let value {
                    Text(value).font(.subheadline).foregroundStyle(Brand.muted)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Brand.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
