import SwiftUI
import AppKit
import DaymarkKit

/// A single todo row: a drag handle for reordering, an animated completion toggle, an
/// inline-editable title, and an actions menu overlaid at the trailing edge.
struct TodoRowView: View {
    let item: TodoItem
    let store: TodoStore
    var isDragging: Bool = false
    var onDragChanged: (CGFloat) -> Void = { _ in }
    var onDragEnded: (CGFloat) -> Void = { _ in }
    var onMoveToDate: (TodoItem) -> Void = { _ in }
    var onShowDetails: (TodoItem) -> Void = { _ in }

    @State private var title: String
    @State private var hovering = false
    @State private var editing = false

    private var showsActions: Bool {
        #if DEBUG
        hovering || ProcessInfo.processInfo.environment["DAYMARK_SCENARIO"] == "task-row-hover"
        #else
        hovering
        #endif
    }

    init(
        item: TodoItem,
        store: TodoStore,
        isDragging: Bool = false,
        onDragChanged: @escaping (CGFloat) -> Void = { _ in },
        onDragEnded: @escaping (CGFloat) -> Void = { _ in },
        onMoveToDate: @escaping (TodoItem) -> Void = { _ in },
        onShowDetails: @escaping (TodoItem) -> Void = { _ in }
    ) {
        self.item = item
        self.store = store
        self.isDragging = isDragging
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
        self.onMoveToDate = onMoveToDate
        self.onShowDetails = onShowDetails
        _title = State(initialValue: item.title)
    }

    var body: some View {
        HStack(spacing: 8) {
            dragHandle

            Checkbox(isOn: item.isCompleted) {
                withAnimation(Theme.pop) { store.toggle(item.id) }
            }
            .help(item.isCompleted ? "Mark as not done" : "Mark as done")

            TodoInlineTextField(
                text: $title,
                isCompleted: item.isCompleted,
                isFocused: $editing,
                onSubmit: commitRename,
                onEditingEnded: commitRename
            )
                .frame(maxWidth: .infinity)
                // Reflect an external change to this task's title (e.g. renamed on another
                // Mac and synced in) when we're not the one editing it.
                .onChange(of: item.title) { _, newTitle in
                    if !editing { title = newTitle }
                }
                .padding(.trailing, 24)

        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, Theme.rowVPadding)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowCorner)
                .fill(isDragging ? Theme.fill(0.14) : (showsActions ? Theme.hoverFill : Color.clear))
                .shadow(color: .black.opacity(isDragging ? 0.18 : 0),
                        radius: isDragging ? 6 : 0, y: isDragging ? 3 : 0)
                .animation(Theme.ease, value: showsActions)
        )
        .scaleEffect(isDragging ? 1.02 : 1)
        .opacity(item.isCompleted && !isDragging ? Theme.completedRowOpacity : 1)
        .contentShape(Rectangle())
        .overlay(alignment: .trailing) {
            rowMenu
                .padding(.trailing, 6)
                .allowsHitTesting(!isDragging)
                .accessibilityHidden(isDragging)
        }
        .onHover { hovering = $0 }
        .onDisappear { commitRename() } // don't lose an in-progress edit if the panel closes
        .animation(Theme.pop, value: item.isCompleted)
    }

    /// Floats above the title instead of consuming row layout space. The title keeps a small
    /// trailing inset so its last glyph does not touch the menu button.
    private var rowMenu: some View {
        Menu {
            Menu("Move to") {
                Button("Today") {
                    moveItem(to: store.today())
                }
                Button("Tomorrow") {
                    moveItem(to: store.addingDays(1, to: store.today()))
                }
                Button("Choose Date…") {
                    commitRename()
                    onMoveToDate(item)
                }
            }

            Divider()

            Button("Copy to Clipboard", systemImage: "doc.on.doc") {
                copyTitleToClipboard()
            }

            Button("View or Edit Full Task", systemImage: "doc.text.magnifyingglass") {
                commitRename()
                onShowDetails(item)
            }

            Button("Archive", systemImage: "archivebox") {
                withAnimation(Theme.ease) { archiveItem() }
            }
        } label: {
            Text("⋮")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 18, height: 26)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .focusEffectDisabled()
        .help("Task actions")
        .accessibilityLabel("Task actions")
    }

    /// Grab area for reordering. Lives on a dedicated control so it never fights the text
    /// field or checkbox for the mouse.
    private var dragHandle: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .opacity(showsActions || isDragging ? 0.9 : 0.3)
            .animation(Theme.ease, value: showsActions)
            .frame(width: 16, height: 26)
            .contentShape(Rectangle())
            .gesture(
                // Measure in GLOBAL space: the row we drag is itself offset by this
                // translation, so a local coordinate space would move with it and feed back
                // on itself (row lags at half speed + jitters). Global space is stable.
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { onDragChanged($0.translation.height) }
                    .onEnded { onDragEnded($0.translation.height) }
            )
            .help("Drag to reorder")
    }

    private func commitRename() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            title = item.title
            return
        }
        if trimmed != item.title {
            store.rename(item.id, to: trimmed)
            title = trimmed
        }
    }

    private func archiveItem() {
        commitRename()
        store.archive(item.id)
    }

    private func moveItem(to date: Date) {
        commitRename()
        store.move(item.id, to: date)
    }

    private func copyTitleToClipboard() {
        commitRename()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(title, forType: .string)
    }
}
