import Foundation
import Observation
import Security
import CryptoKit
#if canImport(UIKit)
import UIKit
#endif

// MARK: - What the home server sends back

struct ServerStatus: Decodable {
    struct Count: Decodable { let n: Int; let first: Double?; let last: Double? }
    struct ModelRun: Decodable { let ts: Double; let device: String; let holdoutMae: Double?; let rows: Int? }
    struct Job: Decodable { let ok: Bool; let error: String? }
    struct Network: Decodable { let ok: Bool; let message: String?; let externalIp: String?; let port: Int? }
    let version: String
    let network: Network?
    let readings: Count
    let model: ModelRun?
    let jobs: [String: Job]
}

struct ServerDays: Decodable {
    let days: [ServerDay]
}

struct ServerDay: Decodable, Identifiable {
    struct ParkDay: Decodable, Identifiable {
        var id: String { parkId }
        let parkId: String
        let park: String
        let expectedAverage: Double
        let index: Double?
    }
    var id: String { date }
    let date: String
    let holiday: String?
    let lightest: String
    let parks: [ParkDay]
}

struct ServerHeatmap: Decodable {
    struct Point: Decodable, Identifiable {
        let id: String
        let name: String
        let lat: Double
        let lon: Double
        let minutes: Double
        let land: String?
    }
    let source: String
    let points: [Point]
    /// Areas a show closes while it runs (only where a source says so), from the server.
    let closures: [ServerSoon.Closure]?
    let context: Context?

    struct Context: Decodable {
        let down: [ServerSoon.Down]
        let shows: [ServerSoon.Show]
    }
}

/// The next hour, ride by ride, from the home server's ride model (server/soon.py).
struct ServerSoon: Decodable {
    struct Ahead: Decodable {
        let inMinutes: Int
        let minutes: Double
        let usual: Double?
        enum CodingKeys: String, CodingKey { case inMinutes = "in", minutes, usual }
    }
    struct Ride: Decodable, Identifiable {
        let id: String
        let name: String?
        let lat: Double?
        let lon: Double?
        let land: String?
        let minutes: Double
        let usual: Double?
        let offUsual: Double?
        /// Far off its usual right now (either way).
        let abnormal: Bool?
        let ahead: [Ahead]
        /// Minutes from now when the line is predicted shortest in the next hour (0 when no drop is expected).
        let bestIn: Int
        let bestMinutes: Double
        let drop: Bool
        let stopRisk: Double?
        let stopLikely: Bool?
        let asOf: Double

        /// Predicted wait `m` minutes from now, read between the model's steps.
        func wait(inMinutes m: Double) -> Double {
            var pts: [(Double, Double)] = [(0, minutes)]
            pts += ahead.map { (Double($0.inMinutes), $0.minutes) }
            guard m > 0 else { return minutes }
            for (a, b) in zip(pts, pts.dropFirst()) where m <= b.0 {
                let f = (m - a.0) / max(1, b.0 - a.0)
                return a.1 + (b.1 - a.1) * f
            }
            return pts.last?.1 ?? minutes
        }

        /// Usual wait `m` minutes from now, from the nearest step.
        func usual(inMinutes m: Double) -> Double? {
            guard m > 5 else { return usual }
            return ahead.min { abs(Double($0.inMinutes) - m) < abs(Double($1.inMinutes) - m) }?.usual ?? usual
        }
    }
    struct Measured: Decodable {
        let miss10: Double?
        let miss10StaysSame: Double?
        let miss30: Double?
        let miss30StaysSame: Double?
        let miss60: Double?
        let miss60StaysSame: Double?
        let stopAuc: Double?
        let stopFlagRight: Double?
        let stopFlagCaught: Double?
        let testFrom: String?
    }
    struct Down: Decodable {
        let id: String
        let name: String?
        let lat: Double?
        let lon: Double?
    }
    struct Show: Decodable {
        let id: String
        let name: String?
        let kind: String?
        let startTs: Double
        let endTs: Double
        let lat: Double?
        let lon: Double?
        var key: String { "\(id)@\(Int(startTs))" }
    }
    struct Closure: Decodable {
        let show: String?
        let lat: Double
        let lon: Double
        let radiusM: Double
        let from: Double
        let to: Double
        let what: String
        let source: String
        var key: String { "\(show ?? "")@\(Int(from))" }
    }
    let parkId: String
    let rides: [Ride]
    /// False until the server has trained the ride model.
    let ready: Bool
    let measured: Measured?
    let down: [Down]
    let shows: [Show]
    let closures: [Closure]
}

