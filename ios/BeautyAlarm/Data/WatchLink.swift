import BeautyAlarmCore
import WatchConnectivity

/// The iPhone's end of the link to the watch app.
@MainActor
final class WatchLink: NSObject, WCSessionDelegate {
    var onAction: ((WatchAction) -> Void)?
    /// The link is up, or a watch app has just been installed.
    var onReady: (() -> Void)?

    /// Recent actions already handled. The watch may send one twice, and a repeat
    /// must not override something done since. Kept on disk because iOS launches
    /// the app afresh to deliver them.
    private(set) var applied: [UUID]
    private let file = SavedFile<[UUID]>("applied-watch-actions")
    private static let remembered = 200

    override init() {
        applied = file.load() ?? []
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Replaces any snapshot not delivered yet: only the latest matters.
    func send(_ snapshot: WatchSnapshot) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isWatchAppInstalled,
            let data = try? JSONEncoder().encode(snapshot)
        else { return }
        try? session.updateApplicationContext([WatchMessage.snapshot: data])
    }

    private func handle(_ data: Data) {
        guard let action = try? JSONDecoder().decode(WatchAction.self, from: data),
            !applied.contains(action.id)
        else { return }
        applied = Array((applied + [action.id]).suffix(Self.remembered))
        onAction?(action)
        // After the write: if the app dies in between, the repeat is harmless.
        file.save(applied)
    }

    // Callbacks arrive on a background queue. The main queue keeps their order,
    // which matters for "done" followed by "undo".

    private nonisolated func receive(_ message: [String: Any]) {
        guard let data = message[WatchMessage.action] as? Data else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { self.handle(data) } }
    }

    private nonisolated func ready() {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onReady?() } }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        receive(message)
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        receive(userInfo)
    }

    nonisolated func session(
        _ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?
    ) {
        ready()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) { ready() }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// The user switched to another watch.
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
