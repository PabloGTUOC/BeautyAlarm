import Foundation

// The iPhone owns the data (D17). It sends the watch a snapshot; the watch sends
// back actions and shows them as done straight away, without waiting.

/// Something ticked, skipped or undone on the watch. Nil status means undone.
public struct WatchAction: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var routineID: UUID
    /// The watch's date when it happened, not when it is delivered.
    public var day: LocalDay
    public var status: LogStatus?

    public init(id: UUID = UUID(), routineID: UUID, day: LocalDay, status: LogStatus?) {
        self.id = id
        self.routineID = routineID
        self.day = day
        self.status = status
    }
}

/// Enough for the watch to work out Today by itself, including tomorrow's if the
/// phone is out of reach overnight.
public struct WatchSnapshot: Codable, Equatable, Sendable {
    public var routines: [RoutineInfo]
    /// The products line for each routine.
    public var products: [UUID: String]
    public var logs: [LogInfo]
    /// Actions already in the phone's database.
    public var applied: [UUID]

    /// Trims the history to what Today needs, because the transfer has a size
    /// limit: recent days, and the last two completions of each tracked routine.
    /// Two, so that undoing today's still leaves the one before to count from.
    public init(
        routines: [RoutineInfo], products: [UUID: String], logs: [LogInfo],
        applied: [UUID], today: LocalDay
    ) {
        self.routines = routines
        self.products = products
        self.applied = applied
        let tracked = Set(routines.filter { $0.kind == .tracked }.map(\.id))
        let completions = Dictionary(
            grouping: logs.filter { tracked.contains($0.routineID) && $0.status == .completed },
            by: \.routineID)
        let baselines = completions.values.flatMap { $0.sorted { $0.day > $1.day }.prefix(2) }
        self.logs = Array(Set(logs.filter { $0.day >= today - 1 } + baselines))
    }
}

/// What the watch holds: the last snapshot, plus its own actions the phone has not
/// confirmed yet.
public struct WatchState: Codable, Equatable, Sendable {
    public private(set) var snapshot: WatchSnapshot?
    public private(set) var pending: [WatchAction] = []

    public init() {}

    public mutating func receive(_ new: WatchSnapshot) {
        snapshot = new
        pending.removeAll { new.applied.contains($0.id) }
    }

    public mutating func record(_ action: WatchAction) { pending.append(action) }

    /// The snapshot with unconfirmed actions laid over it, oldest first.
    public var history: History {
        var logs = snapshot?.logs ?? []
        for action in pending {
            logs.removeAll { $0.routineID == action.routineID && $0.day == action.day }
            if let status = action.status {
                logs.append(LogInfo(routineID: action.routineID, day: action.day, status: status))
            }
        }
        return History(routines: snapshot?.routines ?? [], logs: logs)
    }
}

/// How both sides label what they send.
public enum WatchMessage {
    public static let snapshot = "snapshot"
    public static let action = "action"
}

/// A small Codable value kept in Application Support.
public struct SavedFile<Value: Codable> {
    private let url: URL

    public init(_ name: String) {
        url = URL.applicationSupportDirectory.appending(path: "\(name).json")
    }

    public func load() -> Value? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    public func save(_ value: Value) {
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}