struct ServerFlow: Decodable {
    struct Step: Decodable { let ts: Double; let minutes: Double }
    let lands: [String: [Step]]
}

struct ServerBest: Decodable {
    struct Slot: Decodable { let ts: Double; let minutes: Double }
    struct Ride: Decodable, Identifiable { let id: String; let name: String; let best: [Slot]; let peak: Double }
    let rides: [Ride]
}

/// ParkWait's predictions for one park, from the model trained on the server.
struct ServerPredictions: Decodable {
    struct Point: Decodable { let ts: Double; let minutes: Double }
    struct Ride: Decodable { let id: String; let name: String; let points: [Point] }
    struct Day: Decodable {
        let date: String
        let park: [Point]
        let rideCount: Int
        let rides: [Ride]?
    }
    struct Model: Decodable {
        let ts: Double
        let device: String?
        let rows: Int?
        /// Average miss in minutes on the newest 14 days of history, which training never saw.
        let miss: Double?
        /// How much of today's gap from the forecast carries over, by minutes ahead ("15", "60", ...).
        /// Empty from servers that move today's forecast from the live waits themselves.
        let sameDay: [String: Double]?
        /// Average miss by how many days ahead the forecast was made ("1" = today's, made the night before).
        let missByDays: [String: Double]?
        /// Today's forecast moved from the ride's newest wait: average miss by minutes ahead ("15", "60", ...).
        let sameDayMiss: [String: SameDayMiss]?
    }
    struct SameDayMiss: Decodable { let miss: Double; let unchanged: Double?; let pairs: Int? }
    let parkId: String
    let model: Model?
    let days: [Day]
}

struct ServerPlan: Decodable {
    struct Step: Decodable, Identifiable { let id: String; let name: String; let at: Double; let expectedWait: Double }
    let steps: [Step]
    let stepAllowanceMinutes: Double?
}

// MARK: - Client

/// The ParkWait server on the home PC, reached over the internet on its UPnP port, or on the home network when the
/// phone is at home. Paired by scanning the code the Windows app shows (a parkwait://pair link), or by typing the
/// address and key. The key carries the server certificate's fingerprint, and the app talks only to a server whose
/// certificate matches it. The pairing is kept in iCloud Keychain so the person's other devices pick it up.
@MainActor
@Observable
final class HomeServer {
    var address: String {
        didSet { UserDefaults.standard.set(address, forKey: "homeServer.address") }
    }
    var lanAddress: String {
        didSet { UserDefaults.standard.set(lanAddress, forKey: "homeServer.lan") }
    }
    var token: String {
        didSet { Keychain.set(token, for: "homeServer.token") }
    }
    /// The name the key was made for on the server (owner, partner, ...).
    private(set) var pairedAs: String? {
        didSet { UserDefaults.standard.set(pairedAs, forKey: "homeServer.name") }
    }
    private(set) var status: ServerStatus?
    private(set) var lastError: String?
    private(set) var checking = false
    /// Shown once after a pairing link is opened.
    var pairNotice: String?
    /// The result of the last pairing, for the scanner to show in place.
    private(set) var pairResult: String?
    /// True when the last call that worked went over the home network.
    private(set) var viaHome = false
    /// False until a call has worked since pairing; until then the home address is tried first.
    private var routeKnown = false

    static let defaultPort = 58737

    var isSetUp: Bool { !bases.isEmpty && key != nil }

    /// The key as typed: pw1.<token>.<certificate fingerprint>.
    var key: (token: String, fingerprint: String)? {
        let parts = token.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "pw1", !parts[1].isEmpty, parts[2].count == 64 else { return nil }
        return (String(parts[1]), parts[2].lowercased())
    }

    private var session: URLSession?
    private var sessionPin = ""
    private var pinned: PinnedTrust?

    init() {
        address = UserDefaults.standard.string(forKey: "homeServer.address") ?? ""
        lanAddress = UserDefaults.standard.string(forKey: "homeServer.lan") ?? ""
        token = Keychain.get("homeServer.token") ?? ""
        pairedAs = UserDefaults.standard.string(forKey: "homeServer.name")
        viaHome = UserDefaults.standard.bool(forKey: "homeServer.viaHome")
        routeKnown = UserDefaults.standard.bool(forKey: "homeServer.routeKnown")
        if token.isEmpty, let synced = Pairing.load() {
            address = synced.address
            lanAddress = synced.lan
            token = synced.key
            pairedAs = synced.name
        }
    }

