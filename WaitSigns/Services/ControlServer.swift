import Foundation
import Network
import Observation

struct HTTPRequest: @unchecked Sendable {
    var method: String
    var path: String
    var query: [String: String]
    var headers: [String: String]
    /// Small bodies (settings, commands).
    var body: Data
    /// Large uploads land here instead of in memory.
    var bodyFile: URL?
}

struct HTTPResponse: Sendable {
    var status: Int
    var contentType: String
    var body: Data

    static func json(_ object: Any, status: Int = 200) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        return HTTPResponse(status: status, contentType: "application/json", body: data)
    }

    static func jsonData(_ data: Data) -> HTTPResponse {
        HTTPResponse(status: 200, contentType: "application/json", body: data)
    }

    static func error(_ status: Int, _ message: String) -> HTTPResponse {
        json(["error": message], status: status)
    }

    static func html(_ text: String) -> HTTPResponse {
        HTTPResponse(status: 200, contentType: "text/html; charset=utf-8", body: Data(text.utf8))
    }
}

/// A small HTTP server on the home network, so a phone can set up the sign and send photos and
/// shows. Every /api call needs the 4-digit code shown on the TV.
@MainActor
@Observable
final class ControlServer {
    private(set) var port: UInt16?
    private(set) var problem: String?
    private(set) var addresses: [String] = []

    typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse
    private var listener: NWListener?
    private var handler: Handler?
    nonisolated static let preferredPort: UInt16 = 8080
    nonisolated static let queue = DispatchQueue(label: "waitsigns.control")

    var url: String? {
        guard let port, let ip = addresses.first else { return nil }
        return "http://\(ip):\(port)/"
    }

    func start(handler: @escaping Handler) {
        self.handler = handler
        guard listener == nil else { return }
        open(port: Self.preferredPort)
    }

    func refreshAddresses() {
        addresses = LocalAddress.ipv4()
    }

    private func open(port wanted: UInt16?) {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let l: NWListener
            if let wanted, let p = NWEndpoint.Port(rawValue: wanted) {
                l = try NWListener(using: params, on: p)
            } else {
                l = try NWListener(using: params)
            }
            l.service = NWListener.Service(name: "Wait Signs", type: "_waitsigns._tcp")
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in self?.listenerChanged(state, wanted: wanted) }
            }
            l.newConnectionHandler = { [weak self] conn in
                Task { @MainActor in
                    guard let handler = self?.handler else { conn.cancel(); return }
                    HTTPConnection(conn, handler: handler).start()
                }
            }
            listener = l
            l.start(queue: Self.queue)
        } catch {
            if wanted != nil {
                open(port: nil)
            } else {
                problem = "Phone control couldn't start: \(error.localizedDescription)"
            }
        }
    }

    private func listenerChanged(_ state: NWListener.State, wanted: UInt16?) {
        switch state {
        case .ready:
            port = listener?.port?.rawValue
            problem = nil
            refreshAddresses()
        case .failed(let err):
            listener?.cancel()
            listener = nil
            port = nil
            if wanted != nil {
                open(port: nil) // 8080 taken: let the system pick a port
            } else {
                problem = "Phone control stopped: \(err.localizedDescription)"
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    if self.listener == nil { self.open(port: Self.preferredPort) }
                }
            }
        default:
            break
        }
    }
}

/// One HTTP exchange: read the request (streaming big uploads to a file), answer, close.
final class HTTPConnection: @unchecked Sendable {
    private let conn: NWConnection
    private let handler: ControlServer.Handler
    private var buffer = Data()
    private var request: HTTPRequest?
    private var remaining = 0
    private var fileHandle: FileHandle?
    private var memoryBody = Data()
    /// Upload file not yet handed to the app; deleted if the exchange fails.
    private var pendingFile: URL?
    private var selfRef: HTTPConnection?

    static let maxHeader = 32 * 1024
    static let maxMemoryBody = 2 * 1024 * 1024
    static let maxUpload: Int64 = 20 * 1024 * 1024 * 1024

    init(_ conn: NWConnection, handler: @escaping ControlServer.Handler) {
        self.conn = conn
        self.handler = handler
    }

