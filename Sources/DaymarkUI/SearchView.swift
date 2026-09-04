import SwiftUI
import DaymarkKit

struct SearchView: View {
    let store: TodoStore
    let initialQuery: String
    let onBack: () -> Void
    let onSelect: (TodoItem) -> Void

    @State private var query: String

    init(
        store: TodoStore,
        initialQuery: String = "",
        onBack: @escaping () -> Void,
        onSelect: @escaping (TodoItem) -> Void
    ) {
        self.store = store
        self.initialQuery = initialQuery
        self.onBack = onBack
        self.onSelect = onSelect
        _query = State(initialValue: initialQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                IconHoverButton(
                    systemName: "chevron.left",
                    accessibilityLabel: "Back to tasks",
                    action: onBack
                )
                    .help("Back to tasks")

                TodoTextInput(
                    text: $query,
                    placeholder: "Search tasks",
                    systemName: "magnifyingglass",
                    showsClearButton: true
                )

                PersistenceWarning(message: store.persistenceError)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)

            Divider().opacity(0.4)

            results
        }
    }

    @ViewBuilder
    private var results: some View {
        let matches = store.search(query)
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            searchPlaceholder("Search all active tasks")
        } else if matches.isEmpty {
            searchPlaceholder("No matching tasks")
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(matches) { item in
                        Button { onSelect(item) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(item.isCompleted ? Theme.accent : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    Text(daySubtitle(item))
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(RoundedRectangle(cornerRadius: Theme.rowCorner).fill(Theme.fieldFill))
                    }
                }
                .padding(Theme.hPadding)
            }
            .scrollIndicators(.never)
        }
    }

    private func searchPlaceholder(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func daySubtitle(_ item: TodoItem) -> String {
        guard let date = store.date(for: item.day) else { return "Unknown day" }
        return store.subtitle(for: date)
    }
}
