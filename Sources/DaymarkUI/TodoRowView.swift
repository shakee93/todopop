import SwiftUI
import DaymarkKit

/// A single todo row: a drag handle for reordering, an animated completion toggle, an
/// inline-editable title, hover-reveal details/archive actions, and a compact context menu.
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
    @FocusState private var editing: Bool
    @Environment(\.displayScale) private var displayScale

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

            TextField("", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($editing)
                .strikethrough(item.isCompleted, color: .secondary)
                .foregroundStyle(item.isCompleted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .onSubmit { commitRename() }
                .onChange(of: editing) { _, isEditing in
                    if !isEditing { commitRename() }
                }
                // Reflect an external change to this task's title (e.g. renamed on another
                // Mac and synced in) when we're not the one editing it.
                .onChange(of: item.title) { _, newTitle in
                    if !editing { title = newTitle }
                }

        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, Theme.rowVPadding)
        .background(
            RoundedRectangle(cornerRadius: Theme.rowCorner)
                .fill(isDragging ? Theme.fill(0.14) : (showsActions ? Theme.hoverFill : Color.clear))
                .shadow(color: .black.opacity(isDragging ? 0.18 : 0),
                        radius: isDragging ? 6 : 0, y: isDragging ? 3 : 0)
        )
        .scaleEffect(isDragging ? 1.02 : 1)
        .opacity(item.isCompleted && !isDragging ? Theme.completedRowOpacity : 1)
        .contentShape(Rectangle())
        .overlay(alignment: .trailing) {
            rowActions
                .opacity(showsActions && !isDragging ? 1 : 0)
                .allowsHitTesting(showsActions && !isDragging)
                .accessibilityHidden(!showsActions || isDragging)
        }
        .onHover { hovering in withAnimation(Theme.ease) { self.hovering = hovering } }
        .onDisappear { commitRename() } // don't lose an in-progress edit if the panel closes
        .contextMenu {
            Button("Move to Today") { store.move(item.id, to: store.today()) }
            Button("Move to Tomorrow") {
                store.move(item.id, to: store.addingDays(1, to: store.today()))
            }
            Button("Move to Date…") {
                commitRename()
                onMoveToDate(item)
            }
            Divider()
            Button("View and Edit Full Task…") {
                commitRename()
                onShowDetails(item)
            }
            Button("Archive") { archiveItem() }
        }
        .animation(Theme.pop, value: item.isCompleted)
    }

    /// Floats above the title instead of consuming horizontal layout space. The fading
    /// backdrop keeps controls legible while preserving the full row width for long text.
    private var rowActions: some View {
        HStack(spacing: 3) {
            Button {
                commitRename()
                onShowDetails(item)
            } label: {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Theme.fill(0.14)))
                    .overlay {
                        Circle().strokeBorder(Theme.accent, lineWidth: onePixel)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("View and edit full task")
            .accessibilityLabel("View and edit full task")

            Button {
                withAnimation(Theme.ease) { archiveItem() }
            } label: {
                Image(systemName: "archivebox")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Theme.fill(0.14)))
                    .overlay {
                        Circle().strokeBorder(Theme.accent, lineWidth: onePixel)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("Archive")
            .accessibilityLabel("Archive task")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .background {
            Rectangle()
                .fill(.regularMaterial)
                .mask(
                    LinearGradient(
                        colors: [.clear, .black, .black],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
        }
    }

    /// Grab area for reordering. Lives on a dedicated control so it never fights the text
    /// field or checkbox for the mouse.
    private var dragHandle: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .opacity(showsActions || isDragging ? 0.9 : 0.3)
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

    private var onePixel: CGFloat {
        1 / max(displayScale, 1)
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
}
