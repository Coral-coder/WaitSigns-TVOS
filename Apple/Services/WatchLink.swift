#if os(iOS)
import Foundation
import WatchConnectivity

/// Sends the Watch the newest picks and waits. Uses the application context, so the Watch always has the
/// newest one when it wakes, with nothing queued up behind it.
final class WatchLink: NSObject, WCSessionDelegate {
    private var last: WatchPayload?
    private var pending: WatchPayload?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(picks: WatchPayload) {
        guard WCSession.isSupported() else { return }
        // Same picks and waits as last time: nothing to send (the time stamp alone doesn't count).
        if var a = last, a.park == picks.park {
            a.at = picks.at
            if a == picks { return }
        }
        let s = WCSession.default
        guard s.activationState == .activated else {
            pending = picks
            return
        }
        guard s.isPaired, s.isWatchAppInstalled else { return }
        do {
            try s.updateApplicationContext(picks.encoded())
            last = picks
        } catch {
            pending = picks
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated, let p = pending else { return }
        pending = nil
        DispatchQueue.main.async { self.send(picks: p) }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }

    /// The Watch asks for fresh picks when it opens.
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        DispatchQueue.main.async {
            Task { @MainActor in
                PlannerModel.shared.refreshSoon(force: true)
                PlannerModel.shared.sendToWatch()
                replyHandler(self.last?.encoded() ?? [:])
            }
        }
    }
}
#endif
