import BeautyAlarmCore
import UIKit
import UserNotifications

/// Hands a finished plan to iOS. What to remind about is `ReminderPlanner`'s job.
@MainActor
final class Reminders: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: (@MainActor () -> Void)?
    private let center = UNUserNotificationCenter.current()
    private var running: Task<Void, Never>?

    override init() {
        super.init()
        center.delegate = self
    }

    func permission() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    /// Replaces everything pending. Calls run one after another, so an older plan
    /// can never finish last and bring back a reminder for something just done.
    func replace(with plan: [Reminder]) {
        let previous = running
        // A tick from the watch wakes the app for only a moment. Being suspended
        // halfway through would leave the rest of the reminders unscheduled.
        let background = UIApplication.shared.beginBackgroundTask()
        running = Task { [center] in
            await previous?.value
            center.removeAllPendingNotificationRequests()
            for (index, reminder) in plan.enumerated() {
                try? await center.add(Self.request(reminder, index: index))
            }
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    private static func request(_ reminder: Reminder, index: Int) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default

        // No time zone, so 22:00 means 22:00 wherever the phone is.
        var when = reminder.day.components
        when.hour = reminder.minute / 60
        when.minute = reminder.minute % 60
        // The year is Gregorian. Only say so when the device's calendar is not,
        // because attaching a calendar also pins the time zone.
        if Calendar.current.identifier != .gregorian {
            when.calendar = Calendar(identifier: .gregorian)
        }
        return UNNotificationRequest(
            identifier: "reminder-\(index)", content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in self.onOpen?() }
        completionHandler()
    }
}
