#if os(iOS)
import Foundation
import Observation

/// Park beacons: every Disney broadcast that isn't a guest band (pings, cues, fixed beacons), heard while
/// ParkWait is open in a park.
///
/// Mapping: while the phone has a good GPS fix (15 m or better), each beacon heard is tied to that fix and sent
/// to the home server, at most one reading per beacon every 10 seconds (its strongest), in batches. The server
/// works out where each beacon sits from every phone's readings.
///
/// Position: with the server's beacon map loaded, the beacons heard in the last 8 seconds give a position,
/// used only while GPS is loose or stale.
@MainActor
@Observable
final class BeaconLog {
    struct Heard: Identifiable {
        let id: String
        var payload: String
        var rssi: Int
        var at: Date
        var count: Int
    }

    /// Beacons heard in the last minute, newest sighting each, for the debug screen.
    private(set) var nearby: [String: Heard] = [:]
    private(set) var sentReads = 0
    private(set) var sentAt: Date?
    private(set) var problem: String?
    /// The server's beacon map for the park the phone is in.
    private(set) var map: ServerBeacons?
    private(set) var mapAt: Date?
    /// The newest beacon position and how many beacons it came from.
    private(set) var fix: (point: GeoPoint, beacons: Int, at: Date)?

    /// Send readings to the home server (the setting "Send park beacons to my server").
    var streaming = true

    @ObservationIgnored private var window: [String: [String: Any]] = [:]
    @ObservationIgnored private var outbox: [[String: Any]] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var sending = false

    /// Beacons with a spread wider than this (metres) don't pin a place, so they don't count for position.
    static let usableSpread = 20.0
    static let maxOutbox = 2000

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        window.removeAll()
    }

    /// Supplied by the model: the park the phone is in, the location service and the home server.
    @ObservationIgnored var park: () -> String? = { nil }
    @ObservationIgnored weak var location: LocationService?
    @ObservationIgnored var server: HomeServer?

    func note(sender: UUID, body: Data, rssi: Int) {
        let id = sender.uuidString
        let payload = body.map { String(format: "%02X", $0) }.joined()
        let now = Date()
        var h = nearby[id] ?? Heard(id: id, payload: payload, rssi: rssi, at: now, count: 0)
        h.payload = payload
        h.rssi = rssi
        h.at = now
        h.count += 1
        nearby[id] = h

        guard streaming, park() != nil, let loc = location, loc.gpsGoodForBeacons,
              let g = loc.gps, let acc = loc.gpsAccuracy else { return }
        if let old = window[id], let r = old["r"] as? Int, r >= rssi { return }
        window[id] = ["b": id, "p": payload, "r": rssi, "lat": g.latitude, "lon": g.longitude,
                      "acc": (acc * 10).rounded() / 10, "ts": Int(now.timeIntervalSince1970)]
    }

    private func tick() {
        let now = Date()
        nearby = nearby.filter { now.timeIntervalSince($0.value.at) < 60 }
        if !window.isEmpty {
            outbox.append(contentsOf: window.values)
            window.removeAll()
            if outbox.count > Self.maxOutbox { outbox.removeFirst(outbox.count - Self.maxOutbox) }
        }
        if !streaming { outbox.removeAll() }
        if let p = park() {
            if outbox.count >= 100 || (!outbox.isEmpty && now.timeIntervalSince(sentAt ?? .distantPast) >= 30) {
                send(park: p)
            }
            if map?.parkId != p || now.timeIntervalSince(mapAt ?? .distantPast) > 600 { loadMap(park: p) }
            position(now: now)
        }
    }

    private func send(park: String) {
        guard !sending, let server, server.isSetUp else {
            if server?.isSetUp == false { problem = "Pair the home server to keep beacon readings." }
            return
        }
        let batch = Array(outbox.prefix(500))
        sending = true
        Task {
            defer { sending = false }
            do {
                try await server.sendBeacons(park: park, reads: batch)
                outbox.removeFirst(min(batch.count, outbox.count))
                sentReads += batch.count
                sentAt = Date()
                problem = nil
            } catch {
                problem = ServerError.describe(error)
            }
        }
    }

    func loadMap(park: String) {
        guard let server, server.isSetUp else { return }
        mapAt = Date()
        Task {
            if let m = try? await server.beacons(park: park) { map = m }
        }
    }

    private func position(now: Date) {
        guard let map else { return }
        let places = Dictionary(map.beacons.filter { $0.spreadM <= Self.usableSpread && $0.reads >= 3 }
            .map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var wsum = 0.0, lat = 0.0, lon = 0.0, n = 0
        for h in nearby.values where now.timeIntervalSince(h.at) < 8 {
            guard let b = places[h.id] ?? places["payload:" + h.payload] else { continue }
            let w = pow(10, Double(h.rssi + 100) / 20)
            wsum += w
            lat += w * b.lat
            lon += w * b.lon
            n += 1
        }
        guard n > 0, wsum > 0 else { return }
        let p = GeoPoint(latitude: lat / wsum, longitude: lon / wsum)
        fix = (p, n, now)
        location?.beaconFix(p)
    }
}
#endif
