import Foundation
import Observation
import Security

// MARK: - What the home server sends back

struct ServerStatus: Decodable {
    struct Count: Decodable { let n: Int; let first: Double?; let last: Double? }
    struct ModelRun: Decodable { let ts: Double; let device: String; let holdoutMae: Double?; let rows: Int? }
    struct Job: Decodable { let ok: Bool; let error: String? }
    let version: String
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

/// The ParkWait server on the home PC, reached over Tailscale. Address and token are entered in Settings.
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

    var isSetUp: Bool { baseURL != nil && !token.isEmpty }

    init() {
        address = UserDefaults.standard.string(forKey: "homeServer.address") ?? ""
        token = Keychain.get("homeServer.token") ?? ""
    }

    var baseURL: URL? {
        var s = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = "http://" + s }
        guard var c = URLComponents(string: s), c.host?.isEmpty == false else { return nil }
        if c.port == nil && c.scheme == "http" { c.port = 8737 }
        c.path = ""
        return c.url
    }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private func request(_ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws -> Data {
        guard let base = baseURL, !token.isEmpty else { throw ServerError.notSetUp }
        var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query }
        var r = URLRequest(url: c.url!, timeoutInterval: 20)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200: return data
        case 401: throw ServerError.badToken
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
    case notSetUp, badToken, http(Int)

    static func describe(_ e: Error) -> String {
        switch e {
        case ServerError.notSetUp: return "Add the home server's address and token."
        case ServerError.badToken: return "The home server didn't accept the token."
        case ServerError.http(let c): return "The home server answered with error \(c)."
        case let u as URLError where u.code == .timedOut || u.code == .cannotConnectToHost || u.code == .notConnectedToInternet:
            return "Can't reach the home server. Check Tailscale is on."
        case is DecodingError: return "The home server sent something this version can't read."
        default: return e.localizedDescription
        }
    }
}

/// Small Keychain wrapper for the server token.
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
