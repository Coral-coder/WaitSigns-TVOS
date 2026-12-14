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
    /// True when the last call that worked went over the home network.
    private(set) var viaHome = false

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

    init() {
        address = UserDefaults.standard.string(forKey: "homeServer.address") ?? ""
        lanAddress = UserDefaults.standard.string(forKey: "homeServer.lan") ?? ""
        token = Keychain.get("homeServer.token") ?? ""
        pairedAs = UserDefaults.standard.string(forKey: "homeServer.name")
        viaHome = UserDefaults.standard.bool(forKey: "homeServer.viaHome")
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

    var baseURL: URL? { Self.url(address) ?? Self.url(lanAddress) }

    /// Where to try, the one that worked last first.
    private var bases: [URL] {
        var list = [Self.url(address), Self.url(lanAddress)].compactMap { $0 }
        if list.count == 2 && list[0] == list[1] { list.removeLast() }
        if viaHome && list.count == 2 { list.reverse() }
        return list
    }

    // MARK: Pairing by code

    /// Opens a parkwait://pair link from the Windows app's code. Returns false if it isn't one.
    @discardableResult
    func apply(link: URL) -> Bool {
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
        lanAddress = withPort(v("lan"))
        token = k
        pairedAs = v("name")
        viaHome = address.isEmpty
        status = nil
        session = nil
        Pairing(address: address, lan: lanAddress, key: k, name: pairedAs).save()
        Task {
            await check()
            if let e = lastError {
                pairNotice = "Paired, but the home server didn't answer yet. \(e)"
            } else {
                pairNotice = "Connected to the home server" + (pairedAs.map { " as \($0)" } ?? "") + "."
            }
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
            session = URLSession(configuration: .ephemeral, delegate: PinnedTrust(fingerprint: key.fingerprint), delegateQueue: nil)
            sessionPin = key.fingerprint
        }
        let lan = Self.url(lanAddress)
        var failure: Error = ServerError.notSetUp
        for (i, base) in list.enumerated() {
            var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
            if !query.isEmpty { c.queryItems = query }
            var r = URLRequest(url: c.url!, timeoutInterval: i < list.count - 1 ? 8 : 20)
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
                    let home = base == lan
                    if home != viaHome {
                        viaHome = home
                        UserDefaults.standard.set(home, forKey: "homeServer.viaHome")
                    }
                    return data
                case 401: throw ServerError.badToken
                case 429: throw ServerError.tooManyTries
                default: throw ServerError.http(code)
                }
            } catch let e as URLError where Self.unreachable(e) && i < list.count - 1 {
                failure = e
                continue
            }
        }
        throw failure
    }

    private static func unreachable(_ e: URLError) -> Bool {
        [.timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .dnsLookupFailed,
         .notConnectedToInternet, .internationalRoamingOff, .dataNotAllowed].contains(e.code)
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

    func days() async throws -> [ServerDay] { try await get(ServerDays.self, "v1/days", query: [.init(name: "n", value: "14")]).days }
    func heatmap(park: String) async throws -> ServerHeatmap { try await get(ServerHeatmap.self, "v1/parks/\(park)/heatmap") }
    func flow(park: String, date: String) async throws -> ServerFlow {
        try await get(ServerFlow.self, "v1/parks/\(park)/flow", query: [.init(name: "date", value: date)])
    }
    func best(park: String, date: String) async throws -> ServerBest {
        try await get(ServerBest.self, "v1/parks/\(park)/best", query: [.init(name: "date", value: date)])
    }
    func plan(park: String, date: String, rides: [String]?) async throws -> ServerPlan {
        var body: [String: Any] = ["date": date]
        if let rides { body["rides"] = rides }
        return try Self.decoder.decode(ServerPlan.self, from: try await request("v1/parks/\(park)/plan", body: body))
    }
}

enum ServerError: Error {
    case notSetUp, badToken, badKeyFormat, tooManyTries, http(Int)

    static func describe(_ e: Error) -> String {
        switch e {
        case ServerError.notSetUp: return "Scan the code on the home server, or add its address and your key."
        case ServerError.badToken: return "The home server didn't accept this key. It may have been revoked."
        case ServerError.badKeyFormat: return "That key isn't complete. It starts with pw1. and has two dots."
        case ServerError.tooManyTries: return "Too many wrong keys from this network. Wait 10 minutes."
        case ServerError.http(let c): return "The home server answered with error \(c)."
        case let u as URLError where u.code == .cancelled || u.code == .serverCertificateUntrusted
            || u.code == .serverCertificateHasUnknownRoot || u.code == .secureConnectionFailed:
            return "The server's certificate doesn't match your key."
        case let u as URLError where u.code == .timedOut || u.code == .cannotConnectToHost || u.code == .notConnectedToInternet:
            return "Can't reach the home server at that address and port."
        case is DecodingError: return "The home server sent something this version can't read."
        default: return e.localizedDescription
        }
    }
}

/// Accepts only the server whose certificate's SHA-256 matches the fingerprint in the person's key.
final class PinnedTrust: NSObject, URLSessionDelegate {
    let fingerprint: String
    init(fingerprint: String) { self.fingerprint = fingerprint }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            return (.cancelAuthenticationChallenge, nil)
        }
        let der = SecCertificateCopyData(leaf) as Data
        guard Self.sha256Hex(der) == fingerprint else { return (.cancelAuthenticationChallenge, nil) }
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
