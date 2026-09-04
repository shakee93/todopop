import SwiftUI
import AppKit
import DaymarkKit
import DaymarkUI

// Renders the real TodoPanelView in a normal window with seeded sample data so the UI can
// be launched and screenshotted for visual verification. Not shipped in the menu bar app.

@MainActor
func freshStore() -> TodoStore {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("daymark-preview-\(UUID().uuidString).json")
    return TodoStore(fileURL: url)
}

/// Which UI state to render — selected via the DAYMARK_SCENARIO env var.
@MainActor
func seededStore() -> (store: TodoStore, initialDay: Date, mode: PanelMode, query: String) {
    let store = freshStore()
    let today = store.today()
    let yesterday = store.addingDays(-1, to: today)
    let scenario = ProcessInfo.processInfo.environment["DAYMARK_SCENARIO"] ?? "mixed"

    switch scenario {
    case "empty":
        return (store, today, .day, "") // no items → empty state

    case "alldone", "completed-hover", "completed-collapsed":
        let a = store.add(title: "Inbox zero", to: today)
        let b = store.add(title: "Ship the redesign", to: today)
        let c = store.add(title: "Water the plants", to: today)
        [a, b, c].forEach { store.toggle($0.id) }
        return (store, today, .day, "") // all complete → collapsed completed section

    case "otherday":
        store.add(title: "Standup notes", to: yesterday)
        let d = store.add(title: "Merge the PR", to: yesterday)
        store.toggle(d.id)
        store.add(title: "Email the client", to: yesterday)
        return (store, yesterday, .day, "") // off-today → "Yesterday" + Today jump pill

    case "archive-empty":
        return (store, today, .archive, "")

    case "archive-populated", "archive-search-results", "archive-delete-all-confirmation":
        let a = store.add(title: "Archived open task", to: yesterday)
        let b = store.add(title: "Archived completed task", to: today)
        store.toggle(b.id)
        store.archive(a.id)
        store.archive(b.id)
        return (store, today, .archive, "")

    case "archive-confirmation":
        let item = store.add(title: "Delete confirmation smoke test", to: today)
        store.archive(item.id)
        return (store, today, .archive, "")

    case "move-to-date":
        store.add(title: "Move date picker smoke test", to: today)
        return (store, today, .day, "")

    case "quick-add-calendar":
        return (store, today, .day, "")

    case "task-row-hover":
        store.add(
            title: "A long task title now uses the full row width beneath its overlay actions",
            to: today
        )
        return (store, today, .day, "")

    case "long-task-details":
        store.add(
            title: "Prepare the full launch checklist, verify every release artifact, and send the final status to the whole team after the smoke test passes.",
            to: today
        )
        return (store, today, .day, "")

    case "many-completed":
        store.add(title: "Still open", to: today)
        for index in 1...12 {
            let item = store.add(title: "Completed task \(index)", to: today)
            store.toggle(item.id)
        }
        return (store, today, .day, "")

    case "search-results":
        store.add(title: "Buy coffee beans", to: today)
        store.add(title: "Clean the grinder", to: yesterday)
        let archived = store.add(title: "Old coffee task", to: yesterday)
        store.archive(archived.id)
        return (store, today, .search, "coffee")

    case "storage-warning":
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("daymark-preview-warning-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let warningStore = TodoStore(fileURL: directory.appendingPathComponent("todos.json"))
        let item = warningStore.add(title: "Unsaved change indicator", to: warningStore.today())
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o555],
            ofItemAtPath: directory.path
        )
        warningStore.rename(item.id, to: "Warning is visible")
        return (warningStore, warningStore.today(), .day, "")

    default: // "mixed"
        store.add(title: "Leftover from yesterday", to: yesterday) // → roll-over action
        store.add(title: "Ship the Daymark redesign", to: today)
        let done = store.add(title: "Reply to Azeez", to: today)
        store.toggle(done.id)
        store.add(title: "Buy coffee beans", to: today)
        store.add(title: "Review the open PR", to: today)
        return (store, today, .day, "")
    }
}

final class PreviewDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // Once the window exists, tidy it up and publish its id for screenshotting.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard let window = NSApp.windows.first else { return }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.center()

            let env = ProcessInfo.processInfo.environment
            let dir = env["CLAUDE_JOB_DIR"].map { "\($0)/tmp" } ?? NSTemporaryDirectory()
            let idURL = URL(fileURLWithPath: dir).appendingPathComponent("preview_winid.txt")
            try? "\(window.windowNumber)".write(to: idURL, atomically: true, encoding: .utf8)
            print("preview window id: \(window.windowNumber)")

            // Optional self-snapshot for local visual regression checks. Rendering our own
            // content view does not require Screen Recording or Accessibility permission.
            if let path = env["DAYMARK_SCREENSHOT_PATH"], let contentView = window.contentView,
               let bitmap = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
                contentView.cacheDisplay(in: contentView.bounds, to: bitmap)
                if let png = bitmap.representation(using: .png, properties: [:]) {
                    do {
                        try png.write(to: URL(fileURLWithPath: path), options: .atomic)
                        print("preview screenshot: \(path)")
                    } catch {
                        print("preview screenshot error: \(error.localizedDescription)")
                    }
                }
            }
        }
    }
}

struct PreviewApp: App {
    @NSApplicationDelegateAdaptor(PreviewDelegate.self) private var delegate
    private let seed = seededStore()

    var body: some Scene {
        WindowGroup {
            TodoPanelView(
                store: seed.store,
                initialDay: seed.initialDay,
                initialMode: seed.mode,
                initialSearchQuery: seed.query
            )
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}

PreviewApp.main()
