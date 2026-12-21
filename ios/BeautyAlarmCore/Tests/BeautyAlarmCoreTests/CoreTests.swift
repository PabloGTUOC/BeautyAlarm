import XCTest
@testable import BeautyAlarmCore

private let today = LocalDay(year: 2026, month: 9, day: 21)  // a Monday

private func log(_ r: RoutineInfo, _ daysAgo: Int, _ status: LogStatus = .completed) -> LogInfo {
    LogInfo(routineID: r.id, day: today - daysAgo, status: status)
}

private func streak(_ routines: [RoutineInfo], _ logs: [LogInfo]) -> Streak {
    History(routines: routines, logs: logs).streak(today: today)
}

final class LocalDayTests: XCTestCase {
    func testIsoWeekdays() {
        XCTAssertEqual((0..<7).map { (today + $0).isoWeekday }, Array(1...7))
        XCTAssertEqual(LocalDay(number: 0).isoWeekday, 4)
        XCTAssertEqual(LocalDay(number: -4).isoWeekday, 7)
        XCTAssertEqual((today + 6).startOfWeek, today)
    }

    /// 22:30 UTC is already tomorrow in Madrid in summer.
    func testUsesTheLocalDateNotTheUTCOne() {
        let instant = ISO8601DateFormatter().date(from: "2026-09-21T22:30:00Z")!
        XCTAssertEqual(LocalDay(instant, in: TimeZone(identifier: "Europe/Madrid")!), today + 1)
        XCTAssertEqual(LocalDay(instant, in: TimeZone(identifier: "UTC")!), today)
    }

    func testRoundTripsAcrossDaylightSaving() {
        let madrid = TimeZone(identifier: "Europe/Madrid")!
        for offset in 0..<400 {
            let day = today + offset
            XCTAssertEqual(LocalDay(day.date(in: madrid), in: madrid), day)
        }
        XCTAssertEqual(today.components.year, 2026)
        XCTAssertEqual(today.components.day, 21)
    }
}

final class HistoryTests: XCTestCase {
    let daily = RoutineInfo(name: "Daily")

    func testDueRespectsWeekdayPauseAndDates() {
        XCTAssertTrue(RoutineInfo(name: "M", daysOfWeek: [1]).isDue(on: today))
        XCTAssertFalse(RoutineInfo(name: "M", daysOfWeek: [1]).isDue(on: today + 1))
        XCTAssertFalse(RoutineInfo(name: "M", isActive: false).isDue(on: today))
        XCTAssertFalse(RoutineInfo(name: "M", endDay: today - 1).isDue(on: today))
        XCTAssertTrue(RoutineInfo(name: "M", endDay: today).isDue(on: today))
        XCTAssertFalse(RoutineInfo(name: "M", startDay: today + 1).isDue(on: today))
        XCTAssertTrue(RoutineInfo(name: "M", startDay: today).isDue(on: today))
        XCTAssertFalse(RoutineInfo(name: "T", kind: .tracked).isDue(on: today))
    }

    func testStreakCounts() {
        XCTAssertEqual(streak([daily], []), Streak(current: 0, longest: 0))
        XCTAssertEqual(streak([daily], (0..<4).map { log(daily, $0) }), Streak(current: 4, longest: 4))
    }

    func testTodayInProgressDoesNotBreakTheStreakButASkipDoes() {
        let past = (1..<4).map { log(daily, $0) }
        XCTAssertEqual(streak([daily], past).current, 3)
        XCTAssertEqual(streak([daily], past + [log(daily, 0, .skipped)]), Streak(current: 0, longest: 3))
    }

    func testDaysWithNothingDueAreNeutral() {
        let mondays = RoutineInfo(name: "M", daysOfWeek: [1])
        XCTAssertEqual(streak([mondays], [log(mondays, 0), log(mondays, 7)]), Streak(current: 2, longest: 2))
    }

    func testEveryDueRoutineMustBeCompleted() {
        let other = RoutineInfo(name: "Other")
        let logs = [log(daily, 0), log(daily, 1), log(other, 1)]
        XCTAssertEqual(streak([daily, other], logs).current, 1)
    }

