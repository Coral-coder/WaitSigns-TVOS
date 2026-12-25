import Foundation

/// What the iPhone sends the Watch: the park, the ride model's picks for the next hour, and the shortest
/// live waits. Kept small (WatchConnectivity application context).
struct WatchPayload: Codable, Equatable {
    struct Pick: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        /// shortNow, dropsSoon, longNow, mayStop
        var kind: String
        var title: String
        var detail: String
        var minutes: Int
    }
    struct Wait: Codable, Equatable {
        var name: String
        var minutes: Int
        var favorite: Bool
    }
    var park: String
    var at: Double
    var picks: [Pick]
    var waits: [Wait]

    static let key = "payload"

    func encoded() -> [String: Any] {
        guard let d = try? JSONEncoder().encode(self) else { return [:] }
        return [Self.key: d]
    }

    static func decode(_ ctx: [String: Any]) -> WatchPayload? {
        guard let d = ctx[key] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchPayload.self, from: d)
    }
}
