import SwiftUI
import DaymarkKit

struct ArchiveView: View {
    let store: TodoStore
    let onBack: () -> Void

    @State private var query = ""
    @State private var deleteCandidate: TodoItem?
    @State private var deleteAllPresented = false

    var body: some View {
        let archivedItems = store.archivedItems()
        let visibleItems = store.searchArchive(query)

        ZStack {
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
                        placeholder: "Search archive",
                        systemName: "magnifyingglass",
                        showsClearButton: true
                    )

                    PersistenceWarning(message: store.persistenceError)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)

                Divider().opacity(0.4)

                if !archivedItems.isEmpty {
                    HStack {
                        Spacer()
                        Button("Delete all") {
                            deleteAllPresented = true
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.accent)
                        .help("Permanently delete all archived tasks")
                    }
                    .padding(.horizontal, Theme.hPadding)
                    .padding(.top, 7)
                    .padding(.bottom, 1)
                }

                if archivedItems.isEmpty {
                    archivePlaceholder(
                        systemName: "archivebox",
                        title: "Archive is empty",
                        subtitle: "Archived tasks will appear here."
                    )
                } else if visibleItems.isEmpty {
                    archivePlaceholder(
                        systemName: "magnifyingglass",
                        title: "No matching archived tasks",
                        subtitle: "Try a different search."
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(visibleItems) { item in
                                archiveRow(item)
                            }
                        }
                        .padding(Theme.hPadding)
                    }
                    .scrollIndicators(.never)
                }
            }
            .allowsHitTesting(!isConfirmingDeletion)
            .accessibilityHidden(isConfirmingDeletion)

            if let deleteCandidate {
                deletionConfirmation(
                    title: "Delete Permanently?",
                    message: "This task will be removed from Daymark and cannot be restored.",
                    confirmTitle: "Delete Permanently",
                    onCancel: { self.deleteCandidate = nil },
                    onConfirm: { confirmDeletion(of: deleteCandidate.id) }
                )
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(1)
            } else if deleteAllPresented {
                deletionConfirmation(
                    title: "Delete All Archived Tasks?",
                    message: deleteAllMessage(count: archivedItems.count),
                    confirmTitle: "Delete All",
                    onCancel: { deleteAllPresented = false },
                    onConfirm: confirmDeleteAll
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .zIndex(1)
            }
        }
        .animation(.easeOut(duration: 0.14), value: deleteCandidate?.id)
        .animation(.easeOut(duration: 0.14), value: deleteAllPresented)
        .onAppear {
            #if DEBUG
            let scenario = ProcessInfo.processInfo.environment["DAYMARK_SCENARIO"]
            if scenario == "archive-confirmation" {
                deleteCandidate = store.archivedItems().first
            } else if scenario == "archive-delete-all-confirmation" {
                deleteAllPresented = !store.archivedItems().isEmpty
            } else if scenario == "archive-search-results" {
                query = "open"
            }
            #endif
        }
        .onDisappear {
            deleteCandidate = nil
            deleteAllPresented = false
        }
    }

    private func archiveRow(_ item: TodoItem) -> some View {
        HStack(spacing: 9) {
            Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(item.isCompleted ? Theme.accent : .secondary)
                .accessibilityLabel(item.isCompleted ? "Completed" : "Not completed")

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 13))
                    .strikethrough(item.isCompleted, color: .secondary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(originalDay(item))
                    if let archivedAt = item.archivedAt {
                        Text("Archived \(store.archivedSubtitle(for: archivedAt))")
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button("Restore") { store.unarchive(item.id) }
                .buttonStyle(.borderless)
                .help("Restore to its original day")

            Button {
                deleteCandidate = item
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
            .help("Delete Permanently")
            .accessibilityLabel("Delete Permanently")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Theme.rowCorner).fill(Theme.fieldFill))
    }

    private var isConfirmingDeletion: Bool {
        deleteCandidate != nil || deleteAllPresented
    }

    private func deletionConfirmation(
        title: String,
        message: String,
        confirmTitle: String,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void
    ) -> some View {
        ZStack {
            Color.black.opacity(0.18)
                .contentShape(Rectangle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))

                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Spacer()

                    Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)

                    Button(confirmTitle, role: .destructive, action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            }
            .padding(18)
            .frame(width: 286)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(.white.opacity(0.16))
            }
            .shadow(color: .black.opacity(0.24), radius: 18, y: 8)
            .accessibilityElement(children: .contain)
        }
        .onExitCommand(perform: onCancel)
    }

    private func confirmDeletion(of id: UUID) {
        deleteCandidate = nil
        store.deletePermanently(id)
    }

    private func confirmDeleteAll() {
        deleteAllPresented = false
        store.deleteAllArchived()
    }

    private func deleteAllMessage(count: Int) -> String {
        let noun = count == 1 ? "task" : "tasks"
        return "All \(count) archived \(noun) will be removed from Daymark and cannot be restored."
    }

    private func archivePlaceholder(systemName: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemName)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func originalDay(_ item: TodoItem) -> String {
        guard let date = store.date(for: item.day) else { return "Unknown day" }
        return store.subtitle(for: date)
    }
}
