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
}
