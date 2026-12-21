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
    @ObservationIgnored private let reminders = Reminders()

    init(context: ModelContext) {
        store = RoutineStore(context: context)
        reminders.onOpen = { [weak self] in self?.screen = .today }
    }

    /// On becoming active and at midnight: the day may have changed, and the
    /// window of planned reminders moves forward with it.
    func refresh() async {
        today = .today()
        permission = await reminders.permission()
        replan()
    }

    /// Runs a write, then replans. True when it succeeded.
    @discardableResult
    func perform(_ write: (RoutineStore) throws -> Void) -> Bool {
        do {
            try write(store)
            replan()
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

    private func replan() {
        guard let history = try? store.history() else { return }
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        reminders.replace(with: ReminderPlanner.plan(
            history, today: .today(), minuteNow: now.hour! * 60 + now.minute!))
    }
}
