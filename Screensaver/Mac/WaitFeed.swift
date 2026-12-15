import Foundation
import CryptoKit
import Security
import ScreenSaver
import SwiftUI

// MARK: - What the saver shows

struct Ride: Hashable {
    let name: String
    let minutes: Int
}

struct ParkBoard: Hashable {
    let id: String
    let name: String
    let rides: [Ride]
}

struct FeedResult {
    var boards: [ParkBoard]
    var updated: Date
    var credit: String?
}

struct FeedError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

// MARK: - Options

struct SaverSettings {
    static let moduleName = "com.lightwave.wait.saver"

    var address: String
    var key: String

    static func load() -> SaverSettings {
        let d = ScreenSaverDefaults(forModuleWithName: moduleName)
        return SaverSettings(address: d?.string(forKey: "address") ?? "",
                             key: d?.string(forKey: "key") ?? "")
    }

    func save() {
        guard let d = ScreenSaverDefaults(forModuleWithName: SaverSettings.moduleName) else { return }
        d.set(address.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "address")
        d.set(key.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "key")
        d.synchronize()
    }
}

/// The home server, read from the options. nil means no server is set up.
struct ServerConfig {
    let baseURL: URL
    let host: String
    let token: String
    let pin: String

    static let defaultPort = 58737

    static func parse(address rawAddress: String, key rawKey: String) throws -> ServerConfig? {
        var address = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        var key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // The pairing link the Windows app copies (parkwait://pair?...) can go in the Key field on its own.
        if key.lowercased().hasPrefix("parkwait://"), let link = URLComponents(string: key) {
            func v(_ n: String) -> String? { link.queryItems?.first { $0.name == n }?.value }
            let linkPort = v("port") ?? String(defaultPort)
            if address.isEmpty, let h = v("host") ?? v("lan"), !h.isEmpty {
                address = h.contains(":") ? "[\(h)]:\(linkPort)" : "\(h):\(linkPort)"
            }
            key = v("key") ?? ""
        }
        if address.isEmpty && key.isEmpty { return nil }
        if address.isEmpty { throw FeedError("Add the server address in Options") }
        if key.isEmpty { throw FeedError("Add the server key in Options") }

        // Key: pw1.<token>.<sha256hex>
        let parts = key.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, parts[0] == "pw1" else {
            throw FeedError("The key in Options isn't a Park Pulse key")
        }
        let pin = parts[parts.count - 1].lowercased()
        let token = parts[1..<(parts.count - 1)].joined(separator: ".")
        guard pin.count == 64, pin.allSatisfy({ $0.isHexDigit }), !token.isEmpty else {
            throw FeedError("The key in Options isn't a Park Pulse key")
        }

        // Address: host, IP, host:port, [v6]:port. Always https.
        var a = address
        for prefix in ["https://", "http://"] where a.lowercased().hasPrefix(prefix) {
            a = String(a.dropFirst(prefix.count))
        }
        if let slash = a.firstIndex(of: "/") { a = String(a[..<slash]) }

        var hostPart = a
        var port = defaultPort
        if a.hasPrefix("[") {
            guard let close = a.firstIndex(of: "]") else { throw FeedError("The server address isn't valid") }
            hostPart = String(a[...close])
            let rest = a[a.index(after: close)...]
            if rest.hasPrefix(":") {
                guard let p = Int(rest.dropFirst()) else { throw FeedError("The server port isn't valid") }
                port = p
            }
        } else {
            let colons = a.filter { $0 == ":" }.count
            if colons == 1, let i = a.firstIndex(of: ":") {
                hostPart = String(a[..<i])
                guard let p = Int(a[a.index(after: i)...]) else { throw FeedError("The server port isn't valid") }
                port = p
            } else if colons > 1 {
                hostPart = "[\(a)]"
            }
        }
        guard !hostPart.isEmpty, (1...65535).contains(port),
              let url = URL(string: "https://\(hostPart):\(port)") else {
            throw FeedError("The server address isn't valid")
        }
        return ServerConfig(baseURL: url, host: hostPart, token: token, pin: pin)
    }
}

// MARK: - Certificate pinning (home server only)

final class PinningDelegate: NSObject, URLSessionDelegate {
    let pin: String

    init(pin: String) {
        self.pin = pin.lowercased()
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            return (.performDefaultHandling, nil)
        }
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            return (.cancelAuthenticationChallenge, nil)
        }
        let der = SecCertificateCopyData(leaf) as Data
        let hex = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        if hex == pin {
            return (.useCredential, URLCredential(trust: trust))
        }
        return (.cancelAuthenticationChallenge, nil)
    }
}

// MARK: - JSON shapes

