import SwiftUI
import Combine
import AppKit
import DaymarkKit

public enum PanelMode: Sendable {
    case day
    case archive
    case search
}

/// The menu-bar panel. Navigation deliberately remains a three-case local state instead of
/// introducing a navigation framework for day, Archive, and Search.
public struct TodoPanelView: View {
    let store: TodoStore
    let onQuickAdd: (() -> Void)?
    let initialSearchQuery: String

    @State private var selectedDay: Date
    @State private var forward = true
    @State private var mode: PanelMode
    @State private var moveCandidate: TodoItem?
    @State private var moveDate = Date()
    @State private var quickAddDate: Date?
    @State private var quickAddDraftDate: Date
    @State private var quickAddDatePresented = false
    @State private var quickAddFocusRequest = UUID()
    @State private var detailsCandidate: TodoItem?
    @State private var detailsDraft = ""
    @State private var panelWindowNumber: Int?

    public init(
        store: TodoStore,
        initialDay: Date? = nil,
        initialMode: PanelMode = .day,
        initialSearchQuery: String = "",
        onQuickAdd: (() -> Void)? = nil
    ) {
        self.store = store
        self.onQuickAdd = onQuickAdd
        self.initialSearchQuery = initialSearchQuery
        let startingDay = initialDay ?? Calendar.current.startOfDay(for: Date())
        _selectedDay = State(initialValue: startingDay)
        _mode = State(initialValue: initialMode)
        _quickAddDate = State(initialValue: nil)
        _quickAddDraftDate = State(initialValue: startingDay)
    }

    private var dayItems: [TodoItem] { store.items(on: selectedDay) }
    private var completion: Double {
        guard !dayItems.isEmpty else { return 0 }
        return Double(dayItems.filter(\.isCompleted).count) / Double(dayItems.count)
    }

