import Foundation
import Observation
import OSLog

/// Observable, versioned JSON-backed store of todos grouped by calendar day.
///
/// Persistence lives in one of two files:
///   • local  — `~/Library/Application Support/Daymark/todos.json`
///   • iCloud — `~/Library/Mobile Documents/com~apple~CloudDocs/Daymark/todos.json`
///
/// The store is the single owner of domain mutations, migration, backup/recovery, archive,
/// tombstones, and file-based iCloud reconciliation. UI code never touches storage directly.
@MainActor
@Observable
public final class TodoStore {
    public private(set) var items: [TodoItem] = []
    public private(set) var deletions: [DeletionTombstone] = []
    public private(set) var persistenceError: String?

    /// Whether the iCloud file is the active store. Always false when iCloud is unavailable.
    public private(set) var syncEnabled: Bool
    /// True when an iCloud Drive location exists to sync into.
    public let iCloudAvailable: Bool

    @ObservationIgnored private let localURL: URL
    @ObservationIgnored private let iCloudURL: URL?
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let watchEnabled: Bool
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let logger = Logger(
        subsystem: "com.shakeeb.daymark",
        category: "persistence"
    )

    @ObservationIgnored private var persistenceWriteBlocked = false
    /// The bytes last written or accepted from the active file, used to ignore self-writes.
    @ObservationIgnored private var lastWritten: Data?
    @ObservationIgnored private var source: DispatchSourceFileSystemObject?