private struct ServerParks: Decodable {
    struct Park: Decodable {
        let id: String
        let name: String
        let destination: String?
    }
    let parks: [Park]
}

private struct ServerLive: Decodable {
    struct Item: Decodable {
        let name: String
        let type: String?
        let status: String?
        let standby: Double?
        let ts: Double?
    }
    let items: [Item]
}

private struct WikiDestinations: Decodable {
    struct Park: Decodable {
        let id: String
        let name: String
    }
    struct Destination: Decodable {
        let id: String
        let name: String
        let parks: [Park]?
    }
    let destinations: [Destination]
}

private struct WikiLive: Decodable {
    struct Standby: Decodable { let waitTime: Double? }
    struct Queue: Decodable { let STANDBY: Standby? }
    struct Item: Decodable {
        let name: String
        let entityType: String?
        let status: String?
        let queue: Queue?
    }
    let liveData: [Item]?
}

// MARK: - Fetching

final class WaitFeed: @unchecked Sendable {
    private let server: ServerConfig?
    private let serverSession: URLSession?
    private let publicSession: URLSession

    private static let wikiNeedles = ["walt disney world", "disneyland resort", "universal orlando"]

    init(server: ServerConfig?) {
        self.server = server
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpAdditionalHeaders = ["User-Agent": "ParkWait-Screensaver/1.0"]
        publicSession = URLSession(configuration: config)
        if let server {
            serverSession = URLSession(configuration: config,
                                       delegate: PinningDelegate(pin: server.pin),
                                       delegateQueue: nil)
        } else {
            serverSession = nil
        }
    }

    func invalidate() {
        serverSession?.invalidateAndCancel()
        publicSession.invalidateAndCancel()
    }

    func fetch() async throws -> FeedResult {
        if let server, let serverSession {
            return try await fetchServer(server, session: serverSession)
        }
        return try await fetchWiki()
    }

