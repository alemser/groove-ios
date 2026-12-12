import SwiftUI

/// A stylus not on the turntable: its state, hours and history, and one
/// primary button (put it on, or bring a worn-out one back), which asks first.
struct StylusDetailView: View {
    let model: StylusModel
    let stylusID: Int64

    @Environment(\.dismiss) private var dismiss
    @State private var route: StylusRoute?
    @State private var showHistory = false

    var body: some View {
        Group {
            if let entry = model.inventory?.entry(stylusID), entry.profile.lifecycle != .mounted {
                content(entry)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            StylusMoreMenu(entry: entry, route: $route) { showHistory = true }
                        }
                    }
            } else {
                // Deleted, or put on the turntable (the main screen's card
                // shows it): nothing left to show here.
                Color.clear.onAppear { dismiss() }
            }
        }
        .grooveScreenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showHistory) { StylusHistoryView(model: model, stylusID: stylusID) }
        .stylusSheets($route, model: model)
    }

    private func content(_ entry: StylusEntry) -> some View {
        let p = entry.profile
        let m = entry.metrics
        return Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Badge(text: p.lifecycle.title, color: p.lifecycle.color)
                    Text(p.displayName)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Brand.text)
                    Text("\(p.stylusProfile) · rated \(p.lifetimeHours.formatted()) h")
                        .font(.subheadline)
                        .foregroundStyle(Brand.muted)
                    VStack(spacing: 12) {
                        StylusStatRow(label: "PLAYED", value: Format.hours(m.stylusHoursTotal, fractionDigits: 0))
                        StylusStatRow(label: "REMAINING", value: Format.hours(m.remainingHours, fractionDigits: 0))
                        StylusStatRow(
                            label: "LAST ON THE TURNTABLE",
                            value: entry.lastOffAt.map { "until \(Format.day($0))" } ?? "Never"
                        )
                    }
                    .padding(.top, 12)
                }
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }

            Section {
                StylusOpenRow(title: "History", value: entry.periodsLabel) { showHistory = true }
            }

            Section {
                StylusPrimaryButton(title: p.lifecycle == .retired ? "Bring It Back" : "Put on the Turntable…") {
                    route = .confirm(p.lifecycle == .retired
                        ? .bringBack(entry)
                        : .putOn(.existing(entry), replacing: model.mounted))
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .scrollContentBackground(.hidden)
    }
}