    func testLongestSurvivesALaterBreak() {
        let logs = (5...8).map { log(daily, $0) } + [log(daily, 2, .skipped)]
        XCTAssertEqual(streak([daily], logs), Streak(current: 0, longest: 4))
    }

    /// G33: a tracked routine has no log on almost every day.
    func testTrackedRoutinesDoNotBreakTheStreak() {
        let haircut = RoutineInfo(name: "Haircut", kind: .tracked)
        XCTAssertEqual(streak([daily, haircut], (0..<5).map { log(daily, $0) }).current, 5)
    }

    /// G50: the target day is due, the day after is overdue.
    func testTrackerStates() {
        let r = RoutineInfo(name: "Haircut", kind: .tracked, targetInterval: 35)
        for (days, expected) in [(34, TrackerStatus.waiting), (35, .due), (36, .overdue)] {
            let state = History(routines: [r], logs: [log(r, days), log(r, 90)]).tracker(r, on: today)
            XCTAssertEqual(state, TrackerState(lastCompleted: today - days, daysSince: days, status: expected))
        }
    }

    func testTrackerWithoutABaselineClaimsNothing() {
        let r = RoutineInfo(name: "Haircut", kind: .tracked)
        let nothing = TrackerState(lastCompleted: nil, daysSince: nil, status: .waiting)
        XCTAssertEqual(History(routines: [r], logs: []).tracker(r, on: today), nothing)
        XCTAssertEqual(History(routines: [r], logs: [log(r, 2, .skipped)]).tracker(r, on: today), nothing)
        var started = r
        started.startDay = today - 10
        XCTAssertEqual(History(routines: [started], logs: []).tracker(started, on: today).daysSince, 10)
    }

    func testAdherenceAndHeatmapLevels() {
        let haircut = RoutineInfo(name: "Haircut", kind: .tracked)
        let other = RoutineInfo(name: "Other")
        let history = History(
            routines: [daily, other, haircut],
            logs: (0..<30).map { log(daily, $0) } + [log(other, 0), log(other, 1, .skipped)])
        XCTAssertEqual(history.adherence(days: 30, today: today).map(\.name), ["Other", "Daily"])
        XCTAssertEqual(history.adherence(days: 30, today: today).map(\.completed), [1, 30])
        XCTAssertEqual(history.summary(of: today).level, 4)
        XCTAssertEqual(history.summary(of: today - 1).level, 3)
        XCTAssertEqual(history.summary(of: today - 1).skipped, 1)
        XCTAssertEqual(history.summary(of: today - 40).level, 1)
        XCTAssertEqual(History(routines: [haircut], logs: []).summary(of: today).level, 0)
    }
}

final class TodayTests: XCTestCase {
    func testGroupsByUrgency() {
        let morning = RoutineInfo(name: "AM")
        let night = RoutineInfo(name: "PM", period: .night)
        func tracked(_ name: String) -> RoutineInfo {
            RoutineInfo(name: name, kind: .tracked, targetInterval: 10)
        }
        let due = tracked("due"), late = tracked("late"), later = tracked("later")
        let soon = tracked("soon"), far = tracked("far"), unknown = tracked("unknown")
        let view = Today(
            History(
                routines: [morning, night, due, late, later, unknown, far, soon],
                logs: [log(morning, 0), log(due, 10), log(late, 12), log(later, 20), log(soon, 9), log(far, 1)]),
            day: today)
        XCTAssertEqual(view.urgent.map(\.routine.name), ["later", "late", "due"])
        XCTAssertEqual(view.comingUp.map(\.routine.name), ["soon", "far", "unknown"])
        XCTAssertEqual(view.comingUp.map(\.daysToGo), [1, 9, nil])
        XCTAssertEqual(view.pending(.morning), [])
        XCTAssertEqual(view.pending(.night).map(\.routine.name), ["PM"])
        XCTAssertEqual(view.slotCount(.morning), "1/1")
        XCTAssertFalse(view.isFinished)
    }

