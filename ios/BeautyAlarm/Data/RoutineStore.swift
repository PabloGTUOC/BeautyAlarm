import BeautyAlarmCore
import Foundation
import SwiftData

struct ValidationError: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }
}

/// What the editor holds while a routine is being written.
struct RoutineDraft {
    var info = RoutineInfo(name: "")
    /// In application order.
    var products: [Product] = []
    /// For a tracked routine: when it was last done. Saved as a log on that date.
    var lastDone: LocalDay?

    func validate(today: LocalDay) throws {
        if info.name.trimmed.isEmpty { throw ValidationError(message: "Give the routine a name.") }
        switch info.kind {
        case .scheduled:
            if info.daysOfWeek.isEmpty { throw ValidationError(message: "Pick at least one day.") }
        case .tracked:
            if info.targetInterval < 1 {
                throw ValidationError(message: "Set how many days between occurrences.")
            }
            // A future date would make "days since" negative.
            if let lastDone, lastDone > today {
                throw ValidationError(message: "You cannot have done it in the future.")
            }
        }
    }
}

/// Every write goes through here, so the rules the database does not enforce are
/// enforced in one place.
@MainActor
struct RoutineStore {
    let context: ModelContext

    func history() throws -> History {
        History(
            try context.fetch(FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.createdAt)])),
            try context.fetch(FetchDescriptor<LogEntry>()))
    }

    /// What the watch needs to draw Today on its own.
    func watchSnapshot(applied: [UUID], today: LocalDay) throws -> WatchSnapshot {
        let routines = try context.fetch(
            FetchDescriptor<Routine>(sortBy: [SortDescriptor(\.createdAt)]))
        return WatchSnapshot(
            routines: routines.map(\.info),
            products: Dictionary(uniqueKeysWithValues: routines.map { ($0.id, $0.productLine) }),
            logs: try context.fetch(FetchDescriptor<LogEntry>()).compactMap(\.info),
            applied: applied, today: today)
    }

    func routine(_ id: UUID) throws -> Routine? {
        try context.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })).first
    }

    @discardableResult
    func save(_ draft: RoutineDraft, to existing: Routine?, today: LocalDay) throws -> Routine {
        try draft.validate(today: today)
        let info = draft.info
        let routine = existing ?? Routine()
        if existing == nil { context.insert(routine) }

        routine.name = info.name.trimmed
        routine.kindRaw = info.kind.rawValue
        routine.reminderMinute = info.reminderMinute
        routine.isActive = info.isActive
        switch info.kind {
        case .scheduled:
            routine.daysOfWeek = info.daysOfWeek.sorted()
            routine.periodRaw = info.period.rawValue
            routine.endDayNumber = info.endDay?.number
            // Before it existed, it could not have been missed (G28).
            routine.startDayNumber = routine.startDayNumber ?? today.number
        case .tracked:
            routine.targetInterval = info.targetInterval
            routine.endDayNumber = nil
            // No baseline until it has been done once: "not recorded yet" is
            // honest, counting from the day it was typed in is not.
            routine.startDayNumber = nil
        }

        for step in routine.steps ?? [] { context.delete(step) }
        routine.steps = draft.products.enumerated().map { RoutineStep(position: $0, product: $1) }

        if info.kind == .tracked, let day = draft.lastDone,
            History([routine], routine.logs ?? []).tracker(routine.info, on: today).lastCompleted != day
        {
            setLog(routine, day: day, status: .completed)
        }
        try commit()
        return routine
    }

    func delete(_ routine: Routine) throws {
        context.delete(routine)
        try commit()
    }

    /// Idempotent per routine and day (D6): a second call changes the status.
    /// Nil returns the routine to pending.
    func log(_ id: UUID, day: LocalDay, status: LogStatus?) throws {
        guard let routine = try routine(id) else { return }
        setLog(routine, day: day, status: status)
        try commit()
    }

    private func setLog(_ routine: Routine, day: LocalDay, status: LogStatus?) {
        let existing = (routine.logs ?? []).filter { $0.dayNumber == day.number }
        guard let status else { return existing.forEach(context.delete) }
        if let entry = existing.first {
            entry.statusRaw = status.rawValue
            entry.timestamp = Date()
        } else {
            let entry = LogEntry(day: day, status: status)
            context.insert(entry)
            entry.routine = routine
        }
    }

    /// Reuses a product with the same name and brand (G10).
    func findOrCreateProduct(name: String, brand: String) throws -> Product {
        let name = name.trimmed, brand = brand.trimmed
        if name.isEmpty { throw ValidationError(message: "Give the product a name.") }
        let match = try context.fetch(FetchDescriptor<Product>()).first {
            $0.name.lowercased() == name.lowercased() && $0.brand.lowercased() == brand.lowercased()
        }
        if let match { return match }
        let product = Product(name: name, brand: brand)
        context.insert(product)
        try commit()
        return product
    }

    /// A product in use stays: removing it would silently change a routine.
    func delete(_ product: Product) throws {
        if !(product.steps ?? []).isEmpty {
            throw ValidationError(message: "\(product.name) is used in a routine. Remove it there first.")
        }
        context.delete(product)
        try commit()
    }

    private func commit() throws {
        do { try context.save() } catch {
            context.rollback()
            throw error
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
