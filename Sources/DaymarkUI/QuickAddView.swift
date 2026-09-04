import SwiftUI
import DaymarkKit

/// Always-focused quick-add field, styled as a rounded input that highlights on focus.
/// Return commits to an explicit calendar date or, by default, the day open in the main panel.
struct QuickAddView: View {
    @Binding var destinationDate: Date?
    let defaultDate: Date
    let store: TodoStore
    let focusRequest: UUID
    let onChooseDate: () -> Void

    @State private var text = ""

    var body: some View {
        TodoTextInput(
            text: $text,
            placeholder: destinationIsToday ? "Add a task…" : "Add for \(destinationLabel)…",
            systemName: "plus",
            trailingSystemName: "calendar",
            trailingActionActive: destinationDate != nil,
            trailingAccessibilityLabel: "Choose task date (\(destinationLabel))",
            onTrailingAction: onChooseDate,
            focusRequest: focusRequest,
            onSubmit: commit
        )
        .padding(.horizontal, Theme.hPadding)
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        withAnimation(Theme.pop) { _ = store.add(title: trimmed, to: effectiveDestinationDate) }
        text = ""
        destinationDate = nil
    }

    private var destinationIsToday: Bool {
        store.dayKey(effectiveDestinationDate) == store.dayKey(store.today())
    }

    private var destinationLabel: String {
        destinationIsToday ? "Today" : store.subtitle(for: effectiveDestinationDate)
    }

    private var effectiveDestinationDate: Date {
        destinationDate ?? defaultDate
    }
}
