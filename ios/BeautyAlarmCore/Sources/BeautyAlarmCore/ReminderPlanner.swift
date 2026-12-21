import Foundation

public struct Reminder: Equatable, Sendable {
    public var day: LocalDay
    /// Minutes after local midnight.
    public var minute: Int
    public var title: String
    public var body: String

    public init(day: LocalDay, minute: Int, title: String, body: String) {
        self.day = day
        self.minute = minute
        self.title = title
        self.body = body
    }
}

/// Works out every reminder in advance (D16).
///
/// Nothing of ours runs while the app is closed, so there is no scheduler to ask
/// "is this still needed?" at 22:00. Instead the whole list is planned from the
/// current state and replaced whenever that state changes: ticking a routine off
/// replans without it, which is what keeps a done routine from nagging.
public enum ReminderPlanner {
    /// iOS silently keeps only the 64 soonest pending notifications per app.
    public static let systemLimit = 64
    /// Days between repeats for an overdue tracked routine (D12).
    public static let overdueRepeatDays = 2

    public static func plan(
        _ history: History, today: LocalDay, minuteNow: Int,
        horizonDays: Int = 366, limit: Int = systemLimit
    ) -> [Reminder] {
        var all: [Reminder] = []
        let trackers = history.routines.compactMap { routine -> (RoutineInfo, Int, LocalDay)? in
            guard routine.isActive, routine.kind == .tracked, let minute = routine.reminderMinute
            else { return nil }
            let state = history.tracker(routine, on: today)
            return state.daysSince.map { (routine, minute, today - $0) }
        }

        for offset in 0..<horizonDays {
            let day = today + offset
            var ofDay = scheduled(history, day: day)
            ofDay += trackers.compactMap { tracked($0.0, minute: $0.1, baseline: $0.2, day: day) }
            if offset == 0 { ofDay.removeAll { $0.minute <= minuteNow } }
            all += ofDay.sorted { ($0.minute, $0.title) < ($1.minute, $1.title) }
            if all.count > limit { break }
        }

        // Out of slots. Say so in the last one: reminders that just stop look
        // exactly like having nothing to do.
        if all.count > limit {
            let last = all[limit - 1]
            all = Array(all.prefix(limit - 1))
            all.append(Reminder(
                day: last.day, minute: last.minute, title: "Reminders are about to stop",
                body: "Open BeautyAlarm to keep them coming."))
        }
        return all
    }

    /// Routines in the same slot at the same minute share one notification.
    private static func scheduled(_ history: History, day: LocalDay) -> [Reminder] {
        let due = history.due(on: day).filter {
            $0.reminderMinute != nil && history.status(of: $0.id, on: day) == nil
        }
        return TimePeriod.allCases.flatMap { period in
            Dictionary(grouping: due.filter { $0.period == period }, by: { $0.reminderMinute! })
                .map { minute, routines in
                    Reminder(
                        day: day, minute: minute, title: "Time for your \(period.rawValue) routine",
                        body: routines.map(\.name).joined(separator: ", "))
                }
        }
    }

    /// On the day it falls due, then every second day while it stays overdue.
    private static func tracked(
        _ routine: RoutineInfo, minute: Int, baseline: LocalDay, day: LocalDay
    ) -> Reminder? {
        let days = day - baseline
        let late = days - routine.targetInterval
        guard late >= 0, late % overdueRepeatDays == 0 else { return nil }
        if late == 0 {
            return Reminder(
                day: day, minute: minute, title: "\(routine.name) is due today",
                body: "It has been \(Describe.count(days, "day")), which is your interval.")
        }
        return Reminder(
            day: day, minute: minute, title: "\(routine.name) is overdue",
            body: "\(Describe.count(days, "day")) since the last one (target: every \(routine.targetInterval)).")
    }
}
