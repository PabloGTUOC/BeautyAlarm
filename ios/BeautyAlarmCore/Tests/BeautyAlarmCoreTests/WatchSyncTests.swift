import XCTest
@testable import BeautyAlarmCore

final class WatchSyncTests: XCTestCase {
    private let today = LocalDay(year: 2026, month: 9, day: 21)
    private let routine = RoutineInfo(name: "Night", period: .night)
    private let haircut = RoutineInfo(name: "Haircut", kind: .tracked, targetInterval: 35)

    private func snapshot(_ logs: [LogInfo] = [], applied: [UUID] = []) -> WatchSnapshot {
        WatchSnapshot(
            routines: [routine, haircut], products: [routine.id: "A → B"], logs: logs,
            applied: applied, today: today)
    }

    func testAnActionShowsAtOnceAndSurvivesAnOlderSnapshot() {
        var state = WatchState()
        state.receive(snapshot())
        let done = WatchAction(routineID: routine.id, day: today, status: .completed)
        state.record(done)
        XCTAssertEqual(state.history.status(of: routine.id, on: today), .completed)

        state.receive(snapshot())  // sent before the phone heard about it
        XCTAssertEqual(state.history.status(of: routine.id, on: today), .completed)
    }

    /// Once confirmed, the phone has the last word.
    func testAConfirmedActionStopsOverridingThePhone() {
        var state = WatchState()
        let done = WatchAction(routineID: routine.id, day: today, status: .completed)
        state.record(done)
        state.receive(snapshot(applied: [done.id]))
        XCTAssertEqual(state.pending, [])
        XCTAssertNil(state.history.status(of: routine.id, on: today))
    }

    func testUndoOnTheWatchReturnsToPending() {
        var state = WatchState()
        state.receive(snapshot([LogInfo(routineID: routine.id, day: today, status: .completed)]))
        state.record(WatchAction(routineID: routine.id, day: today, status: nil))
        XCTAssertNil(state.history.status(of: routine.id, on: today))
    }

    func testOldHistoryIsTrimmedButTrackersKeepTheirBaseline() {
        let old = (0..<400).map { LogInfo(routineID: routine.id, day: today - $0, status: .completed) }
        let cuts = [0, 36, 70].map { LogInfo(routineID: haircut.id, day: today - $0, status: .completed) }
        var state = WatchState()
        state.receive(snapshot(old + cuts))
        XCTAssertEqual(state.snapshot?.logs.count, 4)
        state.record(WatchAction(routineID: haircut.id, day: today, status: nil))
        XCTAssertEqual(state.history.tracker(haircut, on: today).daysSince, 36)
    }

    func testSurvivesEncoding() throws {
        var state = WatchState()
        state.receive(snapshot([LogInfo(routineID: routine.id, day: today, status: .skipped)]))
        state.record(WatchAction(routineID: haircut.id, day: today, status: nil))
        let data = try JSONEncoder().encode(state)
        XCTAssertEqual(try JSONDecoder().decode(WatchState.self, from: data), state)
    }
}
