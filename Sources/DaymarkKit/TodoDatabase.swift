import Foundation

/// Minimal metadata that prevents a stale synced copy from resurrecting a permanently
/// deleted task. User content is intentionally never stored in a tombstone.
public struct DeletionTombstone: Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let deletedAt: Date

    public init(id: UUID, deletedAt: Date) {
        self.id = id
        self.deletedAt = deletedAt
    }
}

/// Current on-disk document. Schema changes are handled explicitly by `TodoStore`.
struct TodoDatabase: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 2

    var schemaVersion: Int
    var items: [TodoItem]
    var deletions: [DeletionTombstone]

    init(
        schemaVersion: Int = currentSchemaVersion,
        items: [TodoItem],
        deletions: [DeletionTombstone] = []
    ) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.deletions = deletions
    }
}

/// The unversioned v0 item written by Daymark 1.0.
struct LegacyTodoItem: Codable {
    var id: UUID
    var title: String
    var isCompleted: Bool
    var day: Date
    var sortOrder: Double
    var createdAt: Date
    var completedAt: Date?
}

/// Transitional schema supported explicitly so versioned Date-based documents can migrate
/// safely if one was produced during development.
struct TodoDatabaseV1: Codable {
    var schemaVersion: Int
    var items: [TodoItemV1]
    var deletions: [DeletionTombstone]?
}

struct TodoItemV1: Codable {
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
