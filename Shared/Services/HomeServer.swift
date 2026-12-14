import Foundation
import Observation
import Security
import CryptoKit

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

/// The ParkWait server on the home PC, reached over the internet on its UPnP port. The address (IP, optional port)
/// and the person's key are entered in Settings. The key carries the server certificate's fingerprint, and the app
/// talks only to a server whose certificate matches it.
@MainActor
@Observable
final class HomeServer {
    var address: String {
        didSet { UserDefaults.standard.set(address, forKey: "homeServer.address") }
    }
    var token: String {
        didSet { Keychain.set(token, for: "homeServer.token") }
    }
    private(set) var status: ServerStatus?
    private(set) var lastError: String?
    private(set) var checking = false

    static let defaultPort = 58737

    var isSetUp: Bool { baseURL != nil && key != nil }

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
        token = Keychain.get("homeServer.token") ?? ""
    }

    var baseURL: URL? {
        var s = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        s = "https://" + s
        guard var c = URLComponents(string: s), c.host?.isEmpty == false else { return nil }
        if c.port == nil { c.port = Self.defaultPort }
        c.path = ""
        return c.url
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private func request(_ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws -> Data {
        guard let base = baseURL else { throw ServerError.notSetUp }
        guard let key else { throw token.isEmpty ? ServerError.notSetUp : ServerError.badKeyFormat }
        if session == nil || sessionPin != key.fingerprint {
            session = URLSession(configuration: .ephemeral, delegate: PinnedTrust(fingerprint: key.fingerprint), delegateQueue: nil)
            sessionPin = key.fingerprint
        }
        var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query }
        var r = URLRequest(url: c.url!, timeoutInterval: 20)
        r.setValue("Bearer \(key.token)", forHTTPHeaderField: "Authorization")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await session!.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: return data
        case 401: throw ServerError.badToken
        case 429: throw ServerError.tooManyTries
        default: throw ServerError.http(code)
        }
    }

    private func get<T: Decodable>(_ type: T.Type, _ path: String, query: [URLQueryItem] = []) async throws -> T {
        try Self.decoder.decode(T.self, from: try await request(path, query: query))
    }

    func check() async {
        checking = true
        defer { checking = false }
        do {
            status = try await get(ServerStatus.self, "v1/status")
            lastError = nil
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
        case ServerError.notSetUp: return "Add the home server's IP address and your key."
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

/// Small Keychain wrapper for the server key.
enum Keychain {
    private static let service = "com.lightwave.wait"

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecReturnData as String: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
