import SwiftUI

extension View {
    /// The release check refused a tracklist (`message` says why). "Edit First"
    /// opens a copy to fix; `forceLabel` ("Add Anyway", "Confirm Anyway")
    /// offers to go ahead regardless, and is nil when the refusal can't be
    /// forced (a missing duration), leaving the edit as the way forward.
    func tracklistRefusalDialog<Item>(
        _ item: Binding<Item?>,
        message: @escaping (Item) -> String,
        forceLabel: @escaping (Item) -> String?,
        onEditFirst: @escaping (Item) -> Void,
        onForce: @escaping (Item) -> Void
    ) -> some View {
        let title = item.wrappedValue.flatMap(forceLabel).map { "\($0)?" } ?? "Fix the tracklist first"
        return confirmationDialog(
            title,
            isPresented: Binding(
                get: { item.wrappedValue != nil },
                set: { if !$0 { item.wrappedValue = nil } }
            ),
            titleVisibility: .visible,
            presenting: item.wrappedValue
        ) { pending in
            if let label = forceLabel(pending) {
                Button(label) { onForce(pending) }
            }
            Button("Edit First") { onEditFirst(pending) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(message(pending))
        }
    }
}
