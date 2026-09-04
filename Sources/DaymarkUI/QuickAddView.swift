import SwiftUI
import DaymarkKit

/// Always-focused quick-add field, styled as a rounded input that highlights on focus.
/// Return commits a new task to the chosen day, which defaults back to Today after every add.
struct QuickAddView: View {
    @Binding var destinationDate: Date
    let store: TodoStore
    let onChooseDate: () -> Void

    @State private var text = ""

    var body: some View {
        TodoTextInput(
            text: $text,
            placeholder: destinationIsToday ? "Add a task…" : "Add for \(destinationLabel)…",
            systemName: "plus",
            trailingSystemName: "calendar",
            trailingActionActive: !destinationIsToday,
            trailingAccessibilityLabel: "Choose task date (\(destinationLabel))",
            onTrailingAction: onChooseDate,
            onSubmit: commit
        )
        .padding(.horizontal, Theme.hPadding)
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        withAnimation(Theme.pop) { _ = store.add(title: trimmed, to: destinationDate) }
        text = ""
        destinationDate = store.today()
    }

    private var destinationIsToday: Bool {
        store.dayKey(destinationDate) == store.dayKey(store.today())
    }

    private var destinationLabel: String {
        destinationIsToday ? "Today" : store.subtitle(for: destinationDate)
    }
}
