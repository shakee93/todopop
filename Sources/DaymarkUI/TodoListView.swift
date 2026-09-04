import SwiftUI
import DaymarkKit

/// Active todos split into open and collapsible completed sections. Each section owns its
/// drag geometry, so filtered indices can never be applied to the store's full item array.
struct TodoListView: View {
    let day: Date
    let store: TodoStore
    var onMoveToDate: (TodoItem) -> Void = { _ in }
    var onShowDetails: (TodoItem) -> Void = { _ in }

    @AppStorage("completedSectionCollapsed") private var completedCollapsed = true
    @State private var completedHeaderHovering = false

    private var isToday: Bool { store.dayKey(day) == store.dayKey(store.today()) }
    private var showsArchiveCompletedAction: Bool {
        #if DEBUG
        completedHeaderHovering
            || ProcessInfo.processInfo.environment["DAYMARK_SCENARIO"] == "completed-hover"
        #else
        completedHeaderHovering
        #endif
    }

    var body: some View {
        let allItems = store.items(on: day)
        let openItems = allItems.filter { !$0.isCompleted }
        let completedItems = allItems.filter(\.isCompleted)

        if allItems.isEmpty {
            EmptyDayView(isToday: isToday)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Active (\(openItems.count))")

                    if !openItems.isEmpty {
                        TodoRowsView(
                            items: openItems,
                            day: day,
                            store: store,
                            onMoveToDate: onMoveToDate,
                            onShowDetails: onShowDetails
                        )
                    }

                    if !completedItems.isEmpty {
                        completedHeader(count: completedItems.count)

                        if !completedCollapsed {
                            TodoRowsView(
                                items: completedItems,
                                day: day,
                                store: store,
                                onMoveToDate: onMoveToDate,
                                onShowDetails: onShowDetails
                            )
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 7)
                .padding(.horizontal, 6)
            }
            .scrollIndicators(.never)
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.environment["DAYMARK_SCENARIO"] == "completed-collapsed" {
                    completedCollapsed = true
                }
                #endif
            }
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func completedHeader(count: Int) -> some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(Theme.nav) { completedCollapsed.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Text("Completed (\(count))")
                    Image(systemName: completedCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(completedCollapsed ? "Show completed tasks" : "Hide completed tasks")

            Spacer(minLength: 0)

            Button {
                withAnimation(Theme.nav) { store.archiveCompleted(on: day) }
            } label: {
                Image(systemName: "archivebox")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Theme.fill(0.10)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .opacity(showsArchiveCompletedAction ? 1 : 0)
            .allowsHitTesting(showsArchiveCompletedAction)
            .accessibilityHidden(!showsArchiveCompletedAction)
            .help("Archive all completed tasks for this day")
            .accessibilityLabel("Archive completed tasks")
        }
        .frame(height: 18)
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(Theme.ease) { completedHeaderHovering = hovering }
        }
    }
}

/// Drag/reflow implementation scoped to one already-filtered section.
private struct TodoRowsView: View {
    let items: [TodoItem]
    let day: Date
    let store: TodoStore
    let onMoveToDate: (TodoItem) -> Void
    let onShowDetails: (TodoItem) -> Void

    @State private var draggingID: UUID?
    @State private var dragOffsetY: CGFloat = 0

    private let rowHeight: CGFloat = 34
    private let rowSpacing: CGFloat = 4
    private var stride: CGFloat { rowHeight + rowSpacing }

    var body: some View {
        VStack(spacing: rowSpacing) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let dragging = draggingID == item.id
                let reflow = reflowOffset(index: index)
                TodoRowView(
                    item: item,
                    store: store,
                    isDragging: dragging,
                    onDragChanged: { translation in
                        if draggingID != item.id { draggingID = item.id }
                        dragOffsetY = translation
                    },
                    onDragEnded: { translation in
                        let target = targetIndex(
                            from: index,
                            translation: translation,
                            count: items.count
                        )
                        withAnimation(.snappy(duration: 0.22)) {
                            if target != index {
                                store.moveItem(
                                    item.id,
                                    before: targetID(from: index, to: target),
                                    in: day
                                )
                            }
                            draggingID = nil
                            dragOffsetY = 0
                        }
                    },
                    onMoveToDate: onMoveToDate,
                    onShowDetails: onShowDetails
                )
                .frame(height: rowHeight)
                .offset(y: dragging ? dragOffsetY : reflow)
                .zIndex(dragging ? 1 : 0)
                .animation(dragging ? nil : .snappy(duration: 0.22), value: reflow)
            }
        }
    }

    private func targetIndex(from source: Int, translation: CGFloat, count: Int) -> Int {
        let delta = Int((translation / stride).rounded())
        return min(max(source + delta, 0), count - 1)
    }

    private func targetID(from source: Int, to target: Int) -> UUID? {
        if target < source { return items[target].id }
        let following = target + 1
        return following < items.count ? items[following].id : nil
    }

    private func reflowOffset(index: Int) -> CGFloat {
        guard let id = draggingID,
              let source = items.firstIndex(where: { $0.id == id }) else { return 0 }
        let target = targetIndex(from: source, translation: dragOffsetY, count: items.count)
        if source < target && index > source && index <= target { return -stride }
        if target < source && index >= target && index < source { return stride }
        return 0
    }
}

struct EmptyDayView: View {
    let isToday: Bool

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: "checklist")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
            Text(isToday ? "No tasks yet" : "Nothing here")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Add one above to get started")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .padding()
    }
}
