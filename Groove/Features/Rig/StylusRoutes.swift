import SwiftUI

/// The sheets the stylus screens open: the Change stylus sheet for a
/// turntable (nil: the one in use), the stylus form, putting a stylus on,
/// naming the turntable one is on, and a confirmation. One at a time; a sheet that leads to another
/// swaps itself for it, except the form, which keeps its put-on
/// confirmation over itself (`StylusFormSheet`).
enum StylusRoute: Identifiable {
    case change(turntable: String?)
    case putOn(StylusCandidate, turntable: String?)
    case place(StylusEntry)
    case form(StylusFormSheet.Target)
    case confirm(StylusChange)

    var id: String {
        switch self {
        case .change(let turntable): "change-\(turntable ?? "")"
        case .putOn(let candidate, let turntable): "put-on-\(candidate.sentenceName)-\(turntable ?? "")"
        case .place(let entry): "place-\(entry.id)"
        case .form(let target): "form-\(target.id)"
        case .confirm(let change): "confirm-\(change.id)"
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
        case .change(let turntable):
            if let unplaced = model.turntables.unplaced {
                StylusPlaceSheet(model: model, entry: unplaced, closes: false)
            } else {
                StylusChangeSheet(model: model, turntable: turntable ?? model.turntables.defaultId, go: go)
            }
        case .putOn(let candidate, let turntable):
            StylusPutOnSheet(model: model, candidate: candidate, turntable: turntable)
        case .place(let entry):
            StylusPlaceSheet(model: model, entry: entry)
        case .form(let target):
            StylusFormSheet(
                target: target,
                model: model,
                save: { req, mount in
                    let written: Bool
                    switch target {
                    case .add:
                        if let candidate = model.toPutOn(req, mount: mount) { return .putOn(candidate) }
                        written = await model.add(model.newStylus(req))
                    case .edit(let p): written = await model.update(id: p.id, req)
                    case .replace: written = await model.replace(req)
                    }
                    return written ? .saved : .failed
                }
            )
        case .confirm(let change):
            StylusConfirmSheet(change: change) { change, at in await model.perform(change, at: at) }
        }
    }
}

/// Change stylus: what the owner did at the turntable. Every choice opens
/// its confirmation (or the form for a new stylus); nothing changes here.
private struct StylusChangeSheet: View {
    let model: StylusModel
    let turntable: String?
    let go: (StylusRoute) -> Void

    var body: some View {
        let tables = model.turntables
        let place = tables.place(turntable)
        let mounted = tables.stylus(on: turntable)
        // Stored ones, and those on another turntable.
        let others = (model.inventory?.others.filter { $0.profile.lifecycle == .stored } ?? [])
            + (turntable == nil ? [] : model.inventory?.allMounted.filter { $0.id != mounted?.id } ?? [])
        StylusSheet(title: "Change stylus") {
            Section {
                Text((mounted.map { "The \($0.profile.sentenceName) is on \(place.words)." } ?? "No stylus is on \(place.words).")
                     + " Pick what you did. Nothing changes until you confirm.")
                    .font(.subheadline)
                    .foregroundStyle(Brand.muted)
            }
            if !others.isEmpty {
                Section("Put on one of your styli") {
                    ForEach(others) { entry in
                        let state = entry.profile.lifecycle == .mounted ? tables.heading(entry.turntableId) : entry.profile.lifecycle.title
                        StylusOpenRow(title: entry.profile.displayName, subtitle: "\(state) · \(entry.hoursLabel)") {
                            go(.putOn(.existing(entry), turntable: turntable))
                        }
                    }
                }
            }
            Section("Or") {
                StylusOpenRow(title: "A new stylus") { go(.form(.add(putOn: true, turntable: turntable))) }
                if let mounted {
                    StylusOpenRow(title: "Take it off, put nothing on") { go(.confirm(.takeOff(mounted, from: place))) }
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
