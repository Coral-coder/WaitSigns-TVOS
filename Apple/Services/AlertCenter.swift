import Foundation
import Observation
import UserNotifications

/// A ride the guest is watching.
struct RideWatch: Codable, Identifiable, Hashable {
    var id: String { rideId }
    let rideId: String
    let parkId: String
    var name: String
    /// Alert when the standby wait is at or under this.
    var maxWait: Int
    /// Alert when it goes down or comes back up.
    var statusChanges: Bool = true
}

/// Local notifications for watched rides and rain on the way.
@MainActor
@Observable
final class AlertCenter: NSObject, UNUserNotificationCenterDelegate {
    private(set) var watches: [RideWatch] = []
    var rainAlerts: Bool {
        didSet {
            UserDefaults.standard.set(rainAlerts, forKey: "alerts.rain")
            if rainAlerts { requestPermission() }
        }
    }
    private(set) var permission: UNAuthorizationStatus = .notDetermined
    /// Called when a park hop notification is tapped.
    var onOpenHop: (() -> Void)?

    private var lastStatus: [String: RideStatus] = [:]
    private var lastWait: [String: Int] = [:]
    private var lastFired: [String: Date] = [:]

    override init() {
        rainAlerts = UserDefaults.standard.bool(forKey: "alerts.rain")
        super.init()
        if let data = UserDefaults.standard.data(forKey: "alerts.watches"),
           let list = try? JSONDecoder().decode([RideWatch].self, from: data) {
            watches = list
        }
        UNUserNotificationCenter.current().delegate = self
        Task { await readPermission() }
    }

    func readPermission() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func requestPermission() {
        #if DEBUG
        // Screen check only (debug builds): no permission prompt over the screenshots.
        if ProcessInfo.processInfo.arguments.contains("-shotNoPrompt") { return }
        #endif
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await readPermission()
        }
    }

    func watch(for rideId: String) -> RideWatch? { watches.first { $0.rideId == rideId } }

    func setWatch(_ w: RideWatch?, rideId: String) {
        watches.removeAll { $0.rideId == rideId }
        if let w { watches.append(w); requestPermission() }
        lastWait[rideId] = nil
        if let data = try? JSONEncoder().encode(watches) { UserDefaults.standard.set(data, forKey: "alerts.watches") }
    }

    /// inPark: the park the phone is in now, if known. Rain alerts go out only for that park.
    func check(boards: [ParkBoard], weather: [String: WeatherService.RainOutlook], parkNames: [String: String],
               inPark: String?) {
        let rides = Dictionary(boards.flatMap { $0.rides + $0.greetings }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for w in watches {
            guard let r = rides[w.rideId] else { continue }
            let before = lastStatus[w.rideId]
            lastStatus[w.rideId] = r.status
            if w.statusChanges, let before, before != r.status {
                if r.status == .down {
                    send(key: "down-\(w.rideId)", title: "\(r.name) is down", body: "It stopped running. You'll get word when it's back up.")
                } else if r.status == .operating, before == .down {
                    send(key: "up-\(w.rideId)", title: "\(r.name) is back up", body: r.wait.map { "Standby is \($0) min." } ?? "It's running again.")
                }
            }
            if r.status == .operating, let wait = r.wait {
                let prev = lastWait[w.rideId]
                lastWait[w.rideId] = wait
                if wait <= w.maxWait, prev == nil || prev! > w.maxWait, recentlyFired("wait-\(w.rideId)", within: 3600) == false {
                    send(key: "wait-\(w.rideId)", title: "\(r.name): \(wait) min",
                         body: "Standby is at or under your \(w.maxWait) minutes.")
                }
            }
        }
        guard rainAlerts, let inPark else { return }
        for (parkId, o) in weather where parkId == inPark {
            guard let start = o.rainStarts, start.timeIntervalSinceNow < 3600 else { continue }
            guard !recentlyFired("rain-\(parkId)", within: 3 * 3600) else { continue }
            let mins = max(0, Int(start.timeIntervalSinceNow / 60))
            let name = parkNames[parkId] ?? "the park"
            send(key: "rain-\(parkId)", title: "Rain near \(name)",
                 body: mins < 5 ? "Rain is starting now." : "Rain expected in about \(mins) minutes (\(o.chance)% chance).")
        }
    }

    /// What to ride next, after you got off a ride (on screen too, as a banner).
    func sendNext(title: String, body: String) {
        send(key: "next", title: title, body: body)
    }

    /// A park hop suggestion, when ParkWait isn't on screen.
    func sendHop(key: String, title: String, body: String) {
        send(key: "hop-\(key)", title: title, body: body)
    }

    private func recentlyFired(_ key: String, within: TimeInterval) -> Bool {
        guard let t = lastFired[key] else { return false }
        return Date().timeIntervalSince(t) < within
    }

    private func send(key: String, title: String, body: String) {
        lastFired[key] = Date()
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        let req = UNNotificationRequest(identifier: "\(key)-\(Int(Date().timeIntervalSince1970))", content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    /// Asks once for notifications, for alerts the guest turned on before any ride watch.
    func askIfUndecided() {
        guard permission == .notDetermined else { return }
        requestPermission()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let isHop = response.notification.request.identifier.hasPrefix("hop-")
        Task { @MainActor in
            if isHop { self.onOpenHop?() }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}
