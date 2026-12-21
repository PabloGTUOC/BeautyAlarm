import Foundation

/// The Today screen, grouped by urgency rather than by category (G51).
public struct Today {
    public struct Entry: Identifiable, Equatable {
        public var routine: RoutineInfo
        public var status: LogStatus?
        public var id: UUID { routine.id }
    }

    public struct Tracked: Identifiable, Equatable {
        public var routine: RoutineInfo
        public var state: TrackerState
        public var id: UUID { routine.id }

        /// Days until it falls due. Nil without a baseline.
        public var daysToGo: Int? {
            state.daysSince.map { max(0, routine.targetInterval - $0) }
        }
    }

    public let entries: [Entry]
    public let tracking: [Tracked]

    public init(_ history: History, day: LocalDay) {
        entries = history.due(on: day).map {
            Entry(routine: $0, status: history.status(of: $0.id, on: day))
        }
        tracking = history.routines
            .filter { $0.isActive && $0.kind == .tracked }
            .map { Tracked(routine: $0, state: history.tracker($0, on: day)) }
    }

    /// Needs doing now: overdue first, longest elapsed first, then due today.
    public var urgent: [Tracked] {
        func longest(_ status: TrackerStatus) -> [Tracked] {
            tracking.filter { $0.state.status == status }
                .sorted { ($0.state.daysSince ?? 0) > ($1.state.daysSince ?? 0) }
        }
        return longest(.overdue) + longest(.due)
    }

    /// Still counting down, soonest first. No baseline sorts last.
    public var comingUp: [Tracked] {
        tracking.filter { $0.state.status == .waiting }
            .sorted { ($0.daysToGo ?? .max) < ($1.daysToGo ?? .max) }
    }

    public func pending(_ period: TimePeriod) -> [Entry] {
        entries.filter { $0.routine.period == period && $0.status == nil }
    }

    public var actioned: [Entry] { entries.filter { $0.status != nil } }

    /// Counts against everything due, not just what is still visible, so ticking
    /// something off never makes progress look like it went backwards.
    public func slotCount(_ period: TimePeriod) -> String {
        let all = entries.filter { $0.routine.period == period }
        return "\(all.filter { $0.status == .completed }.count)/\(all.count)"
    }

    /// Honest about skips: calling a skipped routine done would overstate the day.
    public var doneSummary: String {
        let done = entries.filter { $0.status == .completed }.count
        let skipped = entries.filter { $0.status == .skipped }.count
        if skipped == 0 { return "\(done) done today" }
        if done == 0 { return "\(skipped) skipped today" }
        return "\(done) done, \(skipped) skipped"
    }

    /// Requires the trackers to be clear too, or it would announce "All done"
    /// directly above an overdue one.
    public var isFinished: Bool {
        !entries.isEmpty && entries.allSatisfy { $0.status != nil } && urgent.isEmpty
    }

    public var allCompleted: Bool {
        !entries.isEmpty && entries.allSatisfy { $0.status == .completed }
    }

    public var isEmpty: Bool { entries.isEmpty && tracking.isEmpty }

    /// Nothing is asked of you today, though something is still being counted.
    public var nothingDue: Bool { !isEmpty && entries.isEmpty && urgent.isEmpty }
}
