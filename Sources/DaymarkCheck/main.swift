import Foundation
import DaymarkKit

// Minimal headless test harness for the store logic. The Command Line Tools toolchain
// ships no XCTest/Swift Testing, so we assert directly and exit non-zero on any failure.

var checks = 0
var failures = 0
var currentTest = ""

@MainActor
func check(_ condition: Bool, _ message: String, line: UInt = #line) {
    checks += 1
    if !condition {
        failures += 1
        print("  ✗ [\(currentTest)] \(message)  (line \(line))")
    }
}

@MainActor
func test(_ name: String, _ body: () -> Void) {
    currentTest = name
    body()
}

@MainActor
func makeStore() -> TodoStore {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("daymark-check-\(UUID().uuidString).json")
    return TodoStore(fileURL: url)
}

@MainActor
func tmpURL(_ tag: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("daymark-\(tag)-\(UUID().uuidString).json")
}

/// A throwaway UserDefaults so sync-preference tests never touch the real domain.
@MainActor
func tmpDefaults() -> UserDefaults {
    UserDefaults(suiteName: "daymark-test-\(UUID().uuidString)")!
}

struct DatabaseFixture: Codable {
    var schemaVersion = 2
    var items: [TodoItem]
    var deletions: [DeletionTombstone] = []
}

struct LegacyItemFixture: Codable {
    var id: UUID
    var title: String
    var isCompleted: Bool
    var day: Date
    var sortOrder: Double
    var createdAt: Date
    var completedAt: Date?
}

struct V1ItemFixture: Codable {
    var id: UUID
    var title: String
    var isCompleted: Bool
    var completedAt: Date?
    var day: Date
    var sortOrder: Double
    var createdAt: Date
    var updatedAt: Date?
    var archivedAt: Date?
}

struct V1DatabaseFixture: Codable {
    var schemaVersion = 1
    var items: [V1ItemFixture]
    var deletions: [DeletionTombstone] = []
}

@MainActor
func writeDatabase(
    _ items: [TodoItem],
    deletions: [DeletionTombstone] = [],
    to url: URL
) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try? encoder.encode(DatabaseFixture(items: items, deletions: deletions))
        .write(to: url, options: .atomic)
}

func fixedCalendar(timeZone: String = "UTC") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "en_US_POSIX")
    calendar.timeZone = TimeZone(identifier: timeZone)!
    return calendar
}

// MARK: - Tests

test("addAndQueryOrdering") {
    let store = makeStore()
    let today = store.today()
    store.add(title: "a", to: today)
    store.add(title: "b", to: today)
    store.add(title: "c", to: today)
    let day = store.items(on: today)
    check(day.map(\.title) == ["a", "b", "c"], "order should be a,b,c")
    check(day.allSatisfy { !$0.isCompleted }, "new items are incomplete")
    check(store.openCount(on: today) == 3, "open count == 3")
}

test("addNormalizesToStartOfDay") {
    let store = makeStore()
    let noonish = Date(timeIntervalSince1970: 1_700_000_000)
    let item = store.add(title: "x", to: noonish)
    check(item.day == store.dayKey(noonish), "day normalized to start-of-day")
    check(store.items(on: noonish).count == 1, "queryable by any time that day")
}

test("toggleSetsAndClearsCompletion") {
    let store = makeStore()
    let today = store.today()
    let item = store.add(title: "task", to: today)
    store.toggle(item.id)
    check(store.items(on: today)[0].isCompleted, "toggled to completed")
    check(store.items(on: today)[0].completedAt != nil, "completedAt set")
    check(store.openCount(on: today) == 0, "open count 0 after complete")
    store.toggle(item.id)
    check(store.items(on: today)[0].isCompleted == false, "toggled back to open")
    check(store.items(on: today)[0].completedAt == nil, "completedAt cleared")
    check(store.openCount(on: today) == 1, "open count 1 after reopen")
}

test("renameTrimsAndEmptyRenameIsRejected") {
    let store = makeStore()
    let today = store.today()
    let item = store.add(title: "old", to: today)
    store.rename(item.id, to: "  new  ")
    check(store.items(on: today).first?.title == "new", "rename trims whitespace")
    store.rename(item.id, to: "   ")
    check(store.items(on: today).first?.title == "new", "empty rename preserves old title")
    check(store.items(on: today).count == 1, "empty rename does not remove the row")
}

test("deleteCompatibilityAliasArchives") {
    let store = makeStore()
    let today = store.today()
    let a = store.add(title: "a", to: today)
    store.add(title: "b", to: today)
    store.delete(a.id)
    check(store.items(on: today).map(\.title) == ["b"], "delete hides only target")
    check(store.items.contains { $0.id == a.id && $0.isArchived }, "target remains archived")
}

test("reorderRenumbers") {
    let store = makeStore()
    let today = store.today()
    store.add(title: "a", to: today)
    store.add(title: "b", to: today)
    store.add(title: "c", to: today)
    store.reorder(in: today, fromOffsets: IndexSet(integer: 2), toOffset: 0)
    check(store.items(on: today).map(\.title) == ["c", "a", "b"], "moved c to front")
    check(store.items(on: today).map(\.sortOrder) == [0, 1, 2], "renumbered 0,1,2")
}

