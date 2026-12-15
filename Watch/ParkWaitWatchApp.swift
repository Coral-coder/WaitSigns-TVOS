import SwiftUI
import WatchConnectivity

@main
struct ParkWaitWatchApp: App {
    @State private var store = WatchStore()

    var body: some Scene {
        WindowGroup {
            WatchRoot()
                .environment(store)
                .tint(WatchColors.gold)
        }
    }
}

enum WatchColors {
    static let gold = Color(red: 1.00, green: 0.78, blue: 0.34)
    static let teal = Color(red: 0.25, green: 0.84, blue: 0.78)
    static let rose = Color(red: 1.00, green: 0.45, blue: 0.52)
    static let night = Color(red: 0.06, green: 0.08, blue: 0.24)

    static func wait(_ m: Int) -> Color {
        switch m {
        case ..<20: return teal
        case ..<45: return gold
        case ..<75: return Color(red: 1.0, green: 0.6, blue: 0.3)
        default: return rose
        }
    }
}

/// The newest picks and waits from the iPhone, kept for the next launch.
@Observable
final class WatchStore: NSObject, WCSessionDelegate {
    private(set) var payload: WatchPayload?
    private(set) var asking = false

    override init() {
        super.init()
        if let d = UserDefaults.standard.data(forKey: "watch.payload") {
            payload = try? JSONDecoder().decode(WatchPayload.self, from: d)
        }
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    private func take(_ ctx: [String: Any]) {
        guard let p = WatchPayload.decode(ctx) else { return }
        DispatchQueue.main.async {
            self.payload = p
            if let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: "watch.payload") }
        }
    }

    /// Asks the iPhone for fresh picks (it answers when it's reachable).
    func ask() {
        let s = WCSession.default
        guard s.activationState == .activated, s.isReachable else { return }
        asking = true
        s.sendMessage(["want": "picks"], replyHandler: { [weak self] reply in
            self?.take(reply)
            DispatchQueue.main.async { self?.asking = false }
        }, errorHandler: { [weak self] _ in
            DispatchQueue.main.async { self?.asking = false }
        })
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        take(session.receivedApplicationContext)
        DispatchQueue.main.async { self.ask() }
    }

    func session(_ session: WCSession, didReceiveApplicationContext ctx: [String: Any]) { take(ctx) }
}

struct WatchRoot: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            List {
                if let p = store.payload {
                    if p.picks.isEmpty {
                        Text("Nothing far off usual right now.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Section("Next hour") {
                            ForEach(p.picks) { pick in pickRow(pick) }
                        }
                    }
                    if !p.waits.isEmpty {
                        Section("Shortest now") {
                            ForEach(Array(p.waits.enumerated()), id: \.offset) { _, w in
                                HStack {
                                    if w.favorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(WatchColors.gold) }
                                    Text(w.name).font(.footnote).lineLimit(2)
                                    Spacer()
                                    Text("\(w.minutes)").font(.headline.monospacedDigit()).foregroundStyle(WatchColors.wait(w.minutes))
                                }
                            }
                        }
                    }
                    Text(updated(p.at))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(systemName: "iphone.and.arrow.forward").foregroundStyle(WatchColors.gold)
                        Text("Open Park Pulse on your iPhone once and the picks come here.")
                            .font(.footnote)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(store.payload?.park.isEmpty == false ? store.payload!.park : "Park Pulse")
            .containerBackground(WatchColors.night.gradient, for: .navigation)
        }
        .onChange(of: phase) { _, new in if new == .active { store.ask() } }
    }

    private func pickRow(_ pick: WatchPayload.Pick) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Image(systemName: symbol(pick.kind)).foregroundStyle(color(pick.kind))
                Text(pick.name).font(.footnote.weight(.semibold)).lineLimit(2)
                Spacer(minLength: 2)
                Text("\(pick.minutes)").font(.headline.monospacedDigit()).foregroundStyle(WatchColors.wait(pick.minutes))
            }
            Text(pick.title).font(.caption2.weight(.semibold)).foregroundStyle(color(pick.kind))
            Text(pick.detail).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func symbol(_ kind: String) -> String {
        switch kind {
        case "shortNow": return "sparkles"
        case "dropsSoon": return "arrow.down.right.circle.fill"
        case "longNow": return "exclamationmark.triangle.fill"
        default: return "pause.circle.fill"
        }
    }

    private func color(_ kind: String) -> Color {
        switch kind {
        case "shortNow": return WatchColors.teal
        case "dropsSoon": return WatchColors.gold
        default: return WatchColors.rose
        }
    }

    private func updated(_ t: Double) -> String {
        let m = Int(Date().timeIntervalSince1970 - t) / 60
        return m < 1 ? "From your iPhone just now" : "From your iPhone \(m) min ago"
    }
}