    private func fetchServer(_ server: ServerConfig, session: URLSession) async throws -> FeedResult {
        let source = "Your server"
        let parksURL = server.baseURL.appendingPathComponent("v1").appendingPathComponent("parks")
        let parks = try await getJSON(ServerParks.self, url: parksURL, session: session,
                                      token: server.token, source: source, host: server.host, pinned: true)
        var boards: [ParkBoard] = []
        var newest: Double = 0
        var firstError: Error?
        for park in parks.parks {
            let url = parksURL.appendingPathComponent(park.id).appendingPathComponent("live")
            do {
                let live = try await getJSON(ServerLive.self, url: url, session: session,
                                             token: server.token, source: source, host: server.host, pinned: true)
                var rides: [Ride] = []
                for item in live.items {
                    guard item.type == "ATTRACTION", item.status == "OPERATING",
                          let standby = item.standby else { continue }
                    rides.append(Ride(name: item.name, minutes: Int(standby.rounded())))
                    if let ts = item.ts { newest = max(newest, ts > 1e12 ? ts / 1000 : ts) }
                }
                if !rides.isEmpty {
                    boards.append(ParkBoard(id: park.id, name: park.name, rides: sorted(rides)))
                }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if boards.isEmpty, let firstError { throw firstError }
        let updated = newest > 0 ? Date(timeIntervalSince1970: newest) : Date()
        return FeedResult(boards: boards, updated: updated, credit: nil)
    }

    private func fetchWiki() async throws -> FeedResult {
        let source = "ThemeParks.wiki"
        let host = "api.themeparks.wiki"
        guard let destURL = URL(string: "https://api.themeparks.wiki/v1/destinations") else {
            throw FeedError("Bad address")
        }
        let dests = try await getJSON(WikiDestinations.self, url: destURL, session: publicSession,
                                      token: nil, source: source, host: host, pinned: false)
        let wanted = dests.destinations.filter { d in
            let n = d.name.lowercased()
            return WaitFeed.wikiNeedles.contains { n.contains($0) }
        }
        var boards: [ParkBoard] = []
        var firstError: Error?
        for dest in wanted {
            let parks = (dest.parks ?? []).sorted { $0.name < $1.name }
            for park in parks {
                guard let url = URL(string: "https://api.themeparks.wiki/v1/entity/\(park.id)/live") else { continue }
                do {
                    let live = try await getJSON(WikiLive.self, url: url, session: publicSession,
                                                 token: nil, source: source, host: host, pinned: false)
                    var rides: [Ride] = []
                    for item in live.liveData ?? [] {
                        guard item.entityType == "ATTRACTION", item.status == "OPERATING",
                              let wait = item.queue?.STANDBY?.waitTime else { continue }
                        rides.append(Ride(name: item.name, minutes: Int(wait.rounded())))
                    }
                    if !rides.isEmpty {
                        boards.append(ParkBoard(id: park.id, name: park.name, rides: sorted(rides)))
                    }
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
        }
        if boards.isEmpty, let firstError { throw firstError }
        return FeedResult(boards: boards, updated: Date(), credit: "Data: ThemeParks.wiki")
    }

    private func sorted(_ rides: [Ride]) -> [Ride] {
        rides.sorted { a, b in
            a.minutes != b.minutes ? a.minutes < b.minutes : a.name < b.name
        }
    }

    private func getJSON<T: Decodable>(_ type: T.Type, url: URL, session: URLSession, token: String?,
                                       source: String, host: String, pinned: Bool) async throws -> T {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch {
            throw FeedError(describe(error, source: source, host: host, pinned: pinned))
        }
        let (data, response) = result
        guard let http = response as? HTTPURLResponse else {
            throw FeedError("\(source) sent an answer Park Pulse couldn't read")
        }
        guard (200..<300).contains(http.statusCode) else {
            var detail = "HTTP \(http.statusCode)"
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let d = obj["detail"] as? String, !d.isEmpty {
                detail = d
            }
            throw FeedError("\(source) said: \(detail)")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw FeedError("\(source) sent data Park Pulse couldn't read")
        }
    }

    private func describe(_ error: Error, source: String, host: String, pinned: Bool) -> String {
        guard let e = error as? URLError else { return "No connection to \(source)" }
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost:
            return "No internet connection"
        case .cannotFindHost, .dnsLookupFailed:
            return "Can't find \(host)"
        case .cannotConnectToHost:
            return "Can't connect to \(host)"
        case .timedOut:
            return "\(source) didn't answer in time"
        case .cancelled, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .secureConnectionFailed:
            return pinned ? "The server's certificate doesn't match the key" : "Secure connection to \(source) failed"
        default:
            return "No connection to \(source)"
        }
    }
}

// MARK: - Model the view watches

@MainActor
final class SaverModel: ObservableObject {
    @Published private(set) var boards: [ParkBoard] = []
    @Published private(set) var index = 0
    @Published private(set) var updated: Date?
    @Published private(set) var credit: String?
    @Published private(set) var problem: String?
    @Published private(set) var loading = true
    @Published private(set) var now = Date()

    private var feed: WaitFeed?
    private var configProblem: String?
    private var refreshTask: Task<Void, Never>?
    private var rotateTask: Task<Void, Never>?
    private var running = false

    static let rotateSeconds: UInt64 = 12
    static let refreshSeconds: UInt64 = 300

    var currentBoard: ParkBoard? {
        guard !boards.isEmpty else { return nil }
        return boards[index % boards.count]
    }

    func reloadSettings() {
        feed?.invalidate()
        feed = nil
        let s = SaverSettings.load()
        do {
            let server = try ServerConfig.parse(address: s.address, key: s.key)
            feed = WaitFeed(server: server)
            configProblem = nil
        } catch let e as FeedError {
            configProblem = e.message
        } catch {
            configProblem = "The options couldn't be read"
        }
        boards = []
        index = 0
        updated = nil
        credit = nil
        problem = configProblem
        loading = configProblem == nil
        if running {
            refreshTask?.cancel()
            refreshTask = nil
            startRefreshLoop()
        }
    }

    func start() {
        guard !running else { return }
        running = true
        startRefreshLoop()
        rotateTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: SaverModel.rotateSeconds * 1_000_000_000)
                if Task.isCancelled { break }
                self?.advance()
            }
        }
    }

    func stop() {
        running = false
        refreshTask?.cancel()
        rotateTask?.cancel()
        refreshTask = nil
        rotateTask = nil
    }

    private func startRefreshLoop() {
        guard configProblem == nil else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: SaverModel.refreshSeconds * 1_000_000_000)
            }
        }
    }

    private func refresh() async {
        guard let feed else { return }
        do {
            let result = try await feed.fetch()
            if Task.isCancelled { return }
            let currentID = currentBoard?.id
            boards = result.boards
            if let currentID, let i = result.boards.firstIndex(where: { $0.id == currentID }) {
                index = i
            } else {
                index = 0
            }
            updated = result.updated
            credit = result.credit
            problem = result.boards.isEmpty ? "No rides are posting waits right now" : nil
        } catch let e as FeedError {
            if Task.isCancelled { return }
            problem = e.message
        } catch {
            if Task.isCancelled { return }
            problem = "Couldn't get waits"
        }
        loading = false
        now = Date()
    }

    private func advance() {
        now = Date()
        guard boards.count > 1 else { return }
        withAnimation(.easeInOut(duration: 1.2)) {
            index = (index + 1) % boards.count
        }
    }
}