    static func url(_ text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        s = "https://" + s
        guard var c = URLComponents(string: s), c.host?.isEmpty == false else { return nil }
        if c.port == nil { c.port = defaultPort }
        c.path = ""
        return c.url
    }

    /// The home network addresses: the server's code can carry several (a PC with a VPN or virtual adapters has
    /// more than one), kept comma-separated.
    var lanURLs: [URL] {
        var out: [URL] = []
        for part in lanAddress.split(separator: ",") {
            if let u = Self.url(String(part)), !out.contains(u) { out.append(u) }
        }
        return out
    }

    var baseURL: URL? { Self.url(address) ?? lanURLs.first }

    /// Where to try: home addresses first until a route has worked (the one that worked last leads them),
    /// then the internet address; after an internet call worked, that goes first.
    private var bases: [URL] {
        var home = lanURLs
        if let last = UserDefaults.standard.string(forKey: "homeServer.lastHome"),
           let i = home.firstIndex(where: { $0.absoluteString == last }) {
            home.insert(home.remove(at: i), at: 0)
        }
        let outside = Self.url(address).flatMap { home.contains($0) ? nil : $0 }
        guard let outside else { return home }
        return (viaHome || !routeKnown) ? home + [outside] : [outside] + home
    }

    /// First 8 characters of the certificate fingerprint in the key, as the server window shows it.
    var certificateID: String? { key.map { String($0.fingerprint.prefix(8)) } }

    // MARK: Pairing by code

    /// Opens a parkwait://pair link from the Windows app's code. Returns false if it isn't one.
    @discardableResult
    func apply(link: URL, announce: Bool = true) -> Bool {
        guard link.scheme?.lowercased() == "parkwait", link.host?.lowercased() == "pair",
              let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        func v(_ n: String) -> String? { items.first { $0.name == n }?.value?.trimmingCharacters(in: .whitespaces) }
        guard let k = v("key"), k.hasPrefix("pw1.") else { return false }
        let port = Int(v("port") ?? "") ?? Self.defaultPort
        func withPort(_ h: String?) -> String {
            guard let h, !h.isEmpty else { return "" }
            return h.contains(":") && !h.hasPrefix("[") ? "[\(h)]:\(port)" : "\(h):\(port)"
        }
        address = withPort(v("host"))
        // Every lan= the code carries, best first; each is tried.
        lanAddress = items.filter { $0.name == "lan" }
            .compactMap { $0.value?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.map { withPort($0) }
            .joined(separator: ", ")
        UserDefaults.standard.removeObject(forKey: "homeServer.lastHome")
        token = k
        pairedAs = v("name")
        viaHome = address.isEmpty
        routeKnown = false
        UserDefaults.standard.set(false, forKey: "homeServer.routeKnown")
        status = nil
        session = nil
        Pairing(address: address, lan: lanAddress, key: k, name: pairedAs).save()
        pairResult = nil
        Task {
            await check()
            let msg: String
            if let e = lastError {
                msg = "Paired, but the home server didn't answer yet. \(e)"
            } else {
                msg = "Connected to the home server" + (pairedAs.map { " as \($0)" } ?? "") + "."
            }
            pairResult = msg
            // The scanner shows its own result; a root alert over the Settings sheet would close it.
            if announce { pairNotice = msg }
        }
        return true
    }

    /// Keeps the internet address current when the router's address changes, and shares a typed pairing.
    private func learn(from s: ServerStatus) {
        guard let n = s.network, n.ok, let ip = n.externalIp, !Self.isPrivate(ip) else { return }
        let host = Self.url(address)?.host ?? ""
        if address.isEmpty || (Self.isIPAddress(host) && host != ip) {
            address = "\(ip):\(n.port ?? Self.defaultPort)"
            Pairing(address: address, lan: lanAddress, key: token, name: pairedAs).save()
        }
    }

    static func isIPAddress(_ s: String) -> Bool {
        var a = in_addr(), b = in6_addr()
        return inet_pton(AF_INET, s, &a) == 1 || inet_pton(AF_INET6, s, &b) == 1
    }

    static func isPrivate(_ ip: String) -> Bool {
        let p = ip.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4 else { return false }
        return p[0] == 10 || p[0] == 127 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168)
            || (p[0] == 100 && (64...127).contains(p[1])) || (p[0] == 169 && p[1] == 254)
    }

