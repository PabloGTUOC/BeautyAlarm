import BeautyAlarmCore
import Observation
import WatchConnectivity
import WatchKit

/// The watch's end of the link, and the state its one screen shows.
@MainActor
@Observable
final class WatchModel: NSObject, WCSessionDelegate {
    private(set) var state: WatchState
    private(set) var today = LocalDay.today()
    @ObservationIgnored private let file = SavedFile<WatchState>("watch-state")

    override init() {
        state = file.load() ?? WatchState()
        super.init()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-sampleData") {
            state = .sample
            return
        }
        #endif
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// On becoming active and at midnight.
    func refresh() {
        today = .today()
        resend()
    }

    func log(_ routineID: UUID, _ status: LogStatus?) {
        let action = WatchAction(routineID: routineID, day: today, status: status)
        state.record(action)
        file.save(state)
        WKInterfaceDevice.current().play(status == .completed ? .success : .click)
        send(action)
    }

    /// Queued, so it arrives even if the phone is out of reach, and also sent
    /// directly when it is near, which is faster. The phone ignores the repeat.
    private func send(_ action: WatchAction) {
        let session = WCSession.default
        guard session.activationState == .activated, let message = Self.message(action) else { return }
        session.transferUserInfo(message)
        if session.isReachable {
            session.sendMessage(message, replyHandler: nil, errorHandler: { _ in })
        }
    }

    /// Anything unconfirmed that is no longer queued, for example because it was
    /// ticked before the link was up.
    private func resend() {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let queued = session.outstandingUserInfoTransfers.compactMap { $0.userInfo["id"] as? String }
        for action in state.pending where !queued.contains(action.id.uuidString) { send(action) }
    }

    private static func message(_ action: WatchAction) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(action) else { return nil }
        return [WatchMessage.action: data, "id": action.id.uuidString]
    }

    private nonisolated func receive(_ context: [String: Any], thenResend: Bool = false) {
        let snapshot = (context[WatchMessage.snapshot] as? Data)
            .flatMap { try? JSONDecoder().decode(WatchSnapshot.self, from: $0) }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let snapshot {
                    self.state.receive(snapshot)
                    self.file.save(self.state)
                }
                if thenResend { self.resend() }
            }
        }
    }

    nonisolated func session(
        _ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]
    ) {
        receive(applicationContext)
    }

    nonisolated func session(
        _ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?
    ) {
        receive(session.receivedApplicationContext, thenResend: true)
    }
}

#if DEBUG
extension WatchState {
    /// For previews and the CI launch check, which have no phone to ask.
    static var sample: WatchState {
        let today = LocalDay.today()
        let morning = RoutineInfo(name: "Morning care", reminderMinute: 480)
        let night = RoutineInfo(name: "Night care", period: .night)
        let mask = RoutineInfo(name: "Face mask", kind: .tracked, targetInterval: 7)
        let haircut = RoutineInfo(name: "Haircut", kind: .tracked, targetInterval: 35)
        var state = WatchState()
        state.receive(WatchSnapshot(
            routines: [morning, night, mask, haircut],
            products: [night.id: "Cleanser → Serum → Moisturiser"],
            logs: [
                LogInfo(routineID: morning.id, day: today, status: .completed),
                LogInfo(routineID: mask.id, day: today - 9, status: .completed),
                LogInfo(routineID: haircut.id, day: today - 23, status: .completed),
            ], applied: [], today: today))
        return state
    }
}
#endif