test("moveItemToIndexReordersWithinDay") {
    let store = makeStore()
    let today = store.today()
    store.add(title: "a", to: today)
    store.add(title: "b", to: today)
    store.add(title: "c", to: today)

    // Drag the first item to the end.
    store.moveItem(store.items(on: today)[0].id, toIndex: 2, in: today)
    check(store.items(on: today).map(\.title) == ["b", "c", "a"], "moved a to end")

    // Drag the last item to the front.
    store.moveItem(store.items(on: today)[2].id, toIndex: 0, in: today)
    check(store.items(on: today).map(\.title) == ["a", "b", "c"], "moved a back to front")
    check(store.items(on: today).map(\.sortOrder) == [0, 1, 2], "renumbered cleanly")

    // Out-of-range index clamps (no crash, lands at the end).
    store.moveItem(store.items(on: today)[0].id, toIndex: 99, in: today)
    check(store.items(on: today).map(\.title) == ["b", "c", "a"], "clamped to last index")
    // indexInDay reflects the new order.
    let aID = store.items(on: today).first { $0.title == "a" }!.id
    check(store.indexInDay(aID) == 2, "indexInDay tracks position")
}

test("moveToAnotherDay") {
    let store = makeStore()
    let today = store.today()
    let yesterday = store.addingDays(-1, to: today)
    let item = store.add(title: "carry me", to: yesterday)
    store.add(title: "stays", to: today)
    store.move(item.id, to: today)
    check(store.items(on: yesterday).isEmpty, "left source day")
    check(store.items(on: today).map(\.title) == ["stays", "carry me"], "appended to target day")
}

test("rollOverPullsOnlyUnfinishedFromThePast") {
    let store = makeStore()
    let today = store.today()
    let yesterday = store.addingDays(-1, to: today)
    let twoAgo = store.addingDays(-2, to: today)
    store.add(title: "yest-open", to: yesterday)
    let doneY = store.add(title: "yest-done", to: yesterday)
    store.toggle(doneY.id)
    store.add(title: "two-ago-open", to: twoAgo)
    store.add(title: "today-existing", to: today)

    let moved = store.rollOver(into: today)
    check(moved == 2, "two open past items rolled over")
    let titles = store.items(on: today).map(\.title)
    check(titles.contains("today-existing"), "today's own item stays")
    check(titles.contains("yest-open"), "yesterday's open item moved")
    check(titles.contains("two-ago-open"), "two-days-ago open item moved")
    check(titles.contains("yest-done") == false, "completed item NOT moved")
    check(store.items(on: yesterday).map(\.title) == ["yest-done"], "completed stays on yesterday")
}

test("clearCompletedRemovesOnlyCompletedThatDay") {
    let store = makeStore()
    let today = store.today()
    let yesterday = store.addingDays(-1, to: today)
    let a = store.add(title: "done-today", to: today)
    store.add(title: "open-today", to: today)
    let y = store.add(title: "done-yest", to: yesterday)
    store.toggle(a.id)
    store.toggle(y.id)

    store.clearCompleted(on: today)
    check(store.items(on: today).map(\.title) == ["open-today"], "only today's completed cleared")
    check(store.items(on: yesterday).map(\.title) == ["done-yest"], "other days untouched")
}

test("unfinishedBeforeExcludesTodayAndFuture") {
    let store = makeStore()
    let today = store.today()
    store.add(title: "past", to: store.addingDays(-1, to: today))
    store.add(title: "present", to: today)
    store.add(title: "future", to: store.addingDays(1, to: today))
    check(store.unfinished(before: today).map(\.title) == ["past"], "only strictly-past items")
}

