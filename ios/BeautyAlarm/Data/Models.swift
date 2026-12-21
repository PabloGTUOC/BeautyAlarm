import BeautyAlarmCore
import Foundation
import SwiftData

// Every property has a default and every relationship is optional or empty, and
// nothing is declared unique. That is what CloudKit sync requires, so turning it
// on later needs no migration. Uniqueness is enforced in `RoutineStore` instead.

@Model
final class Product {
    var id: UUID = UUID()
    var name: String = ""
    var brand: String = ""
    @Relationship(deleteRule: .cascade, inverse: \RoutineStep.product)
    var steps: [RoutineStep]? = []

    init(name: String, brand: String) {
        self.name = name
        self.brand = brand
    }

    var label: String { Describe.products([(name, brand)]) }
}

/// One product's place in a routine. The order is part of the instruction (D8a).
@Model
final class RoutineStep {
    var position: Int = 0
    var product: Product?
    var routine: Routine?

    init(position: Int, product: Product) {
        self.position = position
        self.product = product
    }
}

@Model
final class Routine {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var name: String = ""
    var kindRaw: String = RoutineKind.scheduled.rawValue
    /// ISO weekdays, 1 = Monday (D2).
    var daysOfWeek: [Int] = []
    var periodRaw: String = TimePeriod.morning.rawValue
    var targetInterval: Int = 35
    var startDayNumber: Int?
    var endDayNumber: Int?
    /// Minutes after local midnight. Nil means no reminder.
    var reminderMinute: Int?
    var isActive: Bool = true
    @Relationship(deleteRule: .cascade, inverse: \RoutineStep.routine)
    var steps: [RoutineStep]? = []
    @Relationship(deleteRule: .cascade, inverse: \LogEntry.routine)
    var logs: [LogEntry]? = []

    init() {}

    var products: [Product] {
        (steps ?? []).sorted { $0.position < $1.position }.compactMap(\.product)
    }

    var productLine: String { Describe.products(products.map { ($0.name, $0.brand) }) }

    var info: RoutineInfo {
        RoutineInfo(
            id: id, name: name, kind: RoutineKind(rawValue: kindRaw) ?? .scheduled,
            daysOfWeek: Set(daysOfWeek), period: TimePeriod(rawValue: periodRaw) ?? .morning,
            targetInterval: targetInterval, startDay: startDayNumber.map(LocalDay.init(number:)),
            endDay: endDayNumber.map(LocalDay.init(number:)), reminderMinute: reminderMinute,
            isActive: isActive)
    }
}

/// One per routine per local day (D6). No entry means pending.
@Model
final class LogEntry {
    /// `LocalDay.number`. Everything is computed on this, never on `timestamp`.
    var dayNumber: Int = 0
    var timestamp: Date = Date()
    var statusRaw: String = LogStatus.completed.rawValue
    var routine: Routine?

    init(day: LocalDay, status: LogStatus) {
        dayNumber = day.number
        statusRaw = status.rawValue
    }

    var info: LogInfo? {
        guard let routine, let status = LogStatus(rawValue: statusRaw) else { return nil }
        return LogInfo(routineID: routine.id, day: LocalDay(number: dayNumber), status: status)
    }
}

extension History {
    init(_ routines: [Routine], _ logs: [LogEntry]) {
        self.init(routines: routines.map(\.info), logs: logs.compactMap(\.info))
    }
}
