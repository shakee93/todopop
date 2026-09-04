import Foundation

/// A single todo. Value type, persisted inside `TodoDatabase`.
public struct TodoItem: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var isCompleted: Bool
    public var completedAt: Date?
    /// Calendar date bucket. It deliberately contains no time-zone-dependent timestamp.
    public var day: DayKey
    /// Rank within its day. Lower sorts first. Renumbered on reorder.
    public var sortOrder: Double
    public var createdAt: Date
    /// Last domain mutation; used for deterministic Mac-to-Mac conflict resolution.
    public var updatedAt: Date
    /// `nil` means active; a timestamp means the item is visible only in Archive.
    public var archivedAt: Date?

    public var isArchived: Bool { archivedAt != nil }

    public init(
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        completedAt: Date? = nil,
        day: DayKey,
        sortOrder: Double,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        archivedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.isCompleted = isCompleted
        self.completedAt = completedAt
        self.day = day
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.archivedAt = archivedAt
    }

    /// Compatibility initializer for callers that still operate at a `Date` boundary.
    public init(
        id: UUID = UUID(),
        title: String,
        isCompleted: Bool = false,
        day: Date,
        sortOrder: Double,
        createdAt: Date = Date(),
        completedAt: Date? = nil,
        updatedAt: Date? = nil,
        archivedAt: Date? = nil,
        calendar: Calendar = .current
    ) {
        self.init(
            id: id,
            title: title,
            isCompleted: isCompleted,
            completedAt: completedAt,
            day: DayKey(day, calendar: calendar),
            sortOrder: sortOrder,
            createdAt: createdAt,
            updatedAt: updatedAt,
            archivedAt: archivedAt
        )
    }
}