    private var deviceName: String {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #elseif os(macOS)
        return "Mac"
        #else
        return "Apple TV"
        #endif
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private func request(_ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws -> Data {
        let list = bases
        guard !list.isEmpty else { throw ServerError.notSetUp }
        guard let key else { throw token.isEmpty ? ServerError.notSetUp : ServerError.badKeyFormat }
        if session == nil || sessionPin != key.fingerprint {
            let trust = PinnedTrust(fingerprint: key.fingerprint)
            pinned = trust
            session = URLSession(configuration: .ephemeral, delegate: trust, delegateQueue: nil)
            sessionPin = key.fingerprint
        }
        let lans = Set(lanURLs)
        var failure: Error = ServerError.notSetUp
        var mismatch: ServerError?
        var tried: [ServerError.Attempt] = []
        for (i, base) in list.enumerated() {
            pinned?.forget(host: base.host ?? "")
            var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
            if !query.isEmpty { c.queryItems = query }
            let isHome = lans.contains(base)
            var r = URLRequest(url: c.url!, timeoutInterval: i < list.count - 1 ? (isHome ? 4 : 8) : 20)
            r.setValue("Bearer \(key.token)", forHTTPHeaderField: "Authorization")
            r.setValue(deviceName, forHTTPHeaderField: "X-ParkWait-Device")
            if let body {
                r.httpMethod = "POST"
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            do {
                let (data, resp) = try await session!.data(for: r)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                switch code {
                case 200:
                    if isHome { UserDefaults.standard.set(base.absoluteString, forKey: "homeServer.lastHome") }
                    if isHome != viaHome {
                        viaHome = isHome
                        UserDefaults.standard.set(isHome, forKey: "homeServer.viaHome")
                    }
                    if !routeKnown {
                        routeKnown = true
                        UserDefaults.standard.set(true, forKey: "homeServer.routeKnown")
                    }
                    return data
                case 401: throw ServerError.badToken
                case 429: throw ServerError.tooManyTries
                default: throw ServerError.http(code)
                }
            } catch let e as URLError {
                // A different certificate at this address is reported over any other failure; the other address is still tried.
                if let seen = pinned?.seen(host: base.host ?? "") {
                    mismatch = ServerError.certMismatch(host: base.host ?? "", seen: String(seen.prefix(8)),
                                                        expected: String(key.fingerprint.prefix(8)))
                }
                failure = e
                tried.append(.init(host: base.host ?? "?", home: isHome, error: e))
                continue
            }
        }
        if let mismatch { throw mismatch }
        if tried.count == list.count, !tried.isEmpty { throw ServerError.unreachable(tried) }
        throw failure
    }

    private func get<T: Decodable>(_ type: T.Type, _ path: String, query: [URLQueryItem] = []) async throws -> T {
        try Self.decoder.decode(T.self, from: try await request(path, query: query))
    }

    func check() async {
        checking = true
        defer { checking = false }
        do {
            let s = try await get(ServerStatus.self, "v1/status")
            status = s
            lastError = nil
            learn(from: s)
            Pairing(address: address, lan: lanAddress, key: token, name: pairedAs).save()
        } catch {
            status = nil
            lastError = ServerError.describe(error)
        }
    }

    func predictions(park: String, days: Int) async throws -> ServerPredictions {
        try await get(ServerPredictions.self, "v1/parks/\(park)/predictions", query: [.init(name: "days", value: String(days))])
    }
    func days() async throws -> [ServerDay] { try await get(ServerDays.self, "v1/days", query: [.init(name: "n", value: "14")]).days }
    /// Crowd heat now, or predicted `ahead` minutes from now by the ride model.
    func heatmap(park: String, ahead: Int? = nil) async throws -> ServerHeatmap {
        try await get(ServerHeatmap.self, "v1/parks/\(park)/heatmap",
                      query: ahead.map { [URLQueryItem(name: "ahead", value: String($0))] } ?? [])
    }
    /// The next hour, ride by ride: drops, far off usual, best time to be in line, stop risk.
    func soon(park: String) async throws -> ServerSoon { try await get(ServerSoon.self, "v1/parks/\(park)/soon") }
    func flow(park: String, date: String) async throws -> ServerFlow {
        try await get(ServerFlow.self, "v1/parks/\(park)/flow", query: [.init(name: "date", value: date)])
    }
    func best(park: String, date: String) async throws -> ServerBest {
        try await get(ServerBest.self, "v1/parks/\(park)/best", query: [.init(name: "date", value: date)])
    }
    /// One count of the MagicBands this phone heard near it, for the park it's in.
    func sendBands(park: String, bands: Int, windowSeconds: Int) async throws {
        let body: [String: Any] = ["bands": bands, "window_s": windowSeconds, "ts": Int(Date().timeIntervalSince1970)]
        _ = try await request("v1/parks/\(park)/bands", body: body)
    }
    /// One ride the phone saw you ride (minutes there, the wait shown then, the bands heard), for the
    /// busy-park correction the server learns.
    func sendRideTime(park: String, ride: String, at: Date, stayed: Double, posted: Int?, projected: Int?,
                      bands: Int?) async throws {
        var body: [String: Any] = ["ride": ride, "ts": Int(at.timeIntervalSince1970), "stayed": stayed]
        if let posted { body["posted"] = posted }
        if let projected { body["projected"] = projected }
        if let bands { body["bands"] = bands }
        _ = try await request("v1/parks/\(park)/ride-times", body: body)
    }
    /// How many minutes lines run over for each MagicBand above the usual count, learned from your rides.
    func busy() async throws -> ServerBusy { try await get(ServerBusy.self, "v1/busy") }
    /// Park beacon sightings, each tied to the phone's GPS fix when it heard them.
    func sendBeacons(park: String, reads: [[String: Any]]) async throws {
        _ = try await request("v1/parks/\(park)/beacons", body: ["reads": reads])
    }
    /// Where each beacon heard in a park most likely sits, from every paired phone's sightings.
    func beacons(park: String) async throws -> ServerBeacons { try await get(ServerBeacons.self, "v1/parks/\(park)/beacons") }
    /// Today's MagicBand counts for a park from every paired phone, in 15-minute slots.
    func bands(park: String) async throws -> ServerBands { try await get(ServerBands.self, "v1/parks/\(park)/bands") }
    func plan(park: String, date: String, rides: [String]?) async throws -> ServerPlan {
        var body: [String: Any] = ["date": date]
        if let rides { body["rides"] = rides }
        return try Self.decoder.decode(ServerPlan.self, from: try await request("v1/parks/\(park)/plan", body: body))
    }
}

/// MagicBands heard by the paired phones in one park (crowd density).
/// Where each park beacon most likely sits. A beacon is listed by the id this phone gave it and, separately,
/// by what it broadcasts ("payload:<hex>"); a wide spread means that id doesn't pin one place.
struct ServerBeacons: Decodable {
    struct Beacon: Decodable, Identifiable, Hashable {
        let id: String
        let lat: Double
        let lon: Double
        let spreadM: Double
        let reads: Int
        let bestRssi: Int
        let last: Double
        var point: GeoPoint { GeoPoint(latitude: lat, longitude: lon) }
    }
    let parkId: String
    let beacons: [Beacon]
    let stored: Int
}

/// The busy-park correction: extra minutes per MagicBand heard over the typical count, once learned.
struct ServerBusy: Decodable {
    /// Rides with a band count the server has.
    let rides: Int
    /// Rides it needs before the correction is used.
    let need: Int
    let ready: Bool
    let perBand: Double
    let typicalBands: Double?
}

struct ServerBands: Decodable {
    struct Count: Decodable {
        let bands: Double
        let counts: Int
    }
    struct Point: Decodable {
        let ts: Double
        let bands: Double
        let counts: Int
    }
    let parkId: String
    /// The average count over the last 15 minutes, nil without counts then.
    let now: Count?
    /// The usual for this quarter-hour on earlier days, nil until there are some.
    let usual: Count?
    let today: [Point]
    let stored: Int
}

enum ServerError: Error {
    case notSetUp, badToken, badKeyFormat, tooManyTries, http(Int)
    case certMismatch(host: String, seen: String, expected: String)
    /// Every address was tried and none answered; each one's reason is kept.
    case unreachable([Attempt])

    struct Attempt {
        let host: String
        let home: Bool
        let error: URLError
    }

    /// iOS and macOS stop calls to the home network when ParkWait isn't allowed Local Network access; the
    /// system says so in the error it hands back.
    static func localNetworkDenied(_ e: URLError) -> Bool {
        let info = (e as NSError).userInfo
        let path = info["_NSURLErrorNWPathKey"].map { String(describing: $0) } ?? ""
        let reason = info["_NSURLErrorNWResolutionReportKey"].map { String(describing: $0) } ?? ""
        return (path + reason).localizedCaseInsensitiveContains("local network prohibited")
            || (path + reason).localizedCaseInsensitiveContains("localnetworkdenied")
    }

    private static func short(_ u: URLError) -> String {
        switch u.code {
        case .timedOut: return "no answer"
        case .cannotConnectToHost: return "refused, nothing listening or blocked by a firewall"
        case .notConnectedToInternet: return "this device isn't on a network that reaches it"
        case .networkConnectionLost: return "connection dropped"
        case .cannotFindHost, .dnsLookupFailed: return "address not found"
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot:
            return "secure connection failed"
        default: return u.localizedDescription
        }
    }

    static func describe(_ e: Error) -> String {
        switch e {
        case ServerError.notSetUp: return "Scan the code on the home server, or add its address and your key."
        case ServerError.badToken: return "The home server didn't accept this key. It may have been revoked."
        case ServerError.badKeyFormat: return "That key isn't complete. It starts with pw1. and has two dots."
        case ServerError.tooManyTries: return "Too many wrong keys from this network. Wait 10 minutes."
        case ServerError.http(let c): return "The home server answered with error \(c)."
        case ServerError.certMismatch(let host, let seen, let expected):
            return "The server at \(host) has certificate ID \(seen), but your code is for \(expected). Scan the code in the server window again."
        case ServerError.unreachable(let tried):
            if tried.contains(where: { $0.home && localNetworkDenied($0.error) }) {
                #if os(macOS)
                return "Park Pulse isn't allowed on your local network, so it can't reach the home server. Turn on Park Pulse in System Settings > Privacy & Security > Local Network."
                #else
                return "Park Pulse isn't allowed on your local network, so it can't reach the home server. Turn on Local Network for Park Pulse in Settings > Privacy & Security > Local Network."
                #endif
            }
            let list = tried.map { "\($0.host) (\($0.home ? "home" : "internet"): \(short($0.error)))" }
            return "Can't reach the home server. Tried " + list.joined(separator: ", ") + "."
        case let u as URLError where u.code == .cancelled:
            return "The connection was stopped before the home server answered. Try Check connection again."
        case let u as URLError where u.code == .secureConnectionFailed || u.code == .serverCertificateUntrusted
            || u.code == .serverCertificateHasUnknownRoot:
            return "Couldn't make a secure connection to the home server (\(u.failingURL?.host ?? "unknown address"))."
        case let u as URLError where u.code == .timedOut || u.code == .cannotConnectToHost || u.code == .notConnectedToInternet:
            return "Can't reach the home server at that address and port."
        case is DecodingError: return "The home server sent something this version can't read."
        default: return e.localizedDescription
        }
    }
}

/// Accepts only the server whose certificate's SHA-256 matches the fingerprint in the person's key.
final class PinnedTrust: NSObject, URLSessionDelegate, @unchecked Sendable {
    let fingerprint: String
    private let lock = NSLock()
    private var mismatched: [String: String] = [:]
    init(fingerprint: String) { self.fingerprint = fingerprint }

    func forget(host: String) {
        lock.lock(); defer { lock.unlock() }
        mismatched[host] = nil
    }

    /// The other certificate's fingerprint, if the server at this host presented one that didn't match.
    func seen(host: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return mismatched[host]
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            return (.cancelAuthenticationChallenge, nil)
        }
        let der = SecCertificateCopyData(leaf) as Data
        let got = Self.sha256Hex(der)
        let host = challenge.protectionSpace.host
        lock.lock()
        if got == fingerprint { mismatched[host] = nil } else { mismatched[host] = got }
        lock.unlock()
        guard got == fingerprint else { return (.cancelAuthenticationChallenge, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// The pairing kept in iCloud Keychain, so the person's other Apple devices pick it up.
struct Pairing: Codable {
    var address: String
    var lan: String
    var key: String
    var name: String?

    private static let account = "homeServer.pairing"

    static func load() -> Pairing? {
        guard let s = Keychain.get(account, synced: true), let d = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Pairing.self, from: d)
    }

    func save() {
        guard let d = try? JSONEncoder().encode(self), let s = String(data: d, encoding: .utf8) else { return }
        Keychain.set(s, for: Self.account, synced: true)
    }
}

/// Small Keychain wrapper for the server key.
enum Keychain {
    private static let service = "com.lightwave.wait"

    private static func base(_ key: String, synced: Bool) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key]
        if synced {
            q[kSecAttrSynchronizable as String] = kCFBooleanTrue
            #if os(macOS)
            q[kSecUseDataProtectionKeychain as String] = true
            #endif
        }
        return q
    }

    static func get(_ key: String, synced: Bool = false) -> String? {
        var q = base(key, synced: synced)
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String, for key: String, synced: Bool = false) {
        let q = base(key, synced: synced)
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return }
        var add = q
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
