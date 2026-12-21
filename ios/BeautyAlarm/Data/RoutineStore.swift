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

struct ImportResult: Equatable {
    var products = 0
    var routines = 0
    var logs = 0

    var summary: String {
        if self == ImportResult() { return "Everything in that file was already here." }
        return "Added \(Describe.count(routines, "routine")), \(Describe.count(products, "product")) "
            + "and \(Describe.count(logs, "check-off"))."
    }
}

private struct RoutineDay: Hashable {
    var routine: UUID
    var day: LocalDay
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
            products: Dictionary(
                routines.map { ($0.id, $0.productLine) }, uniquingKeysWith: { first, _ in first }),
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
        let isNewOfItsKind = existing == nil || routine.kindRaw != info.kind.rawValue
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
            // Before it existed, it could not have been missed (G28). Only set when
            // it starts: an imported routine may have no start day, and giving it
            // today's would wipe its history from the streak.
            if isNewOfItsKind { routine.startDayNumber = today.number }
        case .tracked:
            routine.targetInterval = info.targetInterval
            routine.endDayNumber = nil
            // No baseline until it has been done once: "not recorded yet" is
            // honest, counting from the day it was typed in is not.
            if isNewOfItsKind { routine.startDayNumber = nil }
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
        let product = Self.product(
            name, brand, in: try context.fetch(FetchDescriptor<Product>()))
        if product.modelContext == nil {
            context.insert(product)
            try commit()
        }
        return product
    }

    /// The matching product, or a new one that has not been inserted yet.
    private static func product(_ name: String, _ brand: String, in known: [Product]) -> Product {
        known.first {
            $0.name.lowercased() == name.lowercased() && $0.brand.lowercased() == brand.lowercased()
        } ?? Product(name: name, brand: brand)
    }

    /// Adds what a web export holds and this phone does not (G53). Anything already
    /// here is left as it is, so importing twice is safe. All of it or none of it.
    func importWeb(_ export: WebExport) throws -> ImportResult {
        var result = ImportResult()
        var products = try context.fetch(FetchDescriptor<Product>())
        func product(_ source: WebExport.Product) -> Product {
            let product = Self.product(source.name.trimmed, (source.brand ?? "").trimmed, in: products)
            if product.modelContext == nil {
                context.insert(product)
                products.append(product)
                result.products += 1
            }
            return product
        }
        for source in export.products { _ = product(source) }

        var routines = Dictionary(
            try context.fetch(FetchDescriptor<Routine>()).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        let now = Date()
        for (index, source) in export.routines.enumerated() where routines[source.info.id] == nil {
            let info = source.info
            let routine = Routine()
            context.insert(routine)
            routine.id = info.id
            // Lists sort by this, so keep the web app's order.
            routine.createdAt = now.addingTimeInterval(Double(index) / 1000)
            routine.name = info.name
            routine.kindRaw = info.kind.rawValue
            routine.daysOfWeek = info.daysOfWeek.sorted()
            routine.periodRaw = info.period.rawValue
            routine.targetInterval = info.targetInterval
            routine.startDayNumber = info.startDay?.number
            routine.endDayNumber = info.endDay?.number
            routine.reminderMinute = info.reminderMinute
            routine.isActive = info.isActive
            routine.steps = source.products.enumerated().map {
                RoutineStep(position: $0, product: product($1))
            }
            routines[info.id] = routine
            result.routines += 1
        }

        var logged = Set(try context.fetch(FetchDescriptor<LogEntry>()).compactMap(\.info).map {
            RoutineDay(routine: $0.routineID, day: $0.day)
        })
        for source in export.logs {
            guard let info = source.info, let routine = routines[info.routineID],
                logged.insert(RoutineDay(routine: info.routineID, day: info.day)).inserted
            else { continue }
            let entry = LogEntry(day: info.day, status: info.status)
            entry.timestamp = source.date ?? now
            context.insert(entry)
            entry.routine = routine
            result.logs += 1
        }
        try commit()
        return result
    }

    /// A product in use stays: removing it would silently change a routine.
    func delete(_ product: Product) throws {
        if !(product.steps ?? []).isEmpty {
            throw ValidationError(message: "\(product.name) is used in a routine. Remove it there first.")
        }
        context.delete(product)
        try commit()
    }

    /// CloudKit cannot enforce uniqueness, so two devices, or an import made before
    /// the first sync finished, can each add the same thing (D18). Every device has
    /// to pick the same survivor, or they would delete each other's.
    func mergeDuplicates() throws {
        // Relationships move and are saved first: deleting cascades to whatever
        // the database still thinks belongs to the duplicate.
        var surplus: [any PersistentModel] = []

        let routines = try context.fetch(FetchDescriptor<Routine>())
        for same in Dictionary(grouping: routines, by: \.id).values where same.count > 1 {
            // The oldest: a fresh import gives way to what was already in iCloud.
            let sorted = same.sorted { $0.createdAt < $1.createdAt }
            for other in sorted.dropFirst() {
                for entry in other.logs ?? [] { entry.routine = sorted[0] }
                surplus.append(other)
            }
        }

        let products = try context.fetch(FetchDescriptor<Product>())
        let byLabel = Dictionary(grouping: products) { [$0.name.lowercased(), $0.brand.lowercased()] }
        for same in byLabel.values where same.count > 1 {
            let sorted = same.sorted { $0.id.uuidString < $1.id.uuidString }
            for other in sorted.dropFirst() {
                for step in other.steps ?? [] { step.product = sorted[0] }
                surplus.append(other)
            }
        }
        if !surplus.isEmpty {
            try commit()
            surplus.forEach { context.delete($0) }
            try commit()
        }

        // One log per routine and day (D6): the latest action wins.
        let logs = try context.fetch(FetchDescriptor<LogEntry>()).filter { $0.routine != nil }
        let byDay = Dictionary(grouping: logs) {
            RoutineDay(routine: $0.routine!.id, day: LocalDay(number: $0.dayNumber))
        }
        for same in byDay.values where same.count > 1 {
            let sorted = same.sorted { ($0.timestamp, $0.statusRaw) > ($1.timestamp, $1.statusRaw) }
            sorted.dropFirst().forEach { context.delete($0) }
        }
        if context.hasChanges { try commit() }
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
