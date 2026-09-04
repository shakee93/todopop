import SwiftUI
import AppKit
import Carbon.HIToolbox
import OSLog
import DaymarkKit
import DaymarkUI

/// App lifecycle plus the one native global hotkey and its small Quick Add panel. The store
/// lives here so MenuBarExtra and Quick Add always share the same in-memory state.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let quickAddHotKeySignature: OSType = 0x444D_5151 // "DMQQ"
    private static let quickAddHotKeyID: UInt32 = 1
    private static let compactQuickAddHeight: CGFloat = 122
    private static let expandedQuickAddHeight: CGFloat = 478
    fileprivate static let quickAddResizeDuration: TimeInterval = 0.20

    let store = TodoStore()

    private let logger = Logger(subsystem: "com.shakeeb.daymark", category: "app")
    private var hotKey: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    private var quickAddPanel: NSPanel?
    private var stabilizingQuickAddPresentation = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        registerQuickAddHotKey()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler) }
    }

    func showQuickAdd() {
        // Quick Add can be requested while MenuBarExtra's panel and its NSMenu are still
        // closing. Ignore their transient resign-key event, then assert front/key order once
        // menu tracking has fully ended.
        stabilizingQuickAddPresentation = true
        presentQuickAdd()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, let panel = self.quickAddPanel else { return }
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            panel.orderFrontRegardless()
            self.stabilizingQuickAddPresentation = false
        }
    }

    private func presentQuickAdd() {
        if let panel = quickAddPanel {
            panel.center()
            panel.makeKeyAndOrderFront(nil)
            panel.orderFrontRegardless()
            return
        }

        let panel = makeQuickAddPanel()
        quickAddPanel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel, panel === quickAddPanel else { return }
        guard !stabilizingQuickAddPresentation else { return }
        dismissQuickAdd()
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSPanel, panel === quickAddPanel else { return }
        quickAddPanel = nil
    }

    private func makeQuickAddPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: 360,
                height: Self.compactQuickAddHeight
            ),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        // MenuBarExtra itself uses the pop-up-menu layer. One level above keeps Quick Add
        // visible when it is launched from that panel as well as from the global shortcut.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        let hostingView = NSHostingView(rootView: QuickAddPanelView(
            store: store,
            onClose: { [weak self] in self?.dismissQuickAdd() },
            onCalendarVisibilityChanged: { [weak self] visible in
                self?.resizeQuickAddPanel(showingCalendar: visible)
            }
        ))
        hostingView.translatesAutoresizingMaskIntoConstraints = false

        // Keep SwiftUI laid out at its final size while the NSPanel reveals or hides the
        // lower portion. Pinning the host to the top prevents intermediate window heights
        // from compressing the header/input and producing a vertical wobble.
        let clippingView = NSView()
        clippingView.wantsLayer = true
        clippingView.layer?.masksToBounds = true
        clippingView.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.topAnchor.constraint(equalTo: clippingView.topAnchor),
            hostingView.leadingAnchor.constraint(equalTo: clippingView.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: clippingView.trailingAnchor),
            hostingView.heightAnchor.constraint(equalToConstant: Self.expandedQuickAddHeight),
        ])
        panel.contentView = clippingView
        return panel
    }

    private func dismissQuickAdd() {
        guard let panel = quickAddPanel else { return }
        quickAddPanel = nil
        stabilizingQuickAddPresentation = false
        panel.delegate = nil
        panel.close()
    }

    private func resizeQuickAddPanel(showingCalendar: Bool) {
        guard let panel = quickAddPanel else { return }
        let targetHeight = showingCalendar
            ? Self.expandedQuickAddHeight
            : Self.compactQuickAddHeight
        guard abs(panel.frame.height - targetHeight) > 0.5 else { return }

        var frame = panel.frame
        // Keep the top edge stationary and reveal the calendar only downwards. This removes
        // the opposing vertical motion caused by centering content while resizing the window.
        frame.origin.y += frame.height - targetHeight
        frame.size.height = targetHeight
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.quickAddResizeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
        }
    }

    private func registerQuickAddHotKey() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let context = Unmanaged.passUnretained(self).toOpaque()
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }

                var identifier = EventHotKeyID()
                let parameterStatus = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &identifier
                )
                guard parameterStatus == noErr,
                      identifier.signature == AppDelegate.quickAddHotKeySignature,
                      identifier.id == AppDelegate.quickAddHotKeyID else {
                    // Other application hotkeys (including alert actions) must continue
                    // through AppKit/SwiftUI instead of being consumed as Quick Add.
                    return OSStatus(eventNotHandledErr)
                }

                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                // The shortcut can be pressed while MenuBarExtra is still open. Route it
                // through the same stabilization used by the menu command so the transient
                // resign-key event cannot immediately dismiss the newly created panel.
                MainActor.assumeIsolated {
                    delegate.showQuickAdd()
                }
                return noErr
            },
            1,
            &eventType,
            context,
            &hotKeyHandler
        )
        guard handlerStatus == noErr else {
            logger.error("Failed to install the Quick Add event handler: \(handlerStatus)")
            return
        }

        let identifier = EventHotKeyID(
            signature: Self.quickAddHotKeySignature,
            id: Self.quickAddHotKeyID
        )
        let registrationStatus = RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(optionKey),
            identifier,
            GetApplicationEventTarget(),
            0,
            &hotKey
        )
        if registrationStatus != noErr {
            logger.error("Failed to register Option-Space for Quick Add: \(registrationStatus)")
        }
    }
}

