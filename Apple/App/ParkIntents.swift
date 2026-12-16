import AppIntents
import Foundation

// Siri and Shortcuts: ask for a ride's wait, the shortest waits in a park, or the lightest park ahead.

struct RideEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Ride")
    static var defaultQuery = RideQuery()
    let id: String
    let name: String
    let park: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(park)") }
}

struct RideQuery: EntityStringQuery {
    @MainActor
    private func all() async -> [RideEntity] {
        let m = PlannerModel.shared
        if m.parks.boards.isEmpty { await m.parks.refreshOnce(chosen: m.settings.parkIds) }
        return m.parks.boards.flatMap { b in b.rides.map { RideEntity(id: $0.id, name: $0.name, park: b.name) } }
    }

    func entities(for identifiers: [String]) async throws -> [RideEntity] {
        await all().filter { identifiers.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [RideEntity] {
        let q = string.lowercased()
        return await all().filter { $0.name.lowercased().contains(q) }
    }

    func suggestedEntities() async throws -> [RideEntity] { await all() }
}

struct ParkEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Park")
    static var defaultQuery = ParkQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct ParkQuery: EntityQuery {
    @MainActor
    private func all() async -> [ParkEntity] {
        let m = PlannerModel.shared
        if m.parks.boards.isEmpty { await m.parks.refreshOnce(chosen: m.settings.parkIds) }
        return m.parks.boards.map { ParkEntity(id: $0.id, name: $0.name) }
    }

    func entities(for identifiers: [String]) async throws -> [ParkEntity] {
        await all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [ParkEntity] { await all() }
}

struct RideWaitIntent: AppIntent {
    static var title: LocalizedStringResource = "Ride wait"
    static var description = IntentDescription("The posted standby wait for a ride right now.")
    @Parameter(title: "Ride") var ride: RideEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = PlannerModel.shared
        await m.parks.refreshOnce(chosen: m.settings.parkIds)
        guard let r = m.parks.boards.flatMap(\.rides).first(where: { $0.id == ride.id }) else {
            return .result(dialog: "I couldn't find \(ride.name) in the live waits right now.")
        }
        if r.status == .operating, let w = r.wait {
            return .result(dialog: "\(r.name) is posting \(w) minutes.")
        }
        return .result(dialog: "\(r.name) is \(r.status.label.lowercased()) right now.")
    }
}

struct ShortestWaitsIntent: AppIntent {
    static var title: LocalizedStringResource = "Shortest waits"
    static var description = IntentDescription("The three shortest posted waits in a park right now.")
    @Parameter(title: "Park") var park: ParkEntity?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = PlannerModel.shared
        await m.parks.refreshOnce(chosen: m.settings.parkIds)
        guard let b = m.parks.boards.first(where: { $0.id == park?.id }) ?? m.currentBoard else {
            return .result(dialog: "I couldn't get live waits right now.")
        }
        let short = b.rides.filter { $0.status == .operating && $0.wait != nil }
            .sorted { ($0.wait ?? 0) < ($1.wait ?? 0) }.prefix(3)
        guard !short.isEmpty else { return .result(dialog: "\(b.name) isn't posting waits right now.") }
        let list = short.map { "\($0.name), \($0.wait ?? 0) minutes" }.joined(separator: "; ")
        return .result(dialog: "Shortest at \(b.name): \(list).")
    }
}

struct LightestParkIntent: AppIntent {
    static var title: LocalizedStringResource = "Lightest park"
    static var description = IntentDescription("The park your home server expects to be lightest on a day, as an estimate.")
    @Parameter(title: "Date") var date: Date?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let server = PlannerModel.shared.homeServer
        guard server.isSetUp else { return .result(dialog: "Add your home server in Park Pulse's settings first.") }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let key = f.string(from: date ?? Date())
        do {
            let days = try await server.days()
            guard let d = days.first(where: { $0.date == key }) ?? days.first,
                  let light = d.parks.first(where: { $0.parkId == d.lightest }) else {
                return .result(dialog: "Your home server has no forecast for that day yet.")
            }
            var line = "\(light.park) looks lightest"
            if let i = light.index { line += ", at about \(Int((i * 100).rounded())) percent of its usual waits" }
            return .result(dialog: "\(line). That's an estimate.")
        } catch {
            return .result(dialog: "\(ServerError.describe(error))")
        }
    }
}

struct ParkWaitShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ShortestWaitsIntent(),
                    phrases: ["Shortest waits in \(.applicationName)", "What's short in \(.applicationName)"],
                    shortTitle: "Shortest waits", systemImageName: "timer")
        AppShortcut(intent: RideWaitIntent(),
                    phrases: ["Ride wait in \(.applicationName)", "Check a wait in \(.applicationName)"],
                    shortTitle: "Ride wait", systemImageName: "clock")
        AppShortcut(intent: LightestParkIntent(),
                    phrases: ["Lightest park in \(.applicationName)", "Which park is lightest in \(.applicationName)"],
                    shortTitle: "Lightest park", systemImageName: "chart.bar")
    }
}