    func start() {
        selfRef = self
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.finish()
            default: break
            }
        }
        conn.start(queue: ControlServer.queue)
        readHeader()
    }

    private func finish() {
        dropPendingFile()
        selfRef = nil
    }

    private func dropPendingFile() {
        try? fileHandle?.close()
        fileHandle = nil
        if let file = pendingFile { try? FileManager.default.removeItem(at: file) }
        pendingFile = nil
    }

    private func readHeader() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data { self.buffer.append(data) }
            if let range = self.buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = self.buffer.subdata(in: 0..<range.lowerBound)
                let rest = self.buffer.subdata(in: range.upperBound..<self.buffer.count)
                self.buffer = Data()
                self.parseHead(head, rest: rest)
            } else if self.buffer.count > Self.maxHeader || done || error != nil {
                self.respond(.error(400, "Bad request"))
            } else {
                self.readHeader()
            }
        }
    }

    private func parseHead(_ head: Data, rest: Data) {
        let text = String(decoding: head, as: UTF8.self)
        var lines = text.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { respond(.error(400, "Bad request")); return }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let target = String(first[1])
        let comps = URLComponents(string: "http://tv" + target)
        var query: [String: String] = [:]
        for item in comps?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        var req = HTTPRequest(method: String(first[0]).uppercased(), path: comps?.path ?? target,
                              query: query, headers: headers, body: Data(), bodyFile: nil)

        let length = Int64(headers["content-length"] ?? "0") ?? 0
        if length < 0 || length > Self.maxUpload { respond(.error(413, "Too large")); return }
        if length > 0, headers["expect"]?.lowercased() == "100-continue" {
            conn.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
        }
        remaining = Int(length)
        if req.path.hasPrefix("/api/upload") {
            if let free = MediaStore.freeSpace(), free < length + 200 * 1024 * 1024 {
                respond(.error(507, "Not enough space on the Apple TV"))
                return
            }
            let file = MediaStore.incomingDir.appendingPathComponent(UUID().uuidString)
            FileManager.default.createFile(atPath: file.path, contents: nil)
            fileHandle = try? FileHandle(forWritingTo: file)
            pendingFile = file
            guard fileHandle != nil else { respond(.error(500, "Couldn't save the upload")); return }
            req.bodyFile = file
        } else if length > Self.maxMemoryBody {
            respond(.error(413, "Too large"))
            return
        }
        request = req
        take(rest)
        if remaining <= 0 { dispatch() } else { readBody() }
    }

    private func take(_ data: Data) {
        guard !data.isEmpty, remaining > 0 else { return }
        let chunk = data.count > remaining ? data.prefix(remaining) : data
        if let fileHandle {
            try? fileHandle.write(contentsOf: chunk)
        } else {
            memoryBody.append(chunk)
        }
        remaining -= chunk.count
    }

    private func readBody() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1024 * 1024) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data { self.take(data) }
            if self.remaining <= 0 {
                self.dispatch()
            } else if done || error != nil {
                self.respond(.error(400, "Upload cut off"))
            } else {
                self.readBody()
            }
        }
    }

    private func dispatch() {
        try? fileHandle?.close()
        fileHandle = nil
        pendingFile = nil // the handler owns the file now
        guard var req = request else { return }
        req.body = memoryBody
        let handler = self.handler
        Task {
            let response = await handler(req)
            ControlServer.queue.async { self.respond(response) }
        }
    }

    private func respond(_ r: HTTPResponse) {
        let reason: String
        switch r.status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 401: reason = "Unauthorized"
        case 404: reason = "Not Found"
        case 413: reason = "Payload Too Large"
        case 507: reason = "Insufficient Storage"
        default: reason = "Error"
        }
        var head = "HTTP/1.1 \(r.status) \(reason)\r\n"
        head += "Content-Type: \(r.contentType)\r\n"
        head += "Content-Length: \(r.body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(r.body)
        dropPendingFile()
        remaining = 0
        conn.send(content: out, completion: .contentProcessed { [weak self] _ in
            self?.conn.cancel()
        })
    }
}

enum LocalAddress {
    /// IPv4 addresses on Wi-Fi/Ethernet, most likely LAN address first.
    static func ipv4() -> [String] {
        var result: [(String, String)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let flags = Int32(p.pointee.ifa_flags)
            if let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
               (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let name = String(cString: p.pointee.ifa_name)
                    result.append((name, String(cString: host)))
                }
            }
            ptr = p.pointee.ifa_next
        }
        result.sort { a, b in
            func rank(_ n: String) -> Int { n.hasPrefix("en") ? 0 : 1 }
            return rank(a.0) < rank(b.0) || (rank(a.0) == rank(b.0) && a.0 < b.0)
        }
        return result.map(\.1)
    }
}