    func testAnOverdueTrackerPreventsFinished() {
        let r = RoutineInfo(name: "AM")
        let late = RoutineInfo(name: "Late", kind: .tracked, targetInterval: 2)
        XCTAssertTrue(Today(History(routines: [r], logs: [log(r, 0)]), day: today).isFinished)
        XCTAssertFalse(
            Today(History(routines: [r, late], logs: [log(r, 0), log(late, 3)]), day: today).isFinished)
    }

    func testASkippedDayIsFinishedButNotCompleted() {
        let a = RoutineInfo(name: "A"), b = RoutineInfo(name: "B")
        let view = Today(
            History(routines: [a, b], logs: [log(a, 0), log(b, 0, .skipped)]), day: today)
        XCTAssertTrue(view.isFinished)
        XCTAssertFalse(view.allCompleted)
        XCTAssertEqual(view.doneSummary, "1 done, 1 skipped")
    }
}

final class ReminderPlannerTests: XCTestCase {
    private func plan(_ routines: [RoutineInfo], _ logs: [LogInfo] = [], now: Int = 0, days: Int = 7) -> [Reminder] {
        ReminderPlanner.plan(
            History(routines: routines, logs: logs), today: today, minuteNow: now, horizonDays: days)
    }

    func testSameSlotAndMinuteShareOneNotification() {
        let a = RoutineInfo(name: "A", reminderMinute: 480)
        let b = RoutineInfo(name: "B", reminderMinute: 480)
        let c = RoutineInfo(name: "C", period: .night, reminderMinute: 1320)
        let silent = RoutineInfo(name: "Silent")
        let result = plan([a, b, c, silent], days: 1)
        XCTAssertEqual(result.map(\.body), ["A, B", "C"])
        XCTAssertEqual(result.map(\.title), ["Time for your morning routine", "Time for your night routine"])
    }

    func testALoggedRoutineIsNotRemindedTodayButIsTomorrow() {
        let r = RoutineInfo(name: "A", reminderMinute: 480)
        for status in [LogStatus.completed, .skipped] {
            XCTAssertEqual(plan([r], [log(r, 0, status)], days: 2).map(\.day), [today + 1])
        }
    }

    func testAPassedMinuteIsNotScheduled() {
        let r = RoutineInfo(name: "A", reminderMinute: 480)
        XCTAssertEqual(plan([r], now: 480, days: 1), [])
        XCTAssertEqual(plan([r], now: 479, days: 1).count, 1)
    }

    func testTrackedRemindsOnTheDueDayThenEverySecondDay() {
        let r = RoutineInfo(name: "Haircut", kind: .tracked, targetInterval: 5, reminderMinute: 600)
        let result = plan([r], [log(r, 3)])
        XCTAssertEqual(result.map(\.day), [today + 2, today + 4, today + 6])
        XCTAssertEqual(result[0].title, "Haircut is due today")
        XCTAssertEqual(result[1].body, "7 days since the last one (target: every 5).")
        XCTAssertEqual(plan([r]), [])  // no baseline, nothing to count from
    }

    func testStaysWithinTheSystemLimitAndSaysWhenItRunsOut() {
        let r = RoutineInfo(name: "A", reminderMinute: 480)
        let result = plan([r], days: 366)
        XCTAssertEqual(result.count, 64)
        XCTAssertEqual(result.last?.title, "Reminders are about to stop")
        XCTAssertEqual(result.last?.day, today + 63)
    }
}

final class DescribeTests: XCTestCase {
    func testDaysAndProducts() {
        XCTAssertEqual(Describe.days(Set(1...7)), "Every day")
        XCTAssertEqual(Describe.days(Set(1...5)), "Weekdays")
        XCTAssertEqual(Describe.days([7, 6]), "Weekends")
        XCTAssertEqual(Describe.days([5, 1]), "Mon, Fri")
        XCTAssertEqual(Describe.products([]), "")
        XCTAssertEqual(Describe.products([("Serum", "Acme")]), "Serum · Acme")
        XCTAssertEqual(Describe.products([("A", "x"), ("B", "")]), "A → B")
    }
}
