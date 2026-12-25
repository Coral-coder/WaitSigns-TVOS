import CryptoKit
import Foundation
import Network
import Observation

/// Your own silhouette for the yule log: kept on this device and sent to every Park Pulse Apple TV on the network, which
/// burns it into the logs. One picked while no Apple TV can be found goes over as soon as one is.
@MainActor
@Observable
final class StampSender {
    private(set) var picture: Data?
    private(set) var busy = false
    private(set) var note: String?
    private(set) var problem = false

    private var tvs: [NWEndpoint] = []
    private var sending: Task<Void, Never>?

    private enum Key {
        /// What the Apple TVs have yet to hear: a new picture, or that it was taken off.
        static let owed = "yuleStamp.owed"
    }
    private var owed: String {
        get { UserDefaults.standard.string(forKey: Key.owed) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: Key.owed) }
    }

    private static let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("yule-stamp.png")
    }()

    init() { picture = try? Data(contentsOf: Self.file) }

    func found(_ endpoints: [NWEndpoint]) {
        tvs = endpoints
        send()
    }

    func use(_ data: Data?) async {
        guard let data else { say("Couldn't read that picture.", wrong: true); return }
        busy = true
        let made = await Task.detached(priority: .userInitiated) { Silhouette.make(from: data) }.value
        busy = false
        guard let made else { say("Couldn't find a shape in that picture.", wrong: true); return }
        do {
            try made.write(to: Self.file, options: .atomic)
        } catch {
            say("Couldn't keep that picture: \(error.localizedDescription)", wrong: true)
            return
        }
        picture = made
        owed = "picture"
        say(tvs.isEmpty ? "It goes on the logs once your Apple TV is on this network with Park Pulse open." : "Sending to the Apple TV…")
        send()
    }

    func remove() {
        try? FileManager.default.removeItem(at: Self.file)
        picture = nil
        owed = "removal"
        say(tvs.isEmpty ? "It comes off the logs once your Apple TV is on this network with Park Pulse open." : nil)
        send()
    }

    private func say(_ text: String?, wrong: Bool = false) { note = text; problem = wrong }

    private func send() {
        guard YuleSeason.isOn(), !tvs.isEmpty, picture != nil || owed == "removal" else { return }
        let before = sending, tvs = tvs
        sending = Task { [weak self] in
            // One at a time, so an older picture never lands after a newer one.
            await before?.value
            await self?.tell(tvs)
        }
    }

    private func tell(_ tvs: [NWEndpoint]) async {
        let what = owed, picture = picture
        var missed: Error?
        for tv in tvs {
            do {
                if what == "removal" {
                    _ = try await ask(tv, "DELETE")
                } else if let picture {
                    // One that has been told keeps what it has; one that lost it, or is new, gets it again.
                    if what != "picture" {
                        let has = try JSONDecoder().decode(Answer.self, from: try await ask(tv, "GET")).id
                        if !has.isEmpty { continue }
                    }
                    _ = try await ask(tv, "POST", picture)
                }
            } catch { missed = error }
        }
        // Changed again meanwhile: the next round says how it went.
        guard what == owed, picture == self.picture else { return }
        if let missed {
            guard !what.isEmpty else { return }
            say("Couldn't reach the Apple TV: \(missed.localizedDescription)", wrong: true)
        } else if !what.isEmpty {
            owed = ""
            say(what == "picture" ? "On the logs on your Apple TV." : "Off the logs.")
        }
    }

    private struct Answer: Decodable { var id: String }

    private func ask(_ tv: NWEndpoint, _ method: String, _ body: Data? = nil) async throws -> Data {
        do {
            return try await HTTPFetch(endpoint: tv, path: "/api/stamp", method: method, headers: ["X-Park-Pulse": "stamp"], body: body).run()
        } catch HTTPFetch.Failure.refused(401) {
            // What an earlier Park Pulse says to anything it doesn't know.
            throw HTTPFetch.Failure.badResponse("Park Pulse on the Apple TV needs its newest update")
        }
    }
}
