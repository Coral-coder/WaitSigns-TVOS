import Foundation
import GroupActivities
import Observation

/// SharePlay: everyone on the FaceTime call picks rides for the same park, and the list is ranked by
/// how many picked each ride, then by its live wait.
struct ParkWaitPlanActivity: GroupActivity {
    let parkId: String
    let parkName: String

    var metadata: GroupActivityMetadata {
        var m = GroupActivityMetadata()
        m.title = "Plan \(parkName) together"
        m.subtitle = "Park Pulse"
        m.type = .generic
        return m
    }
}

/// What each device sends: its own picks, whole, every time they change.
struct PlanMessage: Codable {
    let from: UUID
    let name: String
    let picks: [String]
}

@MainActor
@Observable
final class GroupPlanner {
    private(set) var active = false
    private(set) var parkId: String?
    private(set) var parkName: String?
    /// Picks per participant, keyed by participant id.
    private(set) var picks: [UUID: Set<String>] = [:]
    private(set) var names: [UUID: String] = [:]
    private(set) var people = 0
    private(set) var note: String?

    private var session: GroupSession<ParkWaitPlanActivity>?
    private var messenger: GroupSessionMessenger?
    private var tasks: [Task<Void, Never>] = []
    private var listening: Task<Void, Never>?
    private var me: UUID?

    var myName: String {
        get { UserDefaults.standard.string(forKey: "group.name") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "group.name") }
    }

    func listen() {
        guard listening == nil else { return }
        listening = Task { [weak self] in
            for await s in ParkWaitPlanActivity.sessions() {
                self?.join(s)
            }
        }
    }

    func start(parkId: String, parkName: String) async {
        let activity = ParkWaitPlanActivity(parkId: parkId, parkName: parkName)
        switch await activity.prepareForActivation() {
        case .activationPreferred:
            do {
                _ = try await activity.activate()
                note = nil
            } catch {
                note = "SharePlay couldn't start: \(error.localizedDescription)"
            }
        case .activationDisabled:
            note = "SharePlay is off, or there's no FaceTime call. Start a FaceTime call with your group, then try again."
        case .cancelled:
            break
        @unknown default:
            break
        }
    }

    func leave() {
        session?.leave()
        reset()
    }

    func isPicked(_ rideId: String) -> Bool {
        guard let me else { return false }
        return picks[me]?.contains(rideId) == true
    }

    func toggle(_ rideId: String) {
        guard let me else { return }
        var mine = picks[me] ?? []
        if mine.contains(rideId) { mine.remove(rideId) } else { mine.insert(rideId) }
        picks[me] = mine
        send()
    }

    /// Ride ids with how many picked each.
    var tally: [(id: String, votes: Int)] {
        var count: [String: Int] = [:]
        for set in picks.values { for id in set { count[id, default: 0] += 1 } }
        return count.map { ($0.key, $0.value) }
    }

    func pickers(of rideId: String) -> [String] {
        picks.filter { $0.value.contains(rideId) }.compactMap { names[$0.key] }.filter { !$0.isEmpty }.sorted()
    }

    private func join(_ s: GroupSession<ParkWaitPlanActivity>) {
        reset()
        session = s
        let m = GroupSessionMessenger(session: s)
        messenger = m
        me = s.localParticipant.id
        parkId = s.activity.parkId
        parkName = s.activity.parkName
        names[s.localParticipant.id] = myName
        active = true
        tasks.append(Task { [weak self] in
            for await state in s.$state.values {
                if case .invalidated = state { self?.reset() }
            }
        })
        tasks.append(Task { [weak self] in
            for await list in s.$activeParticipants.values {
                guard let self else { return }
                self.people = list.count
                let ids = Set(list.map(\.id))
                self.picks = self.picks.filter { ids.contains($0.key) }
                self.send()
            }
        })
        tasks.append(Task { [weak self] in
            for await (msg, ctx) in m.messages(of: PlanMessage.self) {
                self?.picks[ctx.source.id] = Set(msg.picks)
                self?.names[ctx.source.id] = msg.name
            }
        })
        s.join()
    }

    private func send() {
        guard let messenger, let me else { return }
        let msg = PlanMessage(from: UUID(), name: myName, picks: Array(picks[me] ?? []))
        Task { try? await messenger.send(msg) }
    }

    private func reset() {
        tasks.forEach { $0.cancel() }
        tasks = []
        session = nil
        messenger = nil
        me = nil
        active = false
        picks = [:]
        names = [:]
        people = 0
    }
}
