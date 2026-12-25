import Foundation
import Observation

/// Live wait times, park hours and showtimes from ThemeParks.wiki.
@MainActor
@Observable
final class ParksService {
    nonisolated static let base = URL(string: "https://api.themeparks.wiki/v1")!
    /// The destination picked when no parks are chosen yet.
    static let defaultDestinationSlug = "waltdisneyworldresort"

    private(set) var destinations: [Destination] = []
    /// Each park as the park posts it (what the history records).
    private(set) var posted: [ParkBoard] = []
    /// Turns a posted board into the one shown (the iPhone, iPad and Mac app put the projected wait in).
    /// Nil shows the posted waits (the Apple TV sign).
    var shown: ((ParkBoard) -> ParkBoard)?
    /// The boards on screen: the posted ones, through `shown` when it's set.
    var boards: [ParkBoard] {
        guard let shown else { return posted }
        return posted.map(shown)
    }
    private(set) var lastError: String?
    private(set) var loading = false
    /// Where each ride and show stands, from the park's entity list (refreshed daily).
    private(set) var places: [String: GeoPoint] = [:]
    /// Each park's middle point, from its rides' places.
    private(set) var parkCenters: [String: GeoPoint] = [:]
    /// Every placed ride, show and restaurant, by id.
    private(set) var placeInfo: [String: ParkPlace] = [:]
    /// Operating hours by park and park-local date (yyyy-MM-dd), for today and the days ahead.
    private(set) var hoursByDate: [String: [String: ParkHoursEntry]] = [:]

    /// Gets every fresh reading (the history store records them).
    var onRefreshed: (([ParkBoard]) -> Void)?
    private var lastPlaces: Date = .distantPast

    private var liveTask: Task<Void, Never>?
    private var parkIds: [String] = []
    private var lastSchedule: Date = .distantPast
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    /// Every park the API lists, with its destination's name, for the picker.
    var allParks: [(park: ParkRef, destination: String)] {
        destinations.flatMap { d in d.parks.map { ($0, d.name) } }
    }

    /// The parks shown: the chosen ids, or the default destination's parks.
    func resolvedParkIds(from chosen: [String]) -> [String] {
        if !chosen.isEmpty { return chosen }
        let dest = destinations.first { $0.slug == Self.defaultDestinationSlug }
            ?? destinations.first { $0.name.localizedCaseInsensitiveContains("Walt Disney World") }
        return dest?.parks.map(\.id) ?? []
    }

    func parkName(_ id: String) -> String {
        for d in destinations {
            if let p = d.parks.first(where: { $0.id == id }) { return p.name }
        }
        return posted.first { $0.id == id }?.name ?? "Park"
    }

