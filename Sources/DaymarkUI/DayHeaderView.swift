import SwiftUI
import AppKit
import OSLog
import ServiceManagement
import DaymarkKit

/// Header: ‹ · day title + date (with a "Today" jump pill when off-today) · › · overflow.
/// Swipe horizontally across the title to change days. ⌘[ / ⌘] also navigate.
struct DayHeaderView: View {
    @Binding var selectedDay: Date
    @Binding var forward: Bool
    let store: TodoStore
    let onOpenArchive: () -> Void
    let onOpenSearch: () -> Void
    var onQuickAdd: (() -> Void)?

    @State private var launchAtLoginEnabled = false
    @State private var launchAtLoginError: String?

    private let logger = Logger(subsystem: "com.shakeeb.daymark", category: "app")

    private var isToday: Bool { store.dayKey(selectedDay) == store.dayKey(store.today()) }

    var body: some View {
        HStack(spacing: 4) {
            IconHoverButton(systemName: "chevron.left", accessibilityLabel: "Previous day") { go(-1) }
                .keyboardShortcut("[", modifiers: .command)

            Spacer(minLength: 0)

            VStack(spacing: 2) {
                Text(store.relativeTitle(for: selectedDay))
                    .font(.system(size: 15, weight: .semibold))
                    .contentTransition(.numericText())

                HStack(spacing: 6) {
                    Text(store.subtitle(for: selectedDay))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    if !isToday {
                        Button(action: jumpToToday) {
                            Text("Today")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Theme.accent.opacity(0.18)))
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                        .transition(.scale.combined(with: .opacity))
                        .help("Jump to today")
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(daySwipe)

            Spacer(minLength: 0)

            if store.syncEnabled {
                Image(systemName: "checkmark.icloud")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .help("Synced via iCloud")
                    .transition(.opacity)
            }

            PersistenceWarning(message: store.persistenceError)

            IconHoverButton(systemName: "chevron.right", accessibilityLabel: "Next day") { go(1) }
                .keyboardShortcut("]", modifiers: .command)

            overflowMenu
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .animation(Theme.ease, value: store.syncEnabled)
        .onAppear { refreshLaunchAtLogin() }
    }

    /// Horizontal swipe to change days — scoped to the title area so it never steals taps
    /// from the chevron or overflow buttons.
    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                if value.translation.width > 36 { go(-1) }       // swipe right → older
                else if value.translation.width < -36 { go(1) }  // swipe left → newer
            }
    }

    private var overflowMenu: some View {
        Menu {
            Button("Search") { onOpenSearch() }
                .keyboardShortcut("f", modifiers: .command)
            Button("Archive") { onOpenArchive() }
            if let onQuickAdd {
                Button("Quick Add… (⌥Space)") { onQuickAdd() }
            }
            Divider()
            Toggle("Launch at Login", isOn: Binding(
                get: { launchAtLoginEnabled },
                set: { setLaunchAtLogin($0) }
            ))
            if let launchAtLoginError {
                Label("Launch at Login unavailable", systemImage: "exclamationmark.triangle")
                    .help(launchAtLoginError)
            }
            if store.iCloudAvailable {
                Toggle("Sync via iCloud", isOn: Binding(
                    get: { store.syncEnabled },
                    set: { store.setSyncEnabled($0) }
                ))
            } else {
                Button("iCloud Drive Unavailable") {}.disabled(true)
            }
            Divider()
            Button("Quit Daymark") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        } label: {
            Text("⋮")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.secondary)
            .frame(width: 26, height: 26)
            .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More options")
        .accessibilityLabel("More options")
    }

    private func go(_ delta: Int) {
        withAnimation(Theme.nav) {
            forward = delta > 0
            selectedDay = store.addingDays(delta, to: selectedDay)
        }
    }

    private func jumpToToday() {
        let target = store.today()
        withAnimation(Theme.nav) {
            forward = store.dayKey(selectedDay) < store.dayKey(target)
            selectedDay = target
        }
    }

    private func refreshLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        launchAtLoginEnabled = status == .enabled
        if status == .requiresApproval && launchAtLoginError == nil {
            launchAtLoginError = "Approve Daymark in System Settings → General → Login Items."
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
            logger.error("Failed to update Launch at Login: \(error.localizedDescription, privacy: .public)")
        }
        refreshLaunchAtLogin()
    }
}
