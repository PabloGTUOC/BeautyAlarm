import Foundation

public struct TrackerState: Equatable, Sendable {
    public var lastCompleted: LocalDay?
    public var daysSince: Int?
    public var status: TrackerStatus

    public init(lastCompleted: LocalDay?, daysSince: Int?, status: TrackerStatus) {
        self.lastCompleted = lastCompleted
        self.daysSince = daysSince
        self.status = status
    }
}

public struct Streak: Equatable, Sendable {
    public var current: Int
    public var longest: Int

    public init(current: Int, longest: Int) {
        self.current = current
        self.longest = longest
    }
}

public struct DaySummary: Equatable, Sendable {
    public var day: LocalDay
    public var due: Int
    public var completed: Int
    public var skipped: Int

    /// Heatmap step. 0 means nothing was due, which is not a low score and must
    /// not look like one.
    public var level: Int {
        if due == 0 { return 0 }
        if completed == 0 { return 1 }
        if completed * 2 < due { return 2 }
        return completed < due ? 3 : 4
    }
}

public struct Adherence: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var due: Int
    public var completed: Int

    public var ratio: Double { Double(completed) / Double(due) }
}

/// Routines and logs, indexed once, with every derived figure the app shows.
public struct History {
    public let routines: [RoutineInfo]
    private let byDay: [LocalDay: [UUID: LogStatus]]

    public init(routines: [RoutineInfo], logs: [LogInfo]) {
        self.routines = routines
        var byDay: [LocalDay: [UUID: LogStatus]] = [:]
        for log in logs { byDay[log.day, default: [:]][log.routineID] = log.status }
        self.byDay = byDay
    }

    public func status(of id: UUID, on day: LocalDay) -> LogStatus? { byDay[day]?[id] }

    public func due(on day: LocalDay) -> [RoutineInfo] { routines.filter { $0.isDue(on: day) } }

    /// Elapsed-time state of a tracked routine (D11). The day the target is
    /// reached is due; overdue starts the day after. With no completed log and no
    /// start day there is no baseline, so no number is claimed.
    public func tracker(_ routine: RoutineInfo, on today: LocalDay) -> TrackerState {
        let last = byDay.filter { $0.value[routine.id] == .completed }.keys.max()
        guard let baseline = last ?? routine.startDay else {
            return TrackerState(lastCompleted: nil, daysSince: nil, status: .waiting)
        }
        let days = today - baseline
        let target = routine.targetInterval
        let status: TrackerStatus = days < target ? .waiting : days == target ? .due : .overdue
        return TrackerState(lastCompleted: last, daysSince: days, status: status)
    }

    private enum DayState { case neutral, complete, broken }

    private func state(_ day: LocalDay) -> DayState {
        let due = due(on: day)
        if due.isEmpty { return .neutral }
        return due.allSatisfy { status(of: $0.id, on: day) == .completed } ? .complete : .broken
    }

    /// Consecutive days on which everything due was completed (D7). Days with
    /// nothing due are neutral, a skip breaks the run, and an unfinished today
    /// neither extends nor breaks it. Tracked routines never count (D12): `isDue`
    /// excludes them.
    public func streak(today: LocalDay) -> Streak {
        guard let earliest = byDay.keys.min(), earliest <= today else {
            return Streak(current: 0, longest: 0)
        }
        var run = 0
        var longest = 0
        var day = earliest
        while day <= today {
            switch state(day) {
            case .complete: run += 1
            case .neutral: break
            case .broken:
                let skipped = byDay[day]?.values.contains(.skipped) ?? false
                if day != today || skipped { run = 0 }
            }
            longest = max(longest, run)
            day = day + 1
        }
        return Streak(current: run, longest: longest)
    }

    /// Counted over what was due that day, so it agrees with the streak.
    public func summary(of day: LocalDay) -> DaySummary {
        let statuses = due(on: day).map { status(of: $0.id, on: day) }
        return DaySummary(
            day: day, due: statuses.count,
            completed: statuses.filter { $0 == .completed }.count,
            skipped: statuses.filter { $0 == .skipped }.count)
    }

    /// Completed out of due per routine over the last `days` days, worst first.
    public func adherence(days: Int, today: LocalDay) -> [Adherence] {
        routines.compactMap { routine in
            let due = (0..<days).map { today - $0 }.filter { routine.isDue(on: $0) }
            if due.isEmpty { return nil }
            let done = due.filter { status(of: routine.id, on: $0) == .completed }.count
            return Adherence(id: routine.id, name: routine.name, due: due.count, completed: done)
        }
        .sorted { ($0.ratio, $0.name) < ($1.ratio, $1.name) }
    }
}