    /// Starts (or restarts) refreshing for the chosen parks.
    func start(chosen: [String]) {
        liveTask?.cancel()
        liveTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                if self.destinations.isEmpty {
                    await self.loadDestinations()
                }
                let ids = self.resolvedParkIds(from: chosen)
                if ids != self.parkIds {
                    self.parkIds = ids
                    self.posted = ids.map { id in
                        ParkBoard(id: id, name: self.parkName(id), timeZone: .current)
                    }
                    self.lastSchedule = .distantPast
                }
                await self.refresh()
                // Data on the API moves every few minutes; three is plenty and gentle on it.
                let wait: UInt64 = self.posted.isEmpty ? 30 : 180
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            }
        }
    }

    func refreshNow() {
        Task { await refresh() }
    }

    private func loadDestinations() async {
        do {
            let data = try await get("destinations")
            let resp = try JSONDecoder().decode(DestinationsResponse.self, from: data)
            destinations = resp.destinations.sorted { $0.name < $1.name }
            lastError = nil
        } catch {
            lastError = "Couldn't reach the park data service (\(error.localizedDescription))"
        }
    }

    private func refresh() async {
        guard !posted.isEmpty else { return }
        loading = true
        defer { loading = false }
        let needSchedule = Date().timeIntervalSince(lastSchedule) > 30 * 60
        let ids = posted.map(\.id)
        await withTaskGroup(of: (String, LiveResponse?, ScheduleResponse?, String?).self) { group in
            for id in ids {
                group.addTask { [session] in
                    var live: LiveResponse?
                    var sched: ScheduleResponse?
                    var problem: String?
                    do {
                        let (data, _) = try await session.data(from: Self.base.appendingPathComponent("entity/\(id)/live"))
                        live = try JSONDecoder().decode(LiveResponse.self, from: data)
                    } catch {
                        problem = error.localizedDescription
                    }
                    if needSchedule {
                        do {
                            let (data, _) = try await session.data(from: Self.base.appendingPathComponent("entity/\(id)/schedule"))
                            sched = try JSONDecoder().decode(ScheduleResponse.self, from: data)
                        } catch {
                            problem = problem ?? error.localizedDescription
                        }
                    }
                    return (id, live, sched, problem)
                }
            }
            for await (id, live, sched, problem) in group {
                guard let i = posted.firstIndex(where: { $0.id == id }) else { continue }
                var board = posted[i]
                let tzName = live?.timezone ?? sched?.timezone
                let tz = tzName.flatMap(TimeZone.init(identifier:)) ?? board.timeZone
                board = ParkBoard(
                    id: board.id,
                    name: live?.name ?? parkName(id),
                    timeZone: tz,
                    rides: board.rides,
                    greetings: board.greetings,
                    hoursToday: board.hoursToday,
                    showsToday: board.showsToday,
                    dining: board.dining,
                    liveUpdated: board.liveUpdated,
                    scheduleUpdated: board.scheduleUpdated,
                    error: problem
                )
                if let live { Self.apply(live, to: &board) }
                if let sched {
                    Self.apply(sched, to: &board)
                    hoursByDate[id] = Self.operatingDays(sched, tz: tz)
                }
                posted[i] = board
            }
        }
        if needSchedule && posted.contains(where: { $0.scheduleUpdated != nil }) {
            lastSchedule = Date()
        }
        if Date().timeIntervalSince(lastPlaces) > 24 * 3600 {
            await loadPlaces(ids)
        }
        onRefreshed?(posted)
    }

    /// One read for the chosen parks, without starting the refresh loop (background refresh).
    func refreshOnce(chosen: [String]) async {
        if destinations.isEmpty { await loadDestinations() }
        let ids = resolvedParkIds(from: chosen)
        if ids != parkIds {
            parkIds = ids
            posted = ids.map { ParkBoard(id: $0, name: parkName($0), timeZone: .current) }
            lastSchedule = .distantPast
        }
        await refresh()
    }

    private func loadPlaces(_ ids: [String]) async {
        var found: [String: GeoPoint] = [:]
        var centers: [String: GeoPoint] = [:]
        var info: [String: ParkPlace] = [:]
        for id in ids {
            guard let data = try? await get("entity/\(id)/children"),
                  let resp = try? JSONDecoder().decode(ChildrenResponse.self, from: data) else { continue }
            var pts: [GeoPoint] = []
            for c in resp.children ?? [] {
                guard let loc = c.location, let lat = loc.latitude, let lon = loc.longitude else { continue }
                let p = GeoPoint(latitude: lat, longitude: lon)
                found[c.id] = p
                if c.entityType == "ATTRACTION" { pts.append(p) }
                if let kind = c.entityType, ["ATTRACTION", "SHOW", "RESTAURANT"].contains(kind) {
                    info[c.id] = ParkPlace(id: c.id, parkId: id, name: (c.name ?? "").trimmingCharacters(in: .whitespaces),
                                           kind: kind, point: p)
                }
            }
            if !pts.isEmpty {
                centers[id] = GeoPoint(latitude: pts.map(\.latitude).reduce(0, +) / Double(pts.count),
                                       longitude: pts.map(\.longitude).reduce(0, +) / Double(pts.count))
            }
        }
        if !found.isEmpty {
            places.merge(found) { _, new in new }
            placeInfo.merge(info) { _, new in new }
            parkCenters.merge(centers) { _, new in new }
            lastPlaces = Date()
        }
    }

    private func get(_ path: String) async throws -> Data {
        let (data, response) = try await session.data(from: Self.base.appendingPathComponent(path))
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw URLError(.badServerResponse)
        }
        return data
    }

    // MARK: - Turning API data into boards

    /// Names Disney uses for character greetings. ThemeParks.wiki lists them as attractions.
    static func isGreeting(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.hasPrefix("meet ") || n.contains(" meet ") || n.contains("meet-and-greet")
            || n.contains("meet & greet") || n.contains("character greeting")
    }

    static func apply(_ live: LiveResponse, to board: inout ParkBoard) {
        var rides: [RideWait] = []
        var greetings: [RideWait] = []
        var shows: [ShowTimeEntry] = []
        var dining: [DiningWait] = []
        let now = Date()
        for item in live.liveData ?? [] {
            let type = item.entityType ?? ""
            if type == "RESTAURANT" {
                let best = item.diningAvailability?.min { ($0.partySize ?? 99) < ($1.partySize ?? 99) }
                dining.append(DiningWait(id: item.id, name: item.name.trimmingCharacters(in: .whitespaces),
                                         status: RideStatus(item.status),
                                         wait: best?.waitTime.map { Int($0.rounded()) }, partySize: best?.partySize))
                continue
            }
            if type == "SHOW" {
                for st in item.showtimes ?? [] {
                    if let s = st.startTime.flatMap(ISODate.parse), s > now.addingTimeInterval(-15 * 60) {
                        shows.append(ShowTimeEntry(name: item.name, start: s))
                    }
                }
                continue
            }
            guard type == "ATTRACTION" else { continue }
            let q = item.queue
            var note: String?
            if let bg = q?.boardingGroup {
                if let a = bg.currentGroupStart, let b = bg.currentGroupEnd {
                    note = "Groups \(Int(a))–\(Int(b))"
                } else if let status = bg.allocationStatus {
                    note = "Virtual queue: \(status.lowercased())"
                }
            }
            var entry = RideWait(
                id: item.id,
                name: item.name.trimmingCharacters(in: .whitespaces),
                status: RideStatus(item.status),
                wait: q?.standby?.waitTime.map { Int($0.rounded()) },
                singleRider: q?.singleRider?.waitTime.map { Int($0.rounded()) },
                note: note
            )
            entry.returnLane = q?.returnTime.flatMap(window)
            entry.paidLane = q?.paidReturnTime.flatMap(window)
            entry.parkForecast = (item.forecast ?? []).compactMap { f in
                guard let t = f.time.flatMap(ISODate.parse), let w = f.waitTime else { return nil }
                return ForecastPoint(at: t, minutes: Int(w.rounded()))
            }.sorted { $0.at < $1.at }
            if isGreeting(item.name) { greetings.append(entry) } else { rides.append(entry) }
        }
        board.rides = rides
        board.greetings = greetings
        board.showsToday = shows.sorted { $0.start < $1.start }
        board.dining = dining.sorted { $0.name < $1.name }
        board.liveUpdated = Date()
    }

    private static func window(_ q: ReturnQueue) -> ReturnWindow? {
        guard let state = q.state else { return nil }
        return ReturnWindow(state: state, start: q.returnStart.flatMap(ISODate.parse),
                            end: q.returnEnd.flatMap(ISODate.parse), price: q.price?.formatted)
    }

    static func apply(_ sched: ScheduleResponse, to board: inout ParkBoard) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = board.timeZone
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = board.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: Date())
        let entries = (sched.schedule ?? []).filter { $0.date == today }
        board.hoursToday = entries.map { e in
            ParkHoursEntry(
                type: e.type,
                label: label(for: e),
                opening: e.openingTime.flatMap(ISODate.parse),
                closing: e.closingTime.flatMap(ISODate.parse)
            )
        }.sorted { ($0.opening ?? .distantFuture) < ($1.opening ?? .distantFuture) }
        board.scheduleUpdated = Date()
    }

    /// The main operating hours for every date the schedule lists.
    static func operatingDays(_ sched: ScheduleResponse, tz: TimeZone) -> [String: ParkHoursEntry] {
        var out: [String: ParkHoursEntry] = [:]
        for e in sched.schedule ?? [] where e.type == "OPERATING" {
            out[e.date] = ParkHoursEntry(type: e.type, label: label(for: e),
                                         opening: e.openingTime.flatMap(ISODate.parse),
                                         closing: e.closingTime.flatMap(ISODate.parse))
        }
        return out
    }

    private static func label(for e: ScheduleEntry) -> String {
        if let d = e.description, !d.isEmpty { return d }
        switch e.type {
        case "OPERATING": return "Park hours"
        case "EXTRA_HOURS": return "Extra hours"
        case "TICKETED_EVENT": return "Special event"
        case "PRIVATE_EVENT": return "Private event"
        default: return e.type.capitalized
        }
    }
}
