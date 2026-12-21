import BeautyAlarmCore
import SwiftData
import XCTest
@testable import BeautyAlarm

@MainActor
final class RoutineStoreTests: XCTestCase {
    private var container: ModelContainer!
    private var store: RoutineStore!
    private let today = LocalDay(year: 2026, month: 9, day: 21)

    override func setUp() async throws {
        container = try ModelContainer(
            for: Routine.self, Product.self, RoutineStep.self, LogEntry.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        store = RoutineStore(context: container.mainContext)
    }

    private func draft(_ name: String, _ kind: RoutineKind = .scheduled) -> RoutineDraft {
        RoutineDraft(info: RoutineInfo(name: name, kind: kind))
    }

    private func count<T: PersistentModel>(_ type: T.Type) throws -> Int {
        try container.mainContext.fetchCount(FetchDescriptor<T>())
    }

    func testLoggingTwiceKeepsOneRowAndNilUndoes() throws {
        let routine = try store.save(draft("Night"), to: nil, today: today)
        try store.log(routine.id, day: today, status: .completed)
        try store.log(routine.id, day: today, status: .skipped)
        XCTAssertEqual(try count(LogEntry.self), 1)
        XCTAssertEqual(try store.history().status(of: routine.id, on: today), .skipped)
        try store.log(routine.id, day: today, status: nil)
        XCTAssertEqual(try count(LogEntry.self), 0)
    }

    func testProductsKeepTheirOrderThroughAReorder() throws {
        var draft = draft("Night")
        draft.products = try ["A", "B", "C"].map { try store.findOrCreateProduct(name: $0, brand: "") }
        let routine = try store.save(draft, to: nil, today: today)
        XCTAssertEqual(routine.products.map(\.name), ["A", "B", "C"])
        draft.products.reverse()
        try store.save(draft, to: routine, today: today)
        XCTAssertEqual(routine.products.map(\.name), ["C", "B", "A"])
        XCTAssertEqual(try count(RoutineStep.self), 3)
    }

    func testDeletingARoutineTakesItsHistoryButNotItsProducts() throws {
        var draft = draft("Night")
        draft.products = [try store.findOrCreateProduct(name: "A", brand: "")]
        let routine = try store.save(draft, to: nil, today: today)
        try store.log(routine.id, day: today, status: .completed)
        XCTAssertThrowsError(try store.delete(draft.products[0]))
        try store.delete(routine)
        XCTAssertEqual(try count(LogEntry.self), 0)
        XCTAssertEqual(try count(RoutineStep.self), 0)
        XCTAssertEqual(try count(Product.self), 1)
        try store.delete(draft.products[0])
        XCTAssertEqual(try count(Product.self), 0)
    }

    func testProductsAreReusedNotDuplicated() throws {
        let first = try store.findOrCreateProduct(name: "Serum", brand: "Acme")
        XCTAssertEqual(try store.findOrCreateProduct(name: " serum ", brand: "ACME").id, first.id)
        XCTAssertNotEqual(try store.findOrCreateProduct(name: "Serum", brand: "").id, first.id)
    }

    func testLastDoneIsRecordedOnceAndOnlyWhenChanged() throws {
        var draft = draft("Haircut", .tracked)
        draft.lastDone = today - 23
        let routine = try store.save(draft, to: nil, today: today)
        XCTAssertEqual(try store.history().tracker(routine.info, on: today).daysSince, 23)
        try store.save(draft, to: routine, today: today)
        XCTAssertEqual(try count(LogEntry.self), 1)
    }

    func testValidation() throws {
        XCTAssertThrowsError(try store.save(draft("  "), to: nil, today: today))
        var noDays = draft("Night")
        noDays.info.daysOfWeek = []
        XCTAssertThrowsError(try store.save(noDays, to: nil, today: today))
        var future = draft("Haircut", .tracked)
        future.lastDone = today + 1
        XCTAssertThrowsError(try store.save(future, to: nil, today: today))
        XCTAssertEqual(try count(Routine.self), 0)
    }

    func testANewScheduledRoutineIsNotMissedBeforeItExisted() throws {
        let routine = try store.save(draft("Daily"), to: nil, today: today)
        XCTAssertFalse(routine.info.isDue(on: today - 1))
        XCTAssertTrue(routine.info.isDue(on: today))
    }

    private func export(extraLog: String = "") throws -> WebExport {
        try WebExport(json: Data("""
        {"format": "beautyalarm-web", "version": 1,
         "products": [
           {"id": 1, "name": "Serum", "brand": "Acme", "notes": null, "archived_at": null},
           {"id": 2, "name": "Cream", "brand": null, "notes": null, "archived_at": null}],
         "routines": [
           {"id": 7, "name": "Night", "kind": "scheduled", "days_of_week": [1,2,3,4,5,6,7],
            "time_period": "night", "target_interval_days": null, "start_date": null,
            "notification_time": "22:30:00", "is_active": true, "end_date": null,
            "products": [
              {"id": 2, "name": "Cream", "brand": null, "notes": null, "archived_at": null},
              {"id": 1, "name": "Serum", "brand": "Acme", "notes": null, "archived_at": null}]},
           {"id": 9, "name": "Haircut", "kind": "tracked", "days_of_week": null,
            "time_period": null, "target_interval_days": 35, "start_date": null,
            "notification_time": null, "is_active": true, "end_date": null, "products": []}],
         "logs": [
           {"id": 1, "routine_id": 7, "log_date": "2026-09-19", "timestamp": "2026-09-19T20:31:00.123456", "status": "completed"},
           {"id": 2, "routine_id": 7, "log_date": "2026-09-20", "timestamp": "2026-09-20T20:31:00", "status": "completed"},
           {"id": 3, "routine_id": 9, "log_date": "2026-08-29", "timestamp": "2026-08-29T10:00:00", "status": "completed"}
           \(extraLog)]}
        """.utf8))
    }

    func testImportsAWebExportOnceEvenWhenRepeated() throws {
        XCTAssertEqual(try store.importWeb(export()), ImportResult(products: 2, routines: 2, logs: 3))
        let history = try store.history()
        XCTAssertEqual(history.routines.map(\.name), ["Night", "Haircut"])
        XCTAssertEqual(history.routines[0].reminderMinute, 22 * 60 + 30)
        XCTAssertEqual(history.streak(today: today).current, 2)
        XCTAssertEqual(history.tracker(history.routines[1], on: today).daysSince, 23)
        XCTAssertEqual(try store.routine(history.routines[0].id)?.products.map(\.name), ["Cream", "Serum"])

        XCTAssertEqual(try store.importWeb(export()), ImportResult())
        let newer = """
        , {"id": 4, "routine_id": 7, "log_date": "2026-09-21", "timestamp": "2026-09-21T20:00:00", "status": "completed"}
        """
        XCTAssertEqual(try store.importWeb(export(extraLog: newer)), ImportResult(logs: 1))
        XCTAssertEqual(try store.history().streak(today: today).current, 3)
    }

    func testEditingAnImportedRoutineKeepsItsStreak() throws {
        _ = try store.importWeb(export())
        let info = try store.history().routines[0]
        let routine = try XCTUnwrap(store.routine(info.id))
        try store.save(RoutineDraft(info: info, products: routine.products), to: routine, today: today)
        XCTAssertEqual(try store.history().streak(today: today).current, 2)
    }

    func testRejectsAnUnrelatedFile() {
        XCTAssertThrowsError(try WebExport(json: Data("{}".utf8)))
        XCTAssertThrowsError(try WebExport(json: Data("not json".utf8)))
    }

    func testDuplicatesFromSyncAreMergedWithoutLosingHistory() throws {
        _ = try store.importWeb(export())
        let context = container.mainContext
        let original = try XCTUnwrap(store.routine(store.history().routines[0].id))

        // The same routine arriving from another device, with its own copy of a
        // product, one new day and one day that both devices logged.
        let copy = Routine()
        context.insert(copy)
        copy.id = original.id
        copy.name = "Night"
        copy.createdAt = original.createdAt.addingTimeInterval(60)
        copy.daysOfWeek = Array(1...7)
        let serum = Product(name: "serum", brand: "acme")
        context.insert(serum)
        copy.steps = [RoutineStep(position: 0, product: serum)]
        for (day, status) in [(today, LogStatus.completed), (today - 1, .skipped)] {
            let entry = LogEntry(day: day, status: status)
            context.insert(entry)
            entry.routine = copy
        }
        try context.save()

        try store.mergeDuplicates()
        let history = try store.history()
        XCTAssertEqual(history.routines.map(\.name), ["Night", "Haircut"])
        XCTAssertEqual(original.products.map(\.name.localizedLowercase), ["cream", "serum"])
        XCTAssertEqual(try count(Product.self), 2)
        XCTAssertEqual(try count(LogEntry.self), 4)
        XCTAssertEqual(history.status(of: original.id, on: today), .completed)
        XCTAssertEqual(history.status(of: original.id, on: today - 1), .skipped)  // the later action
        XCTAssertEqual(history.status(of: original.id, on: today - 2), .completed)

        try store.mergeDuplicates()
        XCTAssertEqual(try count(LogEntry.self), 4)
    }

    /// CloudKit refuses to open a store that breaks these, which would be a crash
    /// at launch that only a signed build shows.
    func testTheSchemaMeetsCloudKitsRules() {
        let schema = Schema([Routine.self, Product.self, RoutineStep.self, LogEntry.self])
        XCTAssertEqual(schema.entities.count, 4)
        for entity in schema.entities {
            XCTAssertTrue(entity.uniquenessConstraints.isEmpty, entity.name)
            for attribute in entity.attributes {
                XCTAssertTrue(
                    attribute.isOptional || attribute.defaultValue != nil, "\(entity.name).\(attribute.name)")
            }
            for relationship in entity.relationships {
                XCTAssertTrue(relationship.isOptional, "\(entity.name).\(relationship.name)")
            }
        }
    }
}
