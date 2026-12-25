import Foundation
import Network
import Observation

/// Finds ParkWait on an Apple TV on the home network and copies the waits it has recorded.
@MainActor
@Observable
final class TVSync {
    private(set) var tvName: String?
    private(set) var lastSync: Date?
    private(set) var lastResult: String?
    private(set) var syncing = false

    /// The silhouette for the yule log goes to the same Apple TVs.
    let stamp = StampSender()

    private var browser: NWBrowser?
    private var endpoint: NWEndpoint?
    private weak var history: HistoryStore?
    private var loop: Task<Void, Never>?

    func start(history: HistoryStore) {
        self.history = history
        lastSync = UserDefaults.standard.object(forKey: "tvsync.last") as? Date
        let b = NWBrowser(for: .bonjour(type: "_parkwait._tcp", domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            let first = results.first
            Task { @MainActor in
                guard let self else { return }
                self.endpoint = first?.endpoint
                self.stamp.found(results.map(\.endpoint))
                if case .service(let name, _, _, _)? = first?.endpoint { self.tvName = name } else { self.tvName = nil }
                if first != nil, self.lastSync.map({ Date().timeIntervalSince($0) > 3600 }) ?? true { self.syncNow() }
            }
        }
        b.start(queue: .main)
        browser = b
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3600 * 1_000_000_000)
                self?.syncNow()
            }
        }
    }

    func syncNow() {
        guard !syncing, let endpoint, let history else { return }
        syncing = true
        // Ask again for the last couple of days, since the TV keeps adding to them.
        let since = lastSync.map { HistoryStore.dayString($0.addingTimeInterval(-2 * 86_400), tz: .current) } ?? "0000-00-00"
        Task {
            defer { syncing = false }
            do {
                let data = try await HTTPFetch(endpoint: endpoint, path: "/api/history?since=\(since)").run()
                let records = try JSONDecoder().decode([DayRecord].self, from: data)
                let changed = history.merge(records)
                lastSync = Date()
                UserDefaults.standard.set(lastSync, forKey: "tvsync.last")
                lastResult = changed == 0 ? "Up to date" : "Copied \(changed) day\(changed == 1 ? "" : "s")"
            } catch {
                lastResult = "Couldn't copy from the TV (\(error.localizedDescription))"
            }
        }
    }
}
