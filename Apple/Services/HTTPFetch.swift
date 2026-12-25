import Foundation
import Network

/// A plain HTTP request over a Bonjour endpoint (URLSession can't open a service endpoint directly).
final class HTTPFetch: @unchecked Sendable {
    enum Failure: LocalizedError {
        case badResponse(String)
        case refused(Int)
        case timedOut
        var errorDescription: String? {
            switch self {
            case .badResponse(let s): return s
            case .refused(let n): return "the TV answered \(n)"
            case .timedOut: return "the TV didn't answer"
            }
        }
    }

    private let conn: NWConnection
    private let path: String, method: String, headers: [String: String], body: Data?
    private var buffer = Data()
    private var cont: CheckedContinuation<Data, Error>?
    private let lock = NSLock()

    init(endpoint: NWEndpoint, path: String, method: String = "GET", headers: [String: String] = [:], body: Data? = nil) {
        conn = NWConnection(to: endpoint, using: .tcp)
        self.path = path
        self.method = method
        self.headers = headers
        self.body = body
    }

    func run() async throws -> Data {
        try await withCheckedThrowingContinuation { c in
            lock.lock(); cont = c; lock.unlock()
            conn.stateUpdateHandler = { [self] state in
                switch state {
                case .ready: sendRequest()
                case .failed(let e): finish(.failure(e))
                case .waiting(let e): finish(.failure(e))
                default: break
                }
            }
            conn.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) { [self] in finish(.failure(Failure.timedOut)) }
        }
    }

    private func sendRequest() {
        var req = "\(method) \(path) HTTP/1.1\r\nHost: parkwait.local\r\nAccept: application/json\r\nConnection: close\r\n"
        for (name, value) in headers { req += "\(name): \(value)\r\n" }
        if let body { req += "Content-Length: \(body.count)\r\n" }
        conn.send(content: Data((req + "\r\n").utf8) + (body ?? Data()), completion: .contentProcessed { [self] e in
            if let e { finish(.failure(e)) } else { receive() }
        })
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] data, _, done, error in
            if let data { lock.lock(); buffer.append(data); lock.unlock() }
            if let error { finish(.failure(error)); return }
            if done { parse() } else { receive() }
        }
    }

    private func parse() {
        lock.lock(); let all = buffer; lock.unlock()
        guard let range = all.range(of: Data("\r\n\r\n".utf8)) else {
            finish(.failure(Failure.badResponse("the TV sent nothing readable"))); return
        }
        let head = String(decoding: all[..<range.lowerBound], as: UTF8.self)
        let status = head.split(separator: " ").dropFirst().first.flatMap { Int($0) } ?? 0
        guard status == 200 else { finish(.failure(Failure.refused(status))); return }
        finish(.success(Data(all[range.upperBound...])))
    }

    private func finish(_ r: Result<Data, Error>) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        guard let c else { return }
        conn.stateUpdateHandler = nil
        conn.cancel()
        c.resume(with: r)
    }
}