private struct QuickAddPanelView: View {
    let store: TodoStore
    let onClose: () -> Void
    let onCalendarVisibilityChanged: (Bool) -> Void

    @State private var title = ""
    @State private var destinationDate: Date
    @State private var draftDate: Date
    @State private var showingCalendar = false
    @State private var inputFocusRequest = UUID()

    init(
        store: TodoStore,
        onClose: @escaping () -> Void,
        onCalendarVisibilityChanged: @escaping (Bool) -> Void
    ) {
        self.store = store
        self.onClose = onClose
        self.onCalendarVisibilityChanged = onCalendarVisibilityChanged
        let today = store.today()
        _destinationDate = State(initialValue: today)
        _draftDate = State(initialValue: today)
    }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Quick Add", systemImage: "checklist")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if store.persistenceError != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .help("Daymark could not save changes.")
                            .accessibilityLabel("Storage warning")
                    }
                }

                TodoTextInput(
                    text: $title,
                    placeholder: destinationIsToday
                        ? "Add a task to Today…"
                        : "Add for \(destinationLabel)…",
                    systemName: "plus",
                    trailingSystemName: "calendar",
                    trailingActionActive: !destinationIsToday,
                    trailingAccessibilityLabel: "Choose task date (\(destinationLabel))",
                    onTrailingAction: showCalendar,
                    focusRequest: inputFocusRequest,
                    onSubmit: commit
                )
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)

            if showingCalendar {
                TodoDatePickerCard(
                    title: "Choose Task Date",
                    selection: $draftDate,
                    confirmTitle: "Use Date",
                    onCancel: hideCalendar,
                    onConfirm: applyCalendarDate
                )
                .frame(maxWidth: .infinity)
                .padding(.top, 94)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial)
        .tint(Color(nsColor: .controlAccentColor))
        .clipped()
        .animation(.easeInOut(duration: 0.18), value: showingCalendar)
        .onExitCommand {
            if showingCalendar {
                hideCalendar()
            } else {
                onClose()
            }
        }
    }

    private func commit() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = store.add(title: trimmed, to: destinationDate)
        title = ""
        destinationDate = store.today()
        onClose()
    }

    private func showCalendar() {
        draftDate = destinationDate
        showingCalendar = true
        onCalendarVisibilityChanged(true)
    }

    private func hideCalendar() {
        showingCalendar = false
        onCalendarVisibilityChanged(false)
        DispatchQueue.main.asyncAfter(
            deadline: .now() + AppDelegate.quickAddResizeDuration + 0.03
        ) {
            guard !showingCalendar else { return }
            inputFocusRequest = UUID()
        }
    }

    private func applyCalendarDate() {
        let selectedDate = draftDate
        destinationDate = selectedDate

        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            _ = store.add(title: trimmed, to: selectedDate)
            title = ""
            destinationDate = store.today()
            onClose()
            return
        }

        hideCalendar()
    }

    private var destinationIsToday: Bool {
        store.dayKey(destinationDate) == store.dayKey(store.today())
    }

    private var destinationLabel: String {
        destinationIsToday ? "Today" : store.subtitle(for: destinationDate)
    }
}

@main
struct DaymarkApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            TodoPanelView(store: appDelegate.store, onQuickAdd: appDelegate.showQuickAdd)
        } label: {
            let count = appDelegate.store.openCount(on: appDelegate.store.today())
            if count > 0 {
                Label("\(count)", systemImage: "checklist")
                    .labelStyle(.titleAndIcon)
            } else {
                Image(systemName: "checklist")
            }
        }
        .menuBarExtraStyle(.window)
    }
}