    public var body: some View {
        ZStack {
            Group {
                switch mode {
                case .day:
                    dayView
                case .archive:
                    ArchiveView(store: store) { mode = .day }
                case .search:
                    SearchView(
                        store: store,
                        initialQuery: initialSearchQuery,
                        onBack: { mode = .day },
                        onSelect: showSearchResult
                    )
                }
            }
            .disabled(isPresentingOverlay)
            .allowsHitTesting(!isPresentingOverlay)
            .accessibilityHidden(isPresentingOverlay)

            if let moveCandidate {
                MoveToDateOverlay(
                    item: moveCandidate,
                    date: $moveDate,
                    onCancel: { self.moveCandidate = nil },
                    onMove: confirmMoveToDate
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .zIndex(2)
            } else if quickAddDatePresented {
                QuickAddDateOverlay(
                    date: $quickAddDraftDate,
                    onCancel: dismissQuickAddDatePicker,
                    onConfirm: confirmQuickAddDate
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .zIndex(2)
            } else if detailsCandidate != nil {
                TaskDetailsOverlay(
                    text: $detailsDraft,
                    onCancel: { self.detailsCandidate = nil },
                    onSave: saveTaskDetails
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .zIndex(2)
            }
        }
        .frame(width: Theme.panelWidth, height: Theme.panelHeight)
        .background(VisualEffectView(material: .popover).ignoresSafeArea())
        .background {
            PanelWindowReader { windowNumber in
                panelWindowNumber = windowNumber
            }
            .frame(width: 0, height: 0)
        }
        .tint(Theme.accent)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard mode == .day,
                  !isPresentingOverlay,
                  let window = notification.object as? NSWindow,
                  window.windowNumber == panelWindowNumber else { return }
            requestQuickAddFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            let today = store.today()
            let previousToday = store.addingDays(-1, to: today)
            if store.dayKey(selectedDay) == store.dayKey(previousToday) {
                forward = true
                selectedDay = today
            }
            if quickAddDate == nil, !quickAddDatePresented {
                quickAddDraftDate = selectedDay
            }
        }
        .animation(.easeOut(duration: 0.14), value: moveCandidate?.id)
        .animation(.easeOut(duration: 0.14), value: quickAddDatePresented)
        .animation(.easeOut(duration: 0.14), value: detailsCandidate?.id)
        .onAppear {
            requestQuickAddFocus()
            #if DEBUG
            let scenario = ProcessInfo.processInfo.environment["DAYMARK_SCENARIO"]
            if scenario == "move-to-date", let item = store.items(on: selectedDay).first {
                beginMoveToDate(item)
            } else if scenario == "quick-add-calendar" {
                beginQuickAddDateSelection()
            } else if scenario == "long-task-details", let item = store.items(on: selectedDay).first {
                showTaskDetails(item)
            }
            #endif
        }
        .onDisappear {
            moveCandidate = nil
            quickAddDatePresented = false
            detailsCandidate = nil
        }
    }

    private var dayView: some View {
        VStack(spacing: 0) {
            DayHeaderView(
                selectedDay: $selectedDay,
                forward: $forward,
                store: store,
                onOpenArchive: { mode = .archive },
                onOpenSearch: { mode = .search },
                onQuickAdd: onQuickAdd
            )

            DayProgressBar(fraction: completion)

            QuickAddView(
                destinationDate: $quickAddDate,
                defaultDate: selectedDay,
                store: store,
                focusRequest: quickAddFocusRequest,
                onChooseDate: beginQuickAddDateSelection
            )
                .padding(.top, 10)
                .padding(.bottom, 6)

            Divider().opacity(0.4)

            ZStack {
                TodoListView(
                    day: selectedDay,
                    store: store,
                    onMoveToDate: beginMoveToDate,
                    onShowDetails: showTaskDetails
                )
                    .id(selectedDay)
                    .transition(.push(from: forward ? .trailing : .leading))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            Divider().opacity(0.4)
            FooterView(selectedDay: $selectedDay, store: store)
        }
    }

    private var isPresentingOverlay: Bool {
        moveCandidate != nil || quickAddDatePresented || detailsCandidate != nil
    }

    private func showSearchResult(_ item: TodoItem) {
        guard let day = store.date(for: item.day) else { return }
        selectedDay = day
        mode = .day
    }

    private func beginMoveToDate(_ item: TodoItem) {
        quickAddDatePresented = false
        detailsCandidate = nil
        moveDate = store.date(for: item.day) ?? store.today()
        moveCandidate = item
        resignUnderlyingFocus()
    }

    private func confirmMoveToDate() {
        guard let id = moveCandidate?.id else { return }
        moveCandidate = nil
        store.move(id, to: moveDate)
    }

    private func beginQuickAddDateSelection() {
        moveCandidate = nil
        detailsCandidate = nil
        quickAddDraftDate = quickAddDate ?? selectedDay
        quickAddDatePresented = true
        resignUnderlyingFocus()
    }

    private func confirmQuickAddDate() {
        quickAddDate = quickAddDraftDate
        dismissQuickAddDatePicker()
    }

    /// Every calendar dismissal returns keyboard input to Quick Add, whether it came from
    /// Cancel, Use Date, or Escape (which routes through the cancel action).
    private func dismissQuickAddDatePicker() {
        quickAddDatePresented = false
        DispatchQueue.main.async {
            quickAddFocusRequest = UUID()
        }
    }

    private func showTaskDetails(_ item: TodoItem) {
        moveCandidate = nil
        quickAddDatePresented = false
        detailsDraft = item.title
        detailsCandidate = item
    }

    private func saveTaskDetails() {
        guard let id = detailsCandidate?.id else { return }
        let trimmed = detailsDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        detailsCandidate = nil
        store.rename(id, to: trimmed)
    }

    private func resignUnderlyingFocus() {
        DispatchQueue.main.async {
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
    }

    private func requestQuickAddFocus() {
        guard mode == .day, !isPresentingOverlay else { return }
        DispatchQueue.main.async {
            quickAddFocusRequest = UUID()
        }
    }
}

/// Resolves the concrete window hosting this panel so key-window notifications from the global
/// Quick Add panel (or another app window) cannot steal focus back to the main capture field.
private struct PanelWindowReader: NSViewRepresentable {
    let onResolve: (Int?) -> Void

    func makeNSView(context: Context) -> WindowTrackingView {
        let view = WindowTrackingView()
        view.onResolve = onResolve
        return view
    }

    func updateNSView(_ view: WindowTrackingView, context: Context) {
        view.onResolve = onResolve
        view.reportWindow()
    }

    static func dismantleNSView(_ view: WindowTrackingView, coordinator: ()) {
        view.onResolve = nil
    }

    final class WindowTrackingView: NSView {
        var onResolve: ((Int?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reportWindow()
        }

        func reportWindow() {
            let windowNumber = window?.windowNumber
            DispatchQueue.main.async { [weak self] in
                self?.onResolve?(windowNumber)
            }
        }
    }
}

private struct MoveToDateOverlay: View {
    let item: TodoItem
    @Binding var date: Date
    let onCancel: () -> Void
    let onMove: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.18)
                .contentShape(Rectangle())
                .accessibilityHidden(true)

            TodoDatePickerCard(
                title: "Move to Date",
                subtitle: item.title,
                selection: $date,
                confirmTitle: "Move",
                onCancel: onCancel,
                onConfirm: onMove
            )
        }
        .onExitCommand(perform: onCancel)
    }
}

private struct QuickAddDateOverlay: View {
    @Binding var date: Date
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.18)
                .contentShape(Rectangle())
                .accessibilityHidden(true)

            TodoDatePickerCard(
                title: "Choose Task Date",
                selection: $date,
                confirmTitle: "Use Date",
                onCancel: onCancel,
                onConfirm: onConfirm
            )
        }
        .onExitCommand(perform: onCancel)
    }
}

private struct TaskDetailsOverlay: View {
    @Binding var text: String
    let onCancel: () -> Void
    let onSave: () -> Void

    @FocusState private var focused: Bool

    private var canSave: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.18)
                .contentShape(Rectangle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Task Details")
                            .font(.system(size: 15, weight: .semibold))
                        Text("View or edit the complete task text")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    IconHoverButton(
                        systemName: "xmark",
                        size: 10,
                        diameter: 22,
                        accessibilityLabel: "Close task details",
                        action: onCancel
                    )
                }

                TextEditor(text: $text)
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(8)
                    .frame(height: 180)
                    .background(
                        RoundedRectangle(cornerRadius: 9)
                            .fill(focused ? Theme.fieldFillActive : Theme.fieldFill)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(Theme.accent.opacity(focused ? 0.55 : 0.16), lineWidth: 1)
                    }
                    .accessibilityLabel("Full task text")

                HStack {
                    Text("\(text.count) characters")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("Cancel", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                    Button("Save", action: onSave)
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSave)
                }
            }
            .padding(16)
            .frame(width: 306)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.18), radius: 18, y: 7)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            }
            .onAppear {
                NotificationCenter.default.post(
                    name: .daymarkTextEditorDidBeginEditing,
                    object: nil
                )
                DispatchQueue.main.async { focused = true }
            }
        }
        .onExitCommand(perform: onCancel)
    }
}