    // Cached formatters are used on every header/archive render.
    @ObservationIgnored private lazy var weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = calendar.locale ?? .current
        formatter.setLocalizedDateFormatFromTemplate("EEEE")
        return formatter
    }()
    @ObservationIgnored private lazy var longDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = calendar.locale ?? .current
        formatter.setLocalizedDateFormatFromTemplate("MMMd yyyy")
        return formatter
    }()
    @ObservationIgnored private lazy var archivedDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = calendar.locale ?? .current
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter
    }()

    static let syncDefaultsKey = "iCloudSyncEnabled"

    // MARK: - Init

    /// Designated initializer. `syncEnabled == nil` reads the persisted preference,
    /// defaulting to on when iCloud Drive is available.
    public init(
        localURL: URL?,
        iCloudURL: URL?,
        syncEnabled: Bool?,
        defaults: UserDefaults,
        calendar: Calendar,
        watch: Bool,
        now: @escaping () -> Date = Date.init
    ) {
        self.localURL = localURL ?? Self.defaultLocalURL()
        self.iCloudURL = iCloudURL
        self.iCloudAvailable = iCloudURL != nil
        self.defaults = defaults
        self.calendar = calendar
        self.watchEnabled = watch
        self.now = now

        let stored = defaults.object(forKey: Self.syncDefaultsKey) as? Bool
        let requested = syncEnabled ?? stored ?? iCloudAvailable
        self.syncEnabled = requested && iCloudAvailable

        if self.syncEnabled, let iCloudURL {
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: iCloudURL)
            } catch {
                logger.info("iCloud download nudge was unavailable: \(error.localizedDescription, privacy: .public)")
            }
        }

        seedActiveIfNeeded()
        loadFromActive()
        startWatcher()
    }

    public convenience init(defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.init(
            localURL: nil,
            iCloudURL: Self.defaultiCloudURL(),
            syncEnabled: nil,
            defaults: defaults,
            calendar: calendar,
            watch: true
        )
    }

    public convenience init(fileURL: URL, calendar: Calendar = .current) {
        self.init(
            localURL: fileURL,
            iCloudURL: nil,
            syncEnabled: false,
            defaults: .standard,
            calendar: calendar,
            watch: false
        )
    }

    deinit { source?.cancel() }

    // MARK: - Day helpers

    public func dayKey(_ date: Date) -> DayKey { DayKey(date, calendar: calendar) }

    public func date(for key: DayKey) -> Date? { key.date(in: calendar) }

    public func today() -> Date { calendar.startOfDay(for: now()) }

    public func addingDays(_ count: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: count, to: calendar.startOfDay(for: date))
            ?? calendar.startOfDay(for: date)
    }

    public func relativeTitle(for day: Date) -> String {
        let normalized = calendar.startOfDay(for: day)
        let diff = calendar.dateComponents([.day], from: today(), to: normalized).day ?? 0
        switch diff {
        case 0: return "Today"
        case -1: return "Yesterday"
        case 1: return "Tomorrow"
        default: return weekdayFormatter.string(from: normalized)
        }
    }

    public func subtitle(for day: Date) -> String {
        longDateFormatter.string(from: calendar.startOfDay(for: day))
    }

    public func archivedSubtitle(for date: Date) -> String {
        archivedDateFormatter.string(from: date)
    }

    // MARK: - Queries

    /// Active todos for a day, ordered deterministically.
    public func items(on day: Date) -> [TodoItem] {
        let key = dayKey(day)
        return items.filter { $0.day == key && !$0.isArchived }.sorted(by: Self.ordered)
    }

    public static func ordered(_ lhs: TodoItem, _ rhs: TodoItem) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    public func openCount(on day: Date) -> Int {
        let key = dayKey(day)
        return items.filter { $0.day == key && !$0.isArchived && !$0.isCompleted }.count
    }

    public func unfinished(on day: Date) -> [TodoItem] {
        items(on: day).filter { !$0.isCompleted }
    }

    public func unfinished(before day: Date) -> [TodoItem] {
        let key = dayKey(day)
        return items.filter { $0.day < key && !$0.isArchived && !$0.isCompleted }
            .sorted {
                if $0.day != $1.day { return $0.day < $1.day }
                return Self.ordered($0, $1)
            }
    }

    public func archivedItems() -> [TodoItem] {
        items.filter(\.isArchived).sorted {
            let lhsArchived = $0.archivedAt ?? .distantPast
            let rhsArchived = $1.archivedAt ?? .distantPast
            if lhsArchived != rhsArchived { return lhsArchived > rhsArchived }
            if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    public func search(_ query: String) -> [TodoItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return items.filter {
            !$0.isArchived && $0.title.localizedCaseInsensitiveContains(trimmed)
        }.sorted {
            if $0.day != $1.day { return $0.day > $1.day }
            return Self.ordered($0, $1)
        }
    }

    /// Archive search preserves the archive's latest-first order. A blank query intentionally
    /// returns the full archive because Archive is also a browsing screen.
    public func searchArchive(_ query: String) -> [TodoItem] {
        let archived = archivedItems()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return archived }
        return archived.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    // MARK: - Mutations

    @discardableResult
    public func add(title: String, to day: Date) -> TodoItem {
        let key = dayKey(day)
        let nextOrder = (items.filter { $0.day == key && !$0.isArchived }
            .map(\.sortOrder).max() ?? -1) + 1
        let timestamp = now()
        let item = TodoItem(
            title: title,
            day: key,
            sortOrder: nextOrder,
            createdAt: timestamp,
            updatedAt: timestamp
        )
        items.append(item)
        save()
        return item
    }

    public func toggle(_ id: UUID) {
        guard let index = activeIndex(id) else { return }
        items[index].isCompleted.toggle()
        let timestamp = mutationTimestamp(after: items[index].updatedAt)
        items[index].completedAt = items[index].isCompleted ? timestamp : nil
        items[index].updatedAt = timestamp
        save()
    }

    public func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = activeIndex(id) else { return }
        guard items[index].title != trimmed else { return }
        items[index].title = trimmed
        items[index].updatedAt = mutationTimestamp(after: items[index].updatedAt)
        save()
    }

    /// Compatibility alias: active-list deletion now means archive.
    public func delete(_ id: UUID) { archive(id) }

    public func archive(_ id: UUID) {
        guard let index = activeIndex(id) else { return }
        let timestamp = mutationTimestamp(after: items[index].updatedAt)
        items[index].archivedAt = timestamp
        items[index].updatedAt = timestamp
        save()
    }

    public func unarchive(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id && $0.isArchived }) else {
            return
        }
        let day = items[index].day
        let nextOrder = (items.filter { $0.day == day && !$0.isArchived }
            .map(\.sortOrder).max() ?? -1) + 1
        let timestamp = mutationTimestamp(after: items[index].updatedAt)
        items[index].archivedAt = nil
        items[index].sortOrder = nextOrder
        items[index].updatedAt = timestamp
        save()
    }

    public func deletePermanently(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id && $0.isArchived }) else {
            return
        }
        let item = items[index]
        items.remove(at: index)
        recordDeletion(of: item)
        save()
    }

    /// Permanently removes every archived task in one store mutation and one persistence write.
    /// A tombstone per task prevents stale iCloud copies from resurrecting deleted content.
    @discardableResult
    public func deleteAllArchived() -> Int {
        let archived = items.filter(\.isArchived)
        guard !archived.isEmpty else { return 0 }

        let archivedIDs = Set(archived.map(\.id))
        items.removeAll { archivedIDs.contains($0.id) }
        for item in archived {
            recordDeletion(of: item)
        }
        save()
        return archived.count
    }

    public func archiveCompleted(on day: Date) {
        let key = dayKey(day)
        let matching = items.indices.filter {
            items[$0].day == key && !items[$0].isArchived && items[$0].isCompleted
        }
        guard !matching.isEmpty else { return }
        for index in matching {
            let timestamp = mutationTimestamp(after: items[index].updatedAt)
            items[index].archivedAt = timestamp
            items[index].updatedAt = timestamp
        }
        save()
    }

    /// Compatibility alias retained for callers of the v1 API.
    public func clearCompleted(on day: Date) { archiveCompleted(on: day) }

    public func move(_ id: UUID, to day: Date) {
        guard let index = activeIndex(id) else { return }
        let key = dayKey(day)
        let nextOrder = (items.filter { $0.day == key && !$0.isArchived }
            .map(\.sortOrder).max() ?? -1) + 1
        guard items[index].day != key || items[index].sortOrder != nextOrder else { return }
        items[index].day = key
        items[index].sortOrder = nextOrder
        items[index].updatedAt = mutationTimestamp(after: items[index].updatedAt)
        save()
    }

    /// Legacy `IndexSet` API retained for source compatibility. Production UI uses IDs.
    public func reorder(in day: Date, fromOffsets source: IndexSet, toOffset destination: Int) {
        var dayItems = items(on: day)
        let valid = source.filter { $0 >= 0 && $0 < dayItems.count }
        guard !valid.isEmpty else { return }
        let moving = valid.sorted().map { dayItems[$0] }
        for index in valid.sorted(by: >) { dayItems.remove(at: index) }
        let removedBefore = valid.filter { $0 < destination }.count
        let insertion = min(max(destination - removedBefore, 0), dayItems.count)
        dayItems.insert(contentsOf: moving, at: insertion)
        renumber(dayItems)
        save()
    }

    /// ID-based reorder within the moving item's visible open/completed section.
    /// `targetID == nil` places the item at the end of that section.
    public func moveItem(_ id: UUID, before targetID: UUID?, in day: Date) {
        guard targetID != id else { return }
        let key = dayKey(day)
        guard let item = items.first(where: { $0.id == id && !$0.isArchived && $0.day == key })
        else { return }

        var peers = items.filter {
            $0.day == key && !$0.isArchived && $0.isCompleted == item.isCompleted
        }.sorted(by: Self.ordered)
        guard let source = peers.firstIndex(where: { $0.id == id }) else { return }
        let originalIDs = peers.map(\.id)
        let moving = peers.remove(at: source)

        let insertion: Int
        if let targetID, let target = peers.firstIndex(where: { $0.id == targetID }) {
            insertion = target
        } else {
            insertion = peers.endIndex
        }
        peers.insert(moving, at: insertion)

        guard peers.map(\.id) != originalIDs else { return }
        renumber(peers)
        save()
    }

    /// Index-based compatibility helper; indexing is scoped to the item's visible section.
    public func moveItem(_ id: UUID, toIndex targetIndex: Int, in day: Date) {
        let key = dayKey(day)
        guard let item = items.first(where: { $0.id == id && !$0.isArchived && $0.day == key })
        else { return }
        var peers = items.filter {
            $0.day == key && !$0.isArchived && $0.isCompleted == item.isCompleted
        }.sorted(by: Self.ordered)
        guard let source = peers.firstIndex(where: { $0.id == id }), peers.count > 1 else {
            return
        }
        let clamped = min(max(targetIndex, 0), peers.count - 1)
        guard clamped != source else { return }
        let moving = peers.remove(at: source)
        peers.insert(moving, at: min(clamped, peers.count))
        renumber(peers)
        save()
    }

    public func indexInDay(_ id: UUID) -> Int? {
        guard let item = items.first(where: { $0.id == id && !$0.isArchived }),
              let day = date(for: item.day) else { return nil }
        return items(on: day).filter { $0.isCompleted == item.isCompleted }
            .firstIndex { $0.id == id }
    }

    @discardableResult
    public func rollOver(into day: Date) -> Int {
        let key = dayKey(day)
        let moving = unfinished(before: day)
        var order = items.filter { $0.day == key && !$0.isArchived }
            .map(\.sortOrder).max() ?? -1
        for item in moving {
            guard let index = activeIndex(item.id) else { continue }
            order += 1
            items[index].day = key
            items[index].sortOrder = order
            items[index].updatedAt = mutationTimestamp(after: items[index].updatedAt)
        }
        if !moving.isEmpty { save() }
        return moving.count
    }

    private func activeIndex(_ id: UUID) -> Int? {
        items.firstIndex { $0.id == id && !$0.isArchived }
    }

    private func renumber(_ orderedItems: [TodoItem]) {
        for (order, item) in orderedItems.enumerated() {
            guard let index = items.firstIndex(where: { $0.id == item.id }),
                  items[index].sortOrder != Double(order) else { continue }
            items[index].sortOrder = Double(order)
            items[index].updatedAt = mutationTimestamp(after: items[index].updatedAt)
        }
    }

    private func mutationTimestamp(after timestamp: Date) -> Date {
        let candidate = now()
        return candidate > timestamp ? candidate : timestamp.addingTimeInterval(0.000_001)
    }

    private func recordDeletion(of item: TodoItem) {
        let existingIndex = deletions.firstIndex { $0.id == item.id }
        let previousDeletion = existingIndex.map { deletions[$0].deletedAt } ?? .distantPast
        let deletedAt = mutationTimestamp(after: max(item.updatedAt, previousDeletion))
        let tombstone = DeletionTombstone(id: item.id, deletedAt: deletedAt)
        if let existingIndex {
            deletions[existingIndex] = tombstone
        } else {
            deletions.append(tombstone)
        }
    }

    // MARK: - iCloud sync

    public func setSyncEnabled(_ enabled: Bool) {
        guard iCloudAvailable, let iCloudURL, enabled != syncEnabled else { return }
        guard !persistenceWriteBlocked else {
            persistenceError = "Resolve the Daymark storage error before changing sync."
            logger.error("Blocked a sync mode change while Daymark storage is write-protected")
            return
        }
        stopWatcher()
        defer { startWatcher() }

        if enabled {
            let cloud: TodoDatabase
            if FileManager.default.fileExists(atPath: iCloudURL.path) {
                do {
                    cloud = try decodeDocument(Data(contentsOf: iCloudURL)).database
                } catch {
                    reportFailure("Cannot enable iCloud sync because its database is invalid", error)
                    return
                }
            } else {
                cloud = TodoDatabase(items: [], deletions: [])
            }

            let merged = Self.mergeDatabases(currentDatabase(), cloud)
            guard let data = writeDatabase(merged, to: iCloudURL) else { return }
            apply(merged)
            syncEnabled = true
            defaults.set(true, forKey: Self.syncDefaultsKey)
            lastWritten = data
        } else {
            let database = currentDatabase()
            guard let data = writeDatabase(database, to: localURL) else { return }
            syncEnabled = false
            defaults.set(false, forKey: Self.syncDefaultsKey)
            lastWritten = data
        }
    }

    /// Accept a valid externally-written document, including a legitimate empty database.
    /// Corrupt, partial, or unsupported documents never replace the last known-good state.
    public func reloadIfChangedExternally() {
        let data: Data
        do {
            data = try Data(contentsOf: activeURL)
        } catch {
            reportFailure("Failed to read an external Daymark database change", error)
            return
        }
        if data == lastWritten { return }

        do {
            let decoded = try decodeDocument(data)
            let merged = Self.mergeDatabases(currentDatabase(), decoded.database)
            apply(merged)
            persistenceWriteBlocked = false
            if decoded.needsMigration {
                guard let migrated = writeDatabase(merged, to: activeURL) else { return }
                lastWritten = migrated
            } else if merged != decoded.database {
                guard let reconciled = writeDatabase(merged, to: activeURL) else { return }
                lastWritten = reconciled
            } else {
                lastWritten = data
                persistenceError = nil
            }
        } catch {
            reportFailure("Ignored an invalid external Daymark database change", error)
        }
    }

    public func reloadFromDisk() { loadFromActive() }

    /// Compatibility API. Conflicts now resolve by `updatedAt`, with a deterministic tie.
    public static func union(primary: [TodoItem], secondary: [TodoItem]) -> [TodoItem] {
        merge(
            primaryItems: primary,
            primaryDeletions: [],
            secondaryItems: secondary,
            secondaryDeletions: []
        ).items
    }

    public static func merge(
        primaryItems: [TodoItem],
        primaryDeletions: [DeletionTombstone],
        secondaryItems: [TodoItem],
        secondaryDeletions: [DeletionTombstone]
    ) -> (items: [TodoItem], deletions: [DeletionTombstone]) {
        let database = mergeDatabases(
            TodoDatabase(items: primaryItems, deletions: primaryDeletions),
            TodoDatabase(items: secondaryItems, deletions: secondaryDeletions)
        )
        return (database.items, database.deletions)
    }

    private static func mergeDatabases(_ lhs: TodoDatabase, _ rhs: TodoDatabase) -> TodoDatabase {
        var itemByID: [UUID: TodoItem] = [:]
        for item in lhs.items + rhs.items {
            guard let existing = itemByID[item.id] else {
                itemByID[item.id] = item
                continue
            }
            itemByID[item.id] = preferredItem(existing, item)
        }

        var deletionByID: [UUID: DeletionTombstone] = [:]
        for deletion in lhs.deletions + rhs.deletions {
            if let existing = deletionByID[deletion.id], existing.deletedAt >= deletion.deletedAt {
                continue
            }
            deletionByID[deletion.id] = deletion
        }

        let survivingItems = itemByID.values.filter { item in
            guard let deletion = deletionByID[item.id] else { return true }
            // Deletion wins an exact timestamp tie: it is the safer deterministic outcome.
            return item.updatedAt > deletion.deletedAt
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        let mergedDeletions = deletionByID.values.sorted { $0.id.uuidString < $1.id.uuidString }
        return TodoDatabase(items: survivingItems, deletions: mergedDeletions)
    }

    private static func preferredItem(_ lhs: TodoItem, _ rhs: TodoItem) -> TodoItem {
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt ? lhs : rhs }
        let lhsData = canonicalData(lhs)
        let rhsData = canonicalData(rhs)
        return lhsData.lexicographicallyPrecedes(rhsData) ? rhs : lhs
    }

    private static func canonicalData<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)) ?? Data()
    }

    // MARK: - Persistence

    @ObservationIgnored private var activeURL: URL {
        syncEnabled ? (iCloudURL ?? localURL) : localURL
    }

    static func defaultLocalURL() -> URL {
        applicationSupportURL(applicationName: "Daymark")
    }

    private static func applicationSupportURL(applicationName: String) -> URL {
        let fileManager = FileManager.default
        let base = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )) ?? fileManager.temporaryDirectory
        return base.appendingPathComponent(applicationName, isDirectory: true)
            .appendingPathComponent("todos.json")
    }

    static func defaultiCloudURL() -> URL? {
        iCloudURL(applicationName: "Daymark")
    }

    private static func iCloudURL(applicationName: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let cloud = home.appendingPathComponent(
            "Library/Mobile Documents/com~apple~CloudDocs",
            isDirectory: true
        )
        guard FileManager.default.fileExists(atPath: cloud.path) else { return nil }
        return cloud.appendingPathComponent(applicationName, isDirectory: true)
            .appendingPathComponent("todos.json")
    }

    private static func backupURL(for url: URL) -> URL {
        URL(fileURLWithPath: url.path + ".bak")
    }

    private func currentDatabase() -> TodoDatabase {
        TodoDatabase(items: items, deletions: deletions)
    }

    private func apply(_ database: TodoDatabase) {
        let normalized = Self.mergeDatabases(database, TodoDatabase(items: []))
        items = normalized.items
        deletions = normalized.deletions
    }

    private func seedActiveIfNeeded() {
        let target = activeURL
        do {
            try ensureParentDirectory(for: target)
        } catch {
            reportFailure("Failed to prepare the Daymark storage directory", error)
            return
        }
        guard !FileManager.default.fileExists(atPath: target.path) else { return }

        let inactive = target == localURL ? iCloudURL : localURL
        guard let inactive, FileManager.default.fileExists(atPath: inactive.path) else { return }
        do {
            let data = try Data(contentsOf: inactive)
            _ = try decodeDocument(data)
            try data.write(to: target, options: .atomic)
        } catch {
            logger.error("Skipped invalid Daymark seed data: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func loadFromActive() {
        let primary = activeURL
        guard FileManager.default.fileExists(atPath: primary.path) else {
            if FileManager.default.fileExists(atPath: Self.backupURL(for: primary).path) {
                let missing = NSError(
                    domain: NSCocoaErrorDomain,
                    code: NSFileNoSuchFileError,
                    userInfo: [NSFilePathErrorKey: primary.path]
                )
                recoverFromBackup(primaryError: missing, preservePrimary: false)
            } else {
                persistenceWriteBlocked = false
            }
            return
        }

        do {
            let data = try Data(contentsOf: primary)
            let decoded = try decodeDocument(data)
            apply(decoded.database)
            persistenceWriteBlocked = false
            if decoded.needsMigration {
                if let migrated = writeDatabase(decoded.database, to: primary) {
                    lastWritten = migrated
                }
            } else {
                lastWritten = data
                persistenceError = nil
            }
        } catch DocumentError.unsupportedSchema(let version) {
            persistenceWriteBlocked = true
            persistenceError = "Daymark database schema \(version) is newer than this app. Changes are not being saved."
            logger.error("Refused to overwrite unsupported Daymark database schema \(version)")
        } catch {
            recoverFromBackup(primaryError: error)
        }
    }

    private func recoverFromBackup(primaryError: Error, preservePrimary: Bool = true) {
        let primary = activeURL
        let backup = Self.backupURL(for: primary)
        do {
            let backupData = try Data(contentsOf: backup)
            let decoded = try decodeDocument(backupData)
            if preservePrimary {
                let primaryData = try Data(contentsOf: primary)
                try preserveCorruptPrimary(primaryData, at: primary)
            }

            apply(decoded.database)
            persistenceWriteBlocked = false
            guard let restored = writeDatabase(
                decoded.database,
                to: primary,
                backupExisting: false
            ) else {
                persistenceWriteBlocked = true
                return
            }
            lastWritten = restored
            persistenceError = "Daymark recovered your tasks from a backup."
            logger.error("Recovered the Daymark database from its last known-good backup")
        } catch {
            persistenceWriteBlocked = true
            persistenceError = "Daymark could not read its database or backup. Changes are not being saved."
            logger.error(
                "Daymark storage is unrecoverable; primary error: \(primaryError.localizedDescription, privacy: .public); backup error: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private func preserveCorruptPrimary(_ data: Data, at primary: URL) throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = formatter.string(from: now()).replacingOccurrences(of: ":", with: "-")
        let base = primary.deletingPathExtension().lastPathComponent
        let directory = primary.deletingLastPathComponent()
        var destination = directory.appendingPathComponent("\(base).corrupt-\(stamp).json")
        var suffix = 1
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent(
                "\(base).corrupt-\(stamp)-\(suffix).json"
            )
            suffix += 1
        }
        try data.write(to: destination, options: .atomic)
    }

    private struct DecodedDocument {
        let database: TodoDatabase
        let needsMigration: Bool
    }

    private struct SchemaHeader: Decodable { let schemaVersion: Int }

    private enum DocumentError: LocalizedError {
        case corrupt
        case unsupportedSchema(Int)
        case invalidDay

        var errorDescription: String? {
            switch self {
            case .corrupt: return "The Daymark database is not valid JSON."
            case .unsupportedSchema(let version):
                return "Daymark database schema \(version) is not supported."
            case .invalidDay: return "The Daymark database contains an invalid calendar day."
            }
        }
    }

    private func decodeDocument(_ data: Data) throws -> DecodedDocument {
        let decoder = JSONDecoder()

        if let header = try? decoder.decode(SchemaHeader.self, from: data) {
            switch header.schemaVersion {
            case TodoDatabase.currentSchemaVersion:
                let database = try decoder.decode(TodoDatabase.self, from: data)
                try validate(database)
                return DecodedDocument(database: database, needsMigration: false)
            case 1:
                let old = try decoder.decode(TodoDatabaseV1.self, from: data)
                let migrated = TodoDatabase(
                    items: old.items.map { item in
                        TodoItem(
                            id: item.id,
                            title: item.title,
                            isCompleted: item.isCompleted,
                            completedAt: item.completedAt,
                            day: dayKey(item.day),
                            sortOrder: item.sortOrder,
                            createdAt: item.createdAt,
                            updatedAt: item.updatedAt ?? item.createdAt,
                            archivedAt: item.archivedAt
                        )
                    },
                    deletions: old.deletions ?? []
                )
                try validate(migrated)
                return DecodedDocument(database: migrated, needsMigration: true)
            default:
                throw DocumentError.unsupportedSchema(header.schemaVersion)
            }
        }

        if let legacy = try? decoder.decode([LegacyTodoItem].self, from: data) {
            let migrated = TodoDatabase(items: legacy.map { item in
                TodoItem(
                    id: item.id,
                    title: item.title,
                    isCompleted: item.isCompleted,
                    completedAt: item.completedAt,
                    day: dayKey(item.day),
                    sortOrder: item.sortOrder,
                    createdAt: item.createdAt,
                    updatedAt: item.createdAt
                )
            })
            try validate(migrated)
            return DecodedDocument(database: migrated, needsMigration: true)
        }
        throw DocumentError.corrupt
    }

    private func validate(_ database: TodoDatabase) throws {
        guard database.schemaVersion == TodoDatabase.currentSchemaVersion else {
            throw DocumentError.unsupportedSchema(database.schemaVersion)
        }
        guard database.items.allSatisfy({ $0.day.date(in: calendar) != nil }) else {
            throw DocumentError.invalidDay
        }
    }

    @discardableResult
    private func writeDatabase(
        _ database: TodoDatabase,
        to url: URL,
        backupExisting: Bool = true
    ) -> Data? {
        do {
            try ensureParentDirectory(for: url)
            let data = try encode(database)
            let fileManager = FileManager.default
            let backup = Self.backupURL(for: url)
            let existed = fileManager.fileExists(atPath: url.path)

            if backupExisting && existed {
                let existing = try Data(contentsOf: url)
                _ = try decodeDocument(existing)
                try existing.write(to: backup, options: .atomic)
            }

            try data.write(to: url, options: .atomic)
            if !fileManager.fileExists(atPath: backup.path) {
                try data.write(to: backup, options: .atomic)
            }
            if url == activeURL { lastWritten = data }
            persistenceWriteBlocked = false
            persistenceError = nil
            return data
        } catch {
            reportFailure("Failed to save the Daymark database", error)
            return nil
        }
    }

    private func encode(_ database: TodoDatabase) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(database)
    }

    private func ensureParentDirectory(for url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    private func save() {
        guard !persistenceWriteBlocked else {
            persistenceError = "Daymark storage is write-protected after a recovery failure. Changes are not being saved."
            logger.error("Blocked a save to protect unreadable Daymark storage")
            return
        }
        _ = writeDatabase(currentDatabase(), to: activeURL)
    }

    private func reportFailure(_ context: String, _ error: Error) {
        persistenceError = error.localizedDescription
        logger.error("\(context, privacy: .public): \(error.localizedDescription, privacy: .public)")
    }

    // MARK: - File watcher

    private func startWatcher() {
        guard watchEnabled else { return }
        let directory = activeURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            reportFailure("Failed to prepare the watched Daymark storage directory", error)
            return
        }

        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else {
            let error = NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            reportFailure("Failed to watch the Daymark storage directory", error)
            return
        }

        let dispatchSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: DispatchQueue.global(qos: .utility)
        )
        let eventHandler: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.reloadIfChangedExternally() }
        }
        let descriptorToClose = descriptor
        let cancelHandler: @Sendable () -> Void = { close(descriptorToClose) }
        dispatchSource.setEventHandler(handler: eventHandler)
        dispatchSource.setCancelHandler(handler: cancelHandler)
        source = dispatchSource
        dispatchSource.resume()
    }

    private func stopWatcher() {
        source?.cancel()
        source = nil
    }
}
