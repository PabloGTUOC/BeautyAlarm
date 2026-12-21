import Foundation

/// D11. `scheduled` recurs on weekdays; `tracked` is measured by days elapsed.
public enum RoutineKind: String, Codable, Sendable, CaseIterable { case scheduled, tracked }

/// A display bucket only. It never triggers a reminder; `reminderMinute` does.
public enum TimePeriod: String, Codable, Sendable, CaseIterable { case morning, night }

/// The absence of a log means pending (D6).
public enum LogStatus: String, Codable, Sendable { case completed, skipped }

public enum TrackerStatus: Sendable { case waiting, due, overdue }

/// What the rules need to know about a routine, detached from how it is stored.
public struct RoutineInfo: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: RoutineKind
    /// ISO weekdays. Ignored when tracked.
    public var daysOfWeek: Set<Int>
    public var period: TimePeriod
    /// Days between occurrences. Ignored when scheduled.
    public var targetInterval: Int
    public var startDay: LocalDay?
    public var endDay: LocalDay?
    /// Minutes after local midnight. Nil means no reminder.
    public var reminderMinute: Int?
    public var isActive: Bool

    public init(
        id: UUID = UUID(), name: String, kind: RoutineKind = .scheduled,
        daysOfWeek: Set<Int> = Set(1...7), period: TimePeriod = .morning,
        targetInterval: Int = 35, startDay: LocalDay? = nil, endDay: LocalDay? = nil,
        reminderMinute: Int? = nil, isActive: Bool = true
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.daysOfWeek = daysOfWeek
        self.period = period
        self.targetInterval = targetInterval
        self.startDay = startDay
        self.endDay = endDay
        self.reminderMinute = reminderMinute
        self.isActive = isActive
    }

    /// Whether this is due on a local date. A tracked routine never is (D11);
    /// use `History.tracker` for those.
    public func isDue(on day: LocalDay) -> Bool {
        guard isActive, kind == .scheduled else { return false }
        if let startDay, day < startDay { return false }
        if let endDay, day > endDay { return false }
        return daysOfWeek.contains(day.isoWeekday)
    }
}

public struct LogInfo: Hashable, Codable, Sendable {
    public var routineID: UUID
    public var day: LocalDay
    public var status: LogStatus

    public init(routineID: UUID, day: LocalDay, status: LogStatus) {
        self.routineID = routineID
        self.day = day
        self.status = status
    }
}
