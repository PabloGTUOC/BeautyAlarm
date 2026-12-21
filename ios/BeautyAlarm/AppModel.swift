import BeautyAlarmCore
import Observation
import SwiftData
import UserNotifications

@MainActor
@Observable
final class AppModel {
    enum Screen { case today, routines, progress, settings }

    var screen = Screen.today
    var today = LocalDay.today()
    var errorMessage: String?
    var permission = UNAuthorizationStatus.notDetermined

    @ObservationIgnored let store: RoutineStore
    let cloud = CloudSync()
    @ObservationIgnored private let reminders = Reminders()
    @ObservationIgnored private let watch = WatchLink()

    init(context: ModelContext) {
        store = RoutineStore(context: context)
        reminders.onOpen = { [weak self] in self?.screen = .today }
        watch.onAction = { [weak self] action in
            guard let self else { return }
            // The watch's own day, which is not today if it was out of reach.
            perform { try $0.log(action.routineID, day: action.day, status: action.status) }
            // Even when that failed: the watch must go back to showing the truth.
            publish()
        }
        watch.onReady = { [weak self] in self?.publish() }
        watch.activate()
        cloud.onImport = { [weak self] in Task { await self?.refresh() } }
    }

    /// On becoming active, at midnight and after a sync: the day may have changed, and the
    /// window of planned reminders moves forward with it.
    func refresh() async {
        today = .today()
        try? store.mergeDuplicates()
        permission = await reminders.permission()
        publish()
    }

    /// Runs a write, then updates reminders and the watch. True when it succeeded.
    @discardableResult
    func perform(_ write: (RoutineStore) throws -> Void) -> Bool {
        do {
            try write(store)
            publish()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func log(_ id: UUID, _ status: LogStatus?) {
        perform { try $0.log(id, day: today, status: status) }
    }

    func requestPermission() async {
        await reminders.requestPermission()
        await refresh()
    }

    /// Brings everything outside the database in line with it.
    private func publish() {
        guard let history = try? store.history() else { return }
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        reminders.replace(with: ReminderPlanner.plan(
            history, today: .today(), minuteNow: now.hour! * 60 + now.minute!))
        if let snapshot = try? store.watchSnapshot(applied: watch.applied, today: .today()) {
            watch.send(snapshot)
        }
    }
}
