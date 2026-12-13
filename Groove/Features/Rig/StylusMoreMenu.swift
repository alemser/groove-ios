import SwiftUI

/// The "⋯" of a stylus: what opens something (History, Edit) apart from what
/// changes it (Mark as worn out, Bring it back, Delete), each change through
/// its confirmation. The same menu on the turntable card and on a stylus's
/// detail screen.
struct StylusMoreMenu: View {
    let entry: StylusEntry
    @Binding var route: StylusRoute?
    /// A board without the inventory: its stylus can only be edited (no
    /// history, no lifecycle).
    var olderBoard = false
    let openHistory: () -> Void

    var body: some View {
        Menu {
            Section {
                if !olderBoard {
                    Button(action: openHistory) {
                        Label {
                            Text("History")
                            Text(entry.periodsLabel)
                        } icon: {
                            Image(systemName: "chevron.right")
                        }
                    }
                }
                Button { route = .form(.edit(entry.profile)) } label: {
                    Label("Edit model and hours", systemImage: "chevron.right")
                }
            }
            if !olderBoard {
                Section {
                    if entry.profile.lifecycle == .retired {
                        Button { route = .confirm(.bringBack(entry)) } label: {
                            Text("Bring it back…")
                            Text("It is put away again, ready to put on.")
                        }
                    } else {
                        Button(role: .destructive) { route = .confirm(.wearOut(entry)) } label: {
                            Text("Mark as worn out…")
                            Text(entry.profile.lifecycle == .mounted
                                 ? "It leaves the turntable and stops counting. You can bring it back later."
                                 : "It leaves the styli you can put on. You can bring it back later.")
                        }
                    }
                    if entry.canDelete {
                        Button(role: .destructive) { route = .confirm(.delete(entry)) } label: {
                            Text("Delete…")
                            Text("It never played a record.")
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(Brand.text)
                .frame(width: 44, height: 44)
                .background(Brand.cardElevated, in: Circle())
        }
        .accessibilityLabel("More for \(entry.profile.displayName)")
    }
}