test("persistenceRoundTrip") {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("daymark-persist-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    var day = Date()
    do {
        let store = TodoStore(fileURL: url)
        day = store.today()
        store.add(title: "persist me", to: day)
        store.add(title: "and me", to: day)
    }
    let reopened = TodoStore(fileURL: url)
    check(reopened.items(on: day).map(\.title) == ["persist me", "and me"], "items survive reload")
}

test("relativeTitles") {
    let store = makeStore()
    let today = store.today()
    check(store.relativeTitle(for: today) == "Today", "today")
    check(store.relativeTitle(for: store.addingDays(-1, to: today)) == "Yesterday", "yesterday")
    check(store.relativeTitle(for: store.addingDays(1, to: today)) == "Tomorrow", "tomorrow")
    let far = store.relativeTitle(for: store.addingDays(5, to: today))
    check(["Today", "Yesterday", "Tomorrow"].contains(far) == false, "far day uses weekday name")
}

// MARK: - iCloud sync

test("syncSeedsActiveFromLocalOnFirstEnable") {
    // Local file already has data; iCloud file doesn't exist yet. Starting with sync ON
    // should seed iCloud from local and load those items.
    let local = tmpURL("local")
    let cloud = tmpURL("cloud")
    do {
        let seed = TodoStore(fileURL: local)
        seed.add(title: "from local", to: seed.today())
    }
    let store = TodoStore(localURL: local, iCloudURL: cloud, syncEnabled: true,
                          defaults: tmpDefaults(), calendar: .current, watch: false)
    check(store.syncEnabled, "sync is on")
    check(store.items.map(\.title) == ["from local"], "loaded seeded item")
    check(FileManager.default.fileExists(atPath: cloud.path), "iCloud file was seeded")
}

test("enableSyncUnionsLocalAndCloud") {
    let local = tmpURL("local")
    let cloud = tmpURL("cloud")
    // Pre-existing cloud file with its own task.
    do {
        let cloudSeed = TodoStore(fileURL: cloud)
        cloudSeed.add(title: "cloud task", to: cloudSeed.today())
    }
    // Store starts OFF with a local-only task, then enables sync → should union both.
    let store = TodoStore(localURL: local, iCloudURL: cloud, syncEnabled: false,
                          defaults: tmpDefaults(), calendar: .current, watch: false)
    store.add(title: "local task", to: store.today())
    check(store.syncEnabled == false, "starts off")

    store.setSyncEnabled(true)
    check(store.syncEnabled, "now on")
    let titles = Set(store.items.map(\.title))
    check(titles == ["local task", "cloud task"], "union of both sides, nothing lost")

    // The merged set is written to the cloud file.
    let reopened = TodoStore(fileURL: cloud)
    check(Set(reopened.items.map(\.title)) == ["local task", "cloud task"], "merge persisted to iCloud file")
}

test("disableSyncWritesBackToLocal") {
    let local = tmpURL("local")
    let cloud = tmpURL("cloud")
    let store = TodoStore(localURL: local, iCloudURL: cloud, syncEnabled: true,
                          defaults: tmpDefaults(), calendar: .current, watch: false)
    store.add(title: "made while synced", to: store.today())

    store.setSyncEnabled(false)
    check(store.syncEnabled == false, "now off")
    let localReopened = TodoStore(fileURL: local)
    check(localReopened.items.map(\.title) == ["made while synced"], "data written to local on disable")
}

test("syncUnavailableWhenNoICloudURL") {
    // No iCloud URL → sync can't be enabled even if asked.
    let store = TodoStore(localURL: tmpURL("local"), iCloudURL: nil, syncEnabled: true,
                          defaults: tmpDefaults(), calendar: .current, watch: false)
    check(store.iCloudAvailable == false, "iCloud not available")
    check(store.syncEnabled == false, "sync forced off without iCloud")
    store.setSyncEnabled(true)
    check(store.syncEnabled == false, "setSyncEnabled is a no-op without iCloud")
}

test("syncPreferencePersistsInDefaults") {
    let defaults = tmpDefaults()
    let local = tmpURL("local")
    let cloud = tmpURL("cloud")
    do {
        let store = TodoStore(localURL: local, iCloudURL: cloud, syncEnabled: true,
                              defaults: defaults, calendar: .current, watch: false)
        store.setSyncEnabled(false)
    }
    // A new store with syncEnabled:nil should read the persisted "false".
    let reopened = TodoStore(localURL: local, iCloudURL: cloud, syncEnabled: nil,
                             defaults: defaults, calendar: .current, watch: false)
    check(reopened.syncEnabled == false, "persisted preference restored")
}

test("externalReloadPicksUpChangesAndIgnoresOwnWrites") {
    // reloadIfChangedExternally() is exactly what the file watcher invokes when the file
    // changes underneath us. Test it directly (deterministic; the watcher just calls it on
    // a directory event).
    let url = tmpURL("local")
    let store = TodoStore(localURL: url, iCloudURL: nil, syncEnabled: false,
                          defaults: tmpDefaults(), calendar: .current, watch: false)
    let one = store.add(title: "one", to: store.today())

    // Reload right after our own save is a no-op (content matches what we last wrote).
    store.reloadIfChangedExternally()
    check(store.items.count == 1, "own write is ignored — still 1 item")

    // Another process replaces the file with two items.
    let day = store.dayKey(Date())
    let external = [
        TodoItem(id: one.id, title: "one", day: day, sortOrder: 0,
                 createdAt: one.createdAt, updatedAt: .distantFuture),
        TodoItem(title: "two (external)", day: day, sortOrder: 1),
    ]
    writeDatabase(external, to: url)

    store.reloadIfChangedExternally()
    check(store.items.count == 2, "external change reloaded (got \(store.items.count))")
    check(store.items.contains { $0.title == "two (external)" }, "external item present")
}

test("liveWatcherReloadsAndDoesNotCrashOnWrites") {
    // Regression test for the SIGTRAP crash: with the watcher ENABLED, a save (file write)
    // fires the DispatchSource handler on a background queue. If that handler is main-actor
    // isolated it traps. This exercises the real watcher and a real external edit.
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("daymark-livewatch-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("todos.json")

    let store = TodoStore(localURL: url, iCloudURL: nil, syncEnabled: false,
                          defaults: tmpDefaults(), calendar: .current, watch: true)
    // This write fires the watcher on the background queue — must NOT crash.
    let one = store.add(title: "one", to: store.today())

    // Another process replaces the file; the live watcher should reload it.
    let day = store.dayKey(Date())
    let external = [
        TodoItem(id: one.id, title: "one", day: day, sortOrder: 0,
                 createdAt: one.createdAt, updatedAt: .distantFuture),
        TodoItem(title: "two (external)", day: day, sortOrder: 1),
    ]
    writeDatabase(external, to: url)

    // Pump the main run loop so the watcher's main-actor reload task runs.
    let deadline = Date().addingTimeInterval(3.0)
    while store.items.count < 2 && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    check(store.items.count == 2, "live watcher reloaded external change (got \(store.items.count))")
}

test("reorderIgnoresOutOfRangeOffsets") {
    let store = makeStore()
    let today = store.today()
    store.add(title: "a", to: today)
    store.add(title: "b", to: today)
    // An out-of-range source index must be a safe no-op, not a crash.
    store.reorder(in: today, fromOffsets: IndexSet(integer: 9), toOffset: 0)
    check(store.items(on: today).map(\.title) == ["a", "b"], "bad source index is a no-op")
    // A valid reorder still works.
    store.reorder(in: today, fromOffsets: IndexSet(integer: 1), toOffset: 0)
    check(store.items(on: today).map(\.title) == ["b", "a"], "valid reorder works")
}

test("orderingIsStableOnSortOrderTies") {
    let day = Date()
    let early = TodoItem(title: "early", day: day, sortOrder: 5,
                         createdAt: Date(timeIntervalSince1970: 100))
    let late = TodoItem(title: "late", day: day, sortOrder: 5,
                        createdAt: Date(timeIntervalSince1970: 200))
    check(TodoStore.ordered(early, late), "equal sortOrder → earlier createdAt first")
    check(TodoStore.ordered(late, early) == false, "and not the reverse")
}

test("externalReloadAcceptsValidEmptyDatabase") {
    // A tombstone-backed empty state is legitimate and must not be confused with corruption.
    let url = tmpURL("local")
    let store = TodoStore(localURL: url, iCloudURL: nil, syncEnabled: false,
                          defaults: tmpDefaults(), calendar: .current, watch: false)
    let item = store.add(title: "remove remotely", to: store.today())
    let deletion = DeletionTombstone(id: item.id, deletedAt: .distantFuture)
    writeDatabase([], deletions: [deletion], to: url)
    store.reloadIfChangedExternally()
    check(store.items.isEmpty, "valid external empty database is applied")
}

test("seedSkipsUndecodableSource") {
    // An iCloud placeholder stub looks present but isn't valid JSON — don't seed from it.
    let local = tmpURL("local")
    let cloud = tmpURL("cloud")
    try? Data("not json".utf8).write(to: local)
    let store = TodoStore(localURL: local, iCloudURL: cloud, syncEnabled: true,
                          defaults: tmpDefaults(), calendar: .current, watch: false)
    check(store.items.isEmpty, "no garbage loaded into items")
    check(FileManager.default.fileExists(atPath: cloud.path) == false, "did not seed from undecodable source")
}

test("unionPrefersNewerUpdateOnIdConflict") {
    let id = UUID()
    let day = Date()
    let primary = [TodoItem(id: id, title: "older primary", day: day, sortOrder: 0,
                            createdAt: Date(timeIntervalSince1970: 10),
                            updatedAt: Date(timeIntervalSince1970: 20))]
    let secondary = [
        TodoItem(id: id, title: "newer secondary", day: day, sortOrder: 0,
                 createdAt: Date(timeIntervalSince1970: 10),
                 updatedAt: Date(timeIntervalSince1970: 30)),
        TodoItem(title: "secondary only", day: day, sortOrder: 1),
    ]
    let merged = TodoStore.union(primary: primary, secondary: secondary)
    check(merged.count == 2, "deduped by id")
    check(merged.first(where: { $0.id == id })?.title == "newer secondary", "newer update wins")
    check(merged.contains { $0.title == "secondary only" }, "secondary-only kept")
}

// MARK: - Persistence safety and migrations

test("failedWriteSetsErrorAndNextSuccessClearsIt") {
    let fileManager = FileManager.default
    let directory = fileManager.temporaryDirectory
        .appendingPathComponent("daymark-permission-\(UUID().uuidString)", isDirectory: true)
    try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("todos.json")
    let store = TodoStore(fileURL: url)
    let item = store.add(title: "before", to: store.today())
    try? fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)

    store.rename(item.id, to: "in memory")
    check(store.persistenceError != nil, "failed write exposes persistenceError")
    check(store.items(on: store.today()).first?.title == "in memory", "failed write does not crash or roll back memory")

    try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
    store.rename(item.id, to: "persisted")
    check(store.persistenceError == nil, "successful retry clears persistenceError")
    let reopened = TodoStore(fileURL: url)
    check(reopened.items(on: reopened.today()).first?.title == "persisted", "retry persisted the latest memory state")
    try? fileManager.removeItem(at: directory)
}

test("writesMaintainLastKnownGoodBackup") {
    let url = tmpURL("backup")
    let backup = URL(fileURLWithPath: url.path + ".bak")
    let store = TodoStore(fileURL: url)
    store.add(title: "first", to: store.today())
    check(FileManager.default.fileExists(atPath: backup.path), "first save creates backup")
    store.add(title: "second", to: store.today())
    let backedUp = TodoStore(fileURL: backup)
    check(backedUp.items.map(\.title) == ["first"], "backup contains the previous known-good document")
}

test("legacyJSONMigratesWithBackup") {
    let calendar = fixedCalendar()
    let date = calendar.date(from: DateComponents(year: 2026, month: 9, day: 3))!
    let created = Date(timeIntervalSince1970: 123)
    let legacy = [LegacyItemFixture(
        id: UUID(), title: "legacy", isCompleted: false, day: date,
        sortOrder: 0, createdAt: created, completedAt: nil
    )]
    let original = try! JSONEncoder().encode(legacy)
    let url = tmpURL("legacy")
    try! original.write(to: url)

    let store = TodoStore(fileURL: url, calendar: calendar)
    check(store.items(on: date).map(\.title) == ["legacy"], "legacy array loads")
    check(store.items.first?.updatedAt == created, "legacy updatedAt defaults to createdAt")
    check((try? Data(contentsOf: URL(fileURLWithPath: url.path + ".bak"))) == original,
          "exact legacy document is backed up before migration")
    let object = try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    check((object["schemaVersion"] as? NSNumber)?.intValue == 2, "legacy primary migrated to schema 2")
}

test("versionOneDateDatabaseMigrates") {
    let calendar = fixedCalendar()
    let date = calendar.date(from: DateComponents(year: 2024, month: 2, day: 29))!
    let fixture = V1DatabaseFixture(items: [V1ItemFixture(
        id: UUID(), title: "v1", isCompleted: true, completedAt: date,
        day: date, sortOrder: 4, createdAt: date, updatedAt: nil, archivedAt: date
    )])
    let url = tmpURL("v1")
    try! JSONEncoder().encode(fixture).write(to: url)
    let store = TodoStore(fileURL: url, calendar: calendar)
    check(store.archivedItems().first?.day == DayKey(year: 2024, month: 2, day: 29), "v1 Date becomes DayKey")
    check(store.archivedItems().first?.isCompleted == true, "v1 completion survives")
    check(FileManager.default.fileExists(atPath: url.path + ".bak"), "v1 migration creates backup")
}

test("currentDatabaseReloads") {
    let url = tmpURL("current")
    let store = TodoStore(fileURL: url)
    let item = store.add(title: "current", to: store.today())
    store.archive(item.id)
    let reopened = TodoStore(fileURL: url)
    check(reopened.archivedItems().map(\.title) == ["current"], "schema 2 archive reloads")
    check(reopened.persistenceError == nil, "valid current document has no error")
}

test("corruptPrimaryRecoversAndIsPreserved") {
    let fileManager = FileManager.default
    let directory = fileManager.temporaryDirectory
        .appendingPathComponent("daymark-recovery-\(UUID().uuidString)", isDirectory: true)
    try! fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("todos.json")
    do {
        let store = TodoStore(fileURL: url)
        store.add(title: "known good", to: store.today())
        store.add(title: "newer", to: store.today())
    }
    let corrupt = Data("{broken".utf8)
    try! corrupt.write(to: url)

    let recovered = TodoStore(fileURL: url)
    check(recovered.items.map(\.title) == ["known good"], "last known-good backup is loaded")
    check(recovered.persistenceError?.contains("recovered") == true, "recovery warning is visible")
    let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
    let corruptName = names.first { $0.hasPrefix("todos.corrupt-") && $0.hasSuffix(".json") }
    check(corruptName != nil, "corrupt primary is preserved")
    if let corruptName {
        check((try? Data(contentsOf: directory.appendingPathComponent(corruptName))) == corrupt,
              "preserved corrupt bytes are unchanged")
    }
    let primaryReopened = TodoStore(fileURL: url)
    check(primaryReopened.items.map(\.title) == ["known good"], "restored primary is valid")
}

test("missingPrimaryRecoversFromBackup") {
    let url = tmpURL("missing-primary")
    let backup = URL(fileURLWithPath: url.path + ".bak")
    do {
        let store = TodoStore(fileURL: url)
        store.add(title: "recover me", to: store.today())
    }
    try! FileManager.default.removeItem(at: url)
    check(FileManager.default.fileExists(atPath: backup.path), "backup remains after primary disappears")
    let recovered = TodoStore(fileURL: url)
    check(recovered.items.map(\.title) == ["recover me"], "missing primary restores from backup")
    check(FileManager.default.fileExists(atPath: url.path), "primary file is recreated")
}

test("corruptPrimaryAndBackupNeverOverwrite") {
    let url = tmpURL("double-corrupt")
    let backup = URL(fileURLWithPath: url.path + ".bak")
    let primaryBytes = Data("bad primary".utf8)
    let backupBytes = Data("bad backup".utf8)
    try! primaryBytes.write(to: url)
    try! backupBytes.write(to: backup)
    let store = TodoStore(fileURL: url)
    check(store.persistenceError != nil, "unrecoverable corruption is surfaced")
    store.add(title: "must not overwrite", to: store.today())
    check((try? Data(contentsOf: url)) == primaryBytes, "mutation does not overwrite corrupt primary")
    check((try? Data(contentsOf: backup)) == backupBytes, "mutation does not overwrite corrupt backup")
}

test("unsupportedSchemaNeverOverwrites") {
    let url = tmpURL("future-schema")
    let future = Data("{\"schemaVersion\":999,\"items\":[],\"deletions\":[]}".utf8)
    try! future.write(to: url)
    let store = TodoStore(fileURL: url)
    check(store.persistenceError?.contains("999") == true, "unsupported version is reported")
    store.add(title: "must remain memory-only", to: store.today())
    check((try? Data(contentsOf: url)) == future, "unsupported document is not overwritten")
}

// MARK: - Archive lifecycle and tombstones

test("archiveHidesButPreservesTask") {
    let store = makeStore()
    let yesterday = store.addingDays(-1, to: store.today())
    let item = store.add(title: "preserve me", to: yesterday)
    store.toggle(item.id)
    let completed = store.items(on: yesterday)[0]
    store.archive(item.id)
    check(store.items(on: yesterday).isEmpty, "archived item leaves day query")
    check(store.openCount(on: yesterday) == 0, "archived item is excluded from open count")
    check(store.items.contains { $0.id == item.id }, "archiving does not physically remove")
    let archived = store.archivedItems().first
    check(archived?.title == completed.title, "archive preserves title")
    check(archived?.day == completed.day, "archive preserves original day")
    check(archived?.isCompleted == true && archived?.completedAt != nil, "archive preserves completion")
}

test("archiveIsExcludedFromRollover") {
    let store = makeStore()
    let yesterday = store.addingDays(-1, to: store.today())
    let item = store.add(title: "archived backlog", to: yesterday)
    store.archive(item.id)
    check(store.unfinished(before: store.today()).isEmpty, "archived item is not unfinished backlog")
    check(store.rollOver(into: store.today()) == 0, "archived item is not rolled over")
}

test("archiveOrderingIsDeterministic") {
    var timestamp = Date(timeIntervalSince1970: 1_000)
    let store = TodoStore(
        localURL: tmpURL("archive-order"), iCloudURL: nil, syncEnabled: false,
        defaults: tmpDefaults(), calendar: fixedCalendar(), watch: false,
        now: { timestamp }
    )
    let first = store.add(title: "first", to: store.today())
    timestamp = Date(timeIntervalSince1970: 1_010)
    let second = store.add(title: "second", to: store.today())
    timestamp = Date(timeIntervalSince1970: 1_020)
    store.archive(first.id)
    timestamp = Date(timeIntervalSince1970: 1_030)
    store.archive(second.id)
    check(store.archivedItems().map(\.title) == ["second", "first"], "latest archived item appears first")
}

test("unarchiveAppendsAndPreservesCompletion") {
    let store = makeStore()
    let day = store.today()
    let archived = store.add(title: "restore", to: day)
    store.toggle(archived.id)
    store.archive(archived.id)
    store.add(title: "active", to: day)
    store.unarchive(archived.id)
    let restored = store.items(on: day).first { $0.id == archived.id }
    check(store.items(on: day).last?.id == archived.id, "restored task appends to original day")
    check(restored?.isCompleted == true && restored?.completedAt != nil, "restore preserves completion")
    check(restored?.day == store.dayKey(day), "restore preserves original day")
}

test("permanentDeleteRequiresArchiveAndWritesMinimalTombstone") {
    let url = tmpURL("permanent")
    let store = TodoStore(fileURL: url)
    let active = store.add(title: "protected", to: store.today())
    store.deletePermanently(active.id)
    check(store.items.contains { $0.id == active.id }, "active item cannot be permanently deleted")
    check(store.deletions.isEmpty, "rejected deletion creates no tombstone")

    store.archive(active.id)
    store.deletePermanently(active.id)
    check(store.items.contains { $0.id == active.id } == false, "archived item is physically removed")
    check(store.deletions.map(\.id) == [active.id], "permanent deletion creates tombstone")
    let json = try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    let tombstones = json["deletions"] as! [[String: Any]]
    check(Set(tombstones[0].keys) == ["id", "deletedAt"], "tombstone stores only id and deletedAt")
}

test("deleteAllArchivedPreservesActiveTasksAndPersistsTombstones") {
    let url = tmpURL("delete-all-archived")
    let store = TodoStore(fileURL: url)
    let active = store.add(title: "keep active", to: store.today())
    let first = store.add(title: "remove first", to: store.today())
    let second = store.add(title: "remove second", to: store.addingDays(-1, to: store.today()))
    store.archive(first.id)
    store.archive(second.id)

    check(store.deleteAllArchived() == 2, "bulk deletion reports the archived task count")
    check(store.archivedItems().isEmpty, "bulk deletion empties the archive")
    check(store.items.map(\.id) == [active.id], "bulk deletion preserves active tasks")
    check(Set(store.deletions.map(\.id)) == [first.id, second.id],
          "bulk deletion creates one tombstone per archived task")

    let reopened = TodoStore(fileURL: url)
    check(reopened.items.map(\.id) == [active.id], "bulk deletion survives reload")
    check(Set(reopened.deletions.map(\.id)) == [first.id, second.id],
          "bulk deletion tombstones survive reload")
}

test("deleteAllArchivedIsNoOpForEmptyArchive") {
    let store = makeStore()
    let active = store.add(title: "keep active", to: store.today())
    check(store.deleteAllArchived() == 0, "empty archive reports zero deletions")
    check(store.items.map(\.id) == [active.id], "empty archive deletion preserves active tasks")
    check(store.deletions.isEmpty, "empty archive deletion creates no tombstones")
}

test("archiveCompletedArchivesOnlyCompletedOnDay") {
    let store = makeStore()
    let today = store.today()
    let yesterday = store.addingDays(-1, to: today)
    let done = store.add(title: "done", to: today)
    store.add(title: "open", to: today)
    let other = store.add(title: "other day", to: yesterday)
    store.toggle(done.id)
    store.toggle(other.id)
    store.archiveCompleted(on: today)
    check(store.items(on: today).map(\.title) == ["open"], "only completed active task is archived")
    check(store.items(on: yesterday).map(\.title) == ["other day"], "other day is untouched")
    check(store.archivedItems().map(\.title) == ["done"], "bulk archived task appears in Archive")
}

test("archiveRestoreAndPermanentDeleteSurviveReload") {
    let url = tmpURL("archive-reload")
    let store = TodoStore(fileURL: url)
    let restore = store.add(title: "restore", to: store.today())
    let remove = store.add(title: "remove", to: store.today())
    store.archive(restore.id)
    store.archive(remove.id)
    var reopened = TodoStore(fileURL: url)
    check(Set(reopened.archivedItems().map(\.title)) == ["restore", "remove"], "archive survives reload")
    reopened.unarchive(restore.id)
    reopened.deletePermanently(remove.id)
    reopened = TodoStore(fileURL: url)
    check(reopened.items(on: reopened.today()).map(\.title) == ["restore"], "restore survives reload")
    check(reopened.items.contains { $0.id == remove.id } == false, "permanent delete survives reload")
    check(reopened.deletions.contains { $0.id == remove.id }, "tombstone survives reload")
}

// MARK: - DayKey

test("dayKeyRoundTripsCalendarBoundaries") {
    let calendar = fixedCalendar(timeZone: "America/Los_Angeles")
    let keys = [
        DayKey(year: 2026, month: 9, day: 3),
        DayKey(year: 2026, month: 1, day: 31),
        DayKey(year: 2025, month: 12, day: 31),
        DayKey(year: 2024, month: 2, day: 29),
        DayKey(year: 2026, month: 3, day: 8),
    ]
    for key in keys {
        let date = key.date(in: calendar)
        check(date.map { DayKey($0, calendar: calendar) } == key, "\(key) round-trips")
    }
    let oneDate = keys[0].date(in: calendar)!
    check(DayKey(oneDate, calendar: calendar) == DayKey(oneDate, calendar: calendar), "same date produces same key")
}

test("persistedDayKeySurvivesTimezoneChange") {
    let url = tmpURL("timezone")
    let tokyo = fixedCalendar(timeZone: "Asia/Tokyo")
    let losAngeles = fixedCalendar(timeZone: "America/Los_Angeles")
    let key = DayKey(year: 2026, month: 9, day: 3)
    let item = TodoItem(title: "fixed calendar day", day: key, sortOrder: 0,
                        createdAt: Date(timeIntervalSince1970: 1))
    writeDatabase([item], to: url)
    let tokyoStore = TodoStore(fileURL: url, calendar: tokyo)
    let laStore = TodoStore(fileURL: url, calendar: losAngeles)
    check(tokyoStore.items(on: key.date(in: tokyo)!).count == 1, "Tokyo sees September 3")
    check(laStore.items(on: key.date(in: losAngeles)!).count == 1, "Los Angeles sees September 3")
    check(tokyoStore.items.first?.day == laStore.items.first?.day, "persisted calendar date is timezone-independent")
}

// MARK: - Deterministic sync merge

test("newerLocalAndNewerCloudEditsWin") {
    let id = UUID()
    let key = DayKey(year: 2026, month: 9, day: 3)
    let older = TodoItem(id: id, title: "older", day: key, sortOrder: 0,
                         createdAt: Date(timeIntervalSince1970: 1),
                         updatedAt: Date(timeIntervalSince1970: 10))
    let newer = TodoItem(id: id, title: "newer", day: key, sortOrder: 0,
                         createdAt: Date(timeIntervalSince1970: 1),
                         updatedAt: Date(timeIntervalSince1970: 20))
    let localWins = TodoStore.merge(
        primaryItems: [newer], primaryDeletions: [],
        secondaryItems: [older], secondaryDeletions: []
    )
    let cloudWins = TodoStore.merge(
        primaryItems: [older], primaryDeletions: [],
        secondaryItems: [newer], secondaryDeletions: []
    )
    check(localWins.items.first?.title == "newer", "newer local update wins")
    check(cloudWins.items.first?.title == "newer", "newer cloud update wins")
}

test("archiveAndRestorePropagateByUpdatedAt") {
    let id = UUID()
    let key = DayKey(year: 2026, month: 9, day: 3)
    let activeOld = TodoItem(id: id, title: "task", day: key, sortOrder: 0,
                             createdAt: Date(timeIntervalSince1970: 1),
                             updatedAt: Date(timeIntervalSince1970: 10))
    let archivedNew = TodoItem(id: id, title: "task", day: key, sortOrder: 0,
                               createdAt: Date(timeIntervalSince1970: 1),
                               updatedAt: Date(timeIntervalSince1970: 20),
                               archivedAt: Date(timeIntervalSince1970: 20))
    var merged = TodoStore.merge(
        primaryItems: [activeOld], primaryDeletions: [],
        secondaryItems: [archivedNew], secondaryDeletions: []
    )
    check(merged.items.first?.isArchived == true, "newer archive propagates")

    let restoredNew = TodoItem(id: id, title: "task", day: key, sortOrder: 0,
                               createdAt: Date(timeIntervalSince1970: 1),
                               updatedAt: Date(timeIntervalSince1970: 30), archivedAt: nil)
    merged = TodoStore.merge(
        primaryItems: [archivedNew], primaryDeletions: [],
        secondaryItems: [restoredNew], secondaryDeletions: []
    )
    check(merged.items.first?.isArchived == false, "newer restore propagates")
}

test("tombstoneSuppressesOnlyStaleItem") {
    let id = UUID()
    let key = DayKey(year: 2026, month: 9, day: 3)
    let stale = TodoItem(id: id, title: "stale", day: key, sortOrder: 0,
                         createdAt: Date(timeIntervalSince1970: 1),
                         updatedAt: Date(timeIntervalSince1970: 10))
    let deletion = DeletionTombstone(id: id, deletedAt: Date(timeIntervalSince1970: 20))
    var merged = TodoStore.merge(
        primaryItems: [stale], primaryDeletions: [],
        secondaryItems: [], secondaryDeletions: [deletion]
    )
    check(merged.items.isEmpty, "newer tombstone suppresses stale task")
    check(merged.deletions == [deletion], "tombstone is retained")

    var revived = stale
    revived.title = "legitimately newer"
    revived.updatedAt = Date(timeIntervalSince1970: 30)
    merged = TodoStore.merge(
        primaryItems: [revived], primaryDeletions: [],
        secondaryItems: [], secondaryDeletions: [deletion]
    )
    check(merged.items.first?.title == "legitimately newer", "item newer than tombstone may win")
}

test("exactTimestampMergeIsOrderIndependent") {
    let id = UUID()
    let key = DayKey(year: 2026, month: 9, day: 3)
    let timestamp = Date(timeIntervalSince1970: 10)
    let a = TodoItem(id: id, title: "a", day: key, sortOrder: 0,
                     createdAt: timestamp, updatedAt: timestamp)
    let b = TodoItem(id: id, title: "b", day: key, sortOrder: 0,
                     createdAt: timestamp, updatedAt: timestamp)
    let ab = TodoStore.merge(primaryItems: [a], primaryDeletions: [], secondaryItems: [b], secondaryDeletions: [])
    let ba = TodoStore.merge(primaryItems: [b], primaryDeletions: [], secondaryItems: [a], secondaryDeletions: [])
    check(ab.items == ba.items, "exact-timestamp conflict has deterministic fallback")
}

test("enableSyncUsesUpdatedAtAndTombstones") {
    let localURL = tmpURL("merge-local")
    let cloudURL = tmpURL("merge-cloud")
    let id = UUID()
    let key = DayKey(year: 2026, month: 9, day: 3)
    let localNewer = TodoItem(
        id: id, title: "local newer", day: key, sortOrder: 0,
        createdAt: Date(timeIntervalSince1970: 1),
        updatedAt: Date(timeIntervalSince1970: 30)
    )
    let cloudOlder = TodoItem(
        id: id, title: "cloud older", day: key, sortOrder: 0,
        createdAt: Date(timeIntervalSince1970: 1),
        updatedAt: Date(timeIntervalSince1970: 20)
    )
    writeDatabase([localNewer], to: localURL)
    writeDatabase([cloudOlder], to: cloudURL)
    let store = TodoStore(
        localURL: localURL, iCloudURL: cloudURL, syncEnabled: false,
        defaults: tmpDefaults(), calendar: fixedCalendar(), watch: false
    )
    store.setSyncEnabled(true)
    check(store.items.first?.title == "local newer", "enable sync keeps newer local item")

    let deletion = DeletionTombstone(id: id, deletedAt: Date(timeIntervalSince1970: 40))
    writeDatabase([], deletions: [deletion], to: cloudURL)
    store.reloadIfChangedExternally()
    check(store.items.isEmpty, "external tombstone removes stale in-memory item")
    check(store.deletions.contains(deletion), "external tombstone is retained")
}

test("invalidAndUnsupportedExternalDocumentsAreIgnored") {
    let url = tmpURL("external-invalid")
    let store = TodoStore(fileURL: url)
    store.add(title: "keep", to: store.today())
    try! Data("partial".utf8).write(to: url)
    store.reloadIfChangedExternally()
    check(store.items.map(\.title) == ["keep"], "invalid external JSON is ignored")
    try! Data("{\"schemaVersion\":99,\"items\":[],\"deletions\":[]}".utf8).write(to: url)
    store.reloadIfChangedExternally()
    check(store.items.map(\.title) == ["keep"], "unsupported external schema is ignored")
}

test("searchIsCaseInsensitiveAndExcludesArchive") {
    let store = makeStore()
    let today = store.today()
    store.add(title: "Buy Coffee", to: today)
    let archived = store.add(title: "Coffee grinder", to: store.addingDays(-1, to: today))
    store.archive(archived.id)
    store.add(title: "Tea", to: today)
    check(store.search("coffee").map(\.title) == ["Buy Coffee"], "normal search spans active titles only")
    check(store.search("  COFFEE ").map(\.title) == ["Buy Coffee"], "search trims and ignores case")
    check(store.search("   ").isEmpty, "blank search returns no results")
}

test("archiveSearchDefaultsToAllAndFiltersOnlyArchive") {
    var timestamp = Date(timeIntervalSince1970: 100)
    let store = TodoStore(
        localURL: tmpURL("archive-search"), iCloudURL: nil, syncEnabled: false,
        defaults: tmpDefaults(), calendar: fixedCalendar(), watch: false,
        now: { timestamp }
    )
    let active = store.add(title: "Active coffee", to: store.today())
    let first = store.add(title: "Coffee grinder", to: store.today())
    let second = store.add(title: "Archived report", to: store.today())
    store.archive(first.id)
    timestamp = Date(timeIntervalSince1970: 200)
    store.archive(second.id)

    check(store.searchArchive("").map(\.title) == ["Archived report", "Coffee grinder"],
          "blank archive search returns every archived task latest first")
    check(store.searchArchive("  COFFEE ").map(\.title) == ["Coffee grinder"],
          "archive search trims and ignores case")
    check(store.searchArchive("active").isEmpty,
          "archive search never mixes in matching active tasks")
    check(store.items.contains { $0.id == active.id && !$0.isArchived },
          "archive search does not mutate active tasks")
}

test("reorderUsesVisibleCompletionSection") {
    let store = makeStore()
    let day = store.today()
    let a = store.add(title: "open a", to: day)
    let done = store.add(title: "done", to: day)
    let b = store.add(title: "open b", to: day)
    store.toggle(done.id)
    store.moveItem(b.id, before: a.id, in: day)
    let active = store.items(on: day)
    check(active.filter { !$0.isCompleted }.map(\.title) == ["open b", "open a"], "open rows reorder by ID")
    check(active.filter(\.isCompleted).map(\.title) == ["done"], "completed row is not used as a filtered index")
}

test("reorderAdvancesUpdatedAt") {
    var timestamp = Date(timeIntervalSince1970: 200)
    let store = TodoStore(
        localURL: tmpURL("reorder-updated"), iCloudURL: nil, syncEnabled: false,
        defaults: tmpDefaults(), calendar: fixedCalendar(), watch: false,
        now: { timestamp }
    )
    let a = store.add(title: "a", to: store.today())
    timestamp = timestamp.addingTimeInterval(1)
    let b = store.add(title: "b", to: store.today())
    let beforeA = store.items.first { $0.id == a.id }!.updatedAt
    let beforeB = store.items.first { $0.id == b.id }!.updatedAt
    timestamp = timestamp.addingTimeInterval(10)
    store.moveItem(b.id, before: a.id, in: store.today())
    check(store.items.first { $0.id == a.id }!.updatedAt > beforeA, "shifted peer gets updatedAt")
    check(store.items.first { $0.id == b.id }!.updatedAt > beforeB, "moved row gets updatedAt")
}

test("domainMutationsAdvanceUpdatedAt") {
    var timestamp = Date(timeIntervalSince1970: 100)
    let store = TodoStore(
        localURL: tmpURL("updated-at"), iCloudURL: nil, syncEnabled: false,
        defaults: tmpDefaults(), calendar: fixedCalendar(), watch: false,
        now: { timestamp }
    )
    let item = store.add(title: "task", to: store.today())
    var previous = item.updatedAt
    timestamp = timestamp.addingTimeInterval(10)
    store.rename(item.id, to: "renamed")
    check(store.items.first!.updatedAt > previous, "rename advances updatedAt")
    previous = store.items.first!.updatedAt
    timestamp = timestamp.addingTimeInterval(10)
    store.toggle(item.id)
    check(store.items.first!.updatedAt > previous, "toggle advances updatedAt")
    previous = store.items.first!.updatedAt
    timestamp = timestamp.addingTimeInterval(10)
    store.move(item.id, to: store.addingDays(1, to: store.today()))
    check(store.items.first!.updatedAt > previous, "move day advances updatedAt")
    previous = store.items.first!.updatedAt
    timestamp = timestamp.addingTimeInterval(10)
    store.archive(item.id)
    check(store.items.first!.updatedAt > previous, "archive advances updatedAt")
    previous = store.items.first!.updatedAt
    timestamp = timestamp.addingTimeInterval(10)
    store.unarchive(item.id)
    check(store.items.first!.updatedAt > previous, "restore advances updatedAt")
}

// MARK: - Summary

print("")
if failures == 0 {
    print("✓ All \(checks) checks passed.")
    exit(0)
} else {
    print("✗ \(failures) of \(checks) checks FAILED.")
    exit(1)
}
