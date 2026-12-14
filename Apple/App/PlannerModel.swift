import Foundation
import Observation

/// A ride the guest rode today (tapped "Rode it").
struct RideLogEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    let rideId: String
    let name: String
    let at: Date
}

/// One point on a predicted curve.
struct CurvePoint: Identifiable, Hashable {
    var id: Date { at }
    let at: Date
    let minutes: Double
}

/// The forecast for one park on one day.
struct DayForecast: Identifiable {
    var id: String { parkId + date }
    let parkId: String
    let parkName: String
    let date: String
    let weekday: Int
    let average: Double
    let quietest: CurvePoint?
    let busiest: CurvePoint?
    let curve: [CurvePoint]
    let hours: ParkHoursEntry?
}

/// iPhone, iPad and Mac: live waits, the learned model and everything the planner screens show.
@MainActor
@Observable
final class PlannerModel {
    static let shared = PlannerModel()

    let store = SettingsStore()
    let parks = ParksService()
    let history = HistoryStore(place: .appSupport)
    let weather = WeatherService()
    let alerts = AlertCenter()
    let tvSync = TVSync()
    let homeServer = HomeServer()
    let group = GroupPlanner()
    #if os(iOS)
    let location = LocationService()
    let steps = StepCounter()
    #endif

    private(set) var models: [String: WaitModel] = [:]
    private(set) var modelsBuiltFrom = -1
    private(set) var training = false
    private(set) var parkVisits: [String: ClosedRange<Date>] = [:]

    var walkWeight: Double {
        didSet { UserDefaults.standard.set(walkWeight, forKey: "planner.walkWeight") }
    }
    var selectedParkId: String? {
        didSet { UserDefaults.standard.set(selectedParkId, forKey: "planner.park") }
    }
    private(set) var rideLog: [RideLogEntry] = []
    /// Rides, shows and restaurants starred by the guest.
    private(set) var favorites: Set<String> = []
    private var started = false

    init() {
        walkWeight = UserDefaults.standard.object(forKey: "planner.walkWeight") as? Double ?? 0.5
        selectedParkId = UserDefaults.standard.string(forKey: "planner.park")
        favorites = Set(UserDefaults.standard.stringArray(forKey: "planner.favorites") ?? [])
        if let data = UserDefaults.standard.data(forKey: "planner.rideLog"),
           let list = try? JSONDecoder().decode([RideLogEntry].self, from: data) {
            rideLog = list.filter { Date().timeIntervalSince($0.at) < 30 * 86_400 }
        }
    }

    var settings: AppSettings {
        get { store.settings }
        set {
            let parksChanged = newValue.parkIds != store.settings.parkIds
            store.settings = newValue
            if parksChanged { parks.start(chosen: newValue.parkIds) }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        parks.onRefreshed = { [weak self] boards in self?.afterRefresh(boards) }
        parks.start(chosen: settings.parkIds)
        tvSync.start(history: history)
        group.listen()
        #if os(iOS)
        location.onUpdate = { [weak self] p in self?.noteVisit(p) }
        #endif
    }

    private func afterRefresh(_ boards: [ParkBoard]) {
        history.record(boards)
        retrainIfNeeded()
        Task {
            await weather.refresh(parks: parks.parkCenters)
            alerts.check(boards: boards, weather: weather.outlook, parkNames: parkNames)
        }
    }

    /// One read and alert check, for iOS background refresh.
    func backgroundRefresh() async {
        parks.onRefreshed = { [weak self] boards in self?.history.record(boards) }
        await parks.refreshOnce(chosen: settings.parkIds)
        parks.onRefreshed = { [weak self] boards in self?.afterRefresh(boards) }
        await weather.refresh(parks: parks.parkCenters)
        alerts.check(boards: parks.boards, weather: weather.outlook, parkNames: parkNames)
        history.flush()
    }

    var parkNames: [String: String] {
        Dictionary(parks.boards.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: - Model

    func retrainIfNeeded() {
        guard history.loaded, !training, history.version != modelsBuiltFrom else { return }
        training = true
        let version = history.version
        var ids = Set<String>()
        for d in history.days.values { ids.formUnion(d.series.keys) }
        var snapshot: [String: [(date: String, weekday: Int, day: SeriesDay)]] = [:]
        for id in ids { snapshot[id] = history.samples(for: id) }
        Task {
            let built = await Task.detached(priority: .utility) { () -> [String: WaitModel] in
                var out: [String: WaitModel] = [:]
                for (id, s) in snapshot { if let m = WaitModel.train(s) { out[id] = m } }
                return out
            }.value
            models = built
            modelsBuiltFrom = version
            training = false
            if history.version != version { retrainIfNeeded() }
        }
    }

    func model(for id: String) -> WaitModel? { models[id] }

    func parkModel(_ parkId: String) -> WaitModel? { models[HistoryStore.parkKey(parkId)] }

    /// How many days of waits this device has (its own plus the Apple TV's).
    var daysLearned: Int { history.dayCount }

    func now(in board: ParkBoard) -> (slot: Int, weekday: Int) {
        HistoryStore.slotAndWeekday(Date(), tz: board.timeZone)
    }

    /// The usual wait for this ride at this time on this weekday.
    func usualNow(_ id: String, board: ParkBoard) -> Double? {
        let n = now(in: board)
        return models[id]?.usual(weekday: n.weekday, slot: n.slot)
    }

    func slotDate(_ slot: Int, dayOf date: Date, tz: TimeZone) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        return cal.startOfDay(for: date).addingTimeInterval(Double(slot) * 15 * 60)
    }

    /// Predicted waits from now to the end of today's hours (or the last time it has ever been seen).
    func curveToday(_ id: String, board: ParkBoard, current: Double?) -> [CurvePoint] {
        guard let m = models[id] else { return [] }
        let n = now(in: board)
        var lastSlot = m.seenSlots.max() ?? 95
        if let close = board.mainHours?.closing {
            lastSlot = min(lastSlot, HistoryStore.slotAndWeekday(close.addingTimeInterval(-60), tz: board.timeZone).slot)
        }
        guard n.slot <= lastSlot else { return [] }
        var out: [CurvePoint] = []
        for slot in n.slot...lastSlot {
            if let v = m.predict(weekday: n.weekday, slot: slot, nowSlot: n.slot, now: current) {
                out.append(CurvePoint(at: slotDate(slot, dayOf: Date(), tz: board.timeZone), minutes: v))
            }
        }
        return out
    }

    /// The lowest predicted wait from 30 minutes out to closing.
    func bestLater(_ id: String, board: ParkBoard, current: Double?) -> CurvePoint? {
        let soon = Date().addingTimeInterval(30 * 60)
        return curveToday(id, board: board, current: current).filter { $0.at >= soon }.min { $0.minutes < $1.minutes }
    }

    /// Expected park average for a date ahead, from the park model and that day's listed hours.
    func forecast(parkId: String, name: String, date: String, tz: TimeZone) -> DayForecast? {
        guard let m = parkModel(parkId) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "yyyy-MM-dd"
        guard let day = f.date(from: date) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let weekday = cal.component(.weekday, from: day)
        let hours = parks.hoursByDate[parkId]?[date]
        var slots = m.seenSlots.sorted()
        if let o = hours?.opening, let c = hours?.closing {
            let a = HistoryStore.slotAndWeekday(o, tz: tz).slot
            let b = HistoryStore.slotAndWeekday(c.addingTimeInterval(-60), tz: tz).slot
            slots = slots.filter { $0 >= a && $0 <= b }
        }
        var curve: [CurvePoint] = []
        for s in slots {
            if let v = m.usual(weekday: weekday, slot: s) {
                curve.append(CurvePoint(at: day.addingTimeInterval(Double(s) * 900), minutes: v))
            }
        }
        guard !curve.isEmpty else { return nil }
        let avg = curve.map(\.minutes).reduce(0, +) / Double(curve.count)
        return DayForecast(parkId: parkId, parkName: name, date: date, weekday: weekday, average: avg,
                           quietest: curve.min { $0.minutes < $1.minutes },
                           busiest: curve.max { $0.minutes < $1.minutes },
                           curve: curve, hours: hours)
    }

    // MARK: - Walking

    /// Minutes to walk to a ride from where the phone is, or nil without a location or ride place.
    func walkMinutes(to rideId: String) -> Double? {
        #if os(iOS)
        guard let me = location.point, let p = parks.places[rideId] else { return nil }
        // Paths wind; 1.3x the straight line at about 75 m a minute.
        return me.distance(to: p) * 1.3 / 75
        #else
        return nil
        #endif
    }

    // MARK: - Favorites

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }

    func toggleFavorite(_ id: String) {
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
        UserDefaults.standard.set(Array(favorites), forKey: "planner.favorites")
    }

    // MARK: - Day log

    func logRide(_ ride: RideWait) {
        rideLog.append(RideLogEntry(rideId: ride.id, name: ride.name, at: Date()))
        saveLog()
    }

    func removeLog(_ entry: RideLogEntry) {
        rideLog.removeAll { $0.id == entry.id }
        saveLog()
    }

    var ridesToday: [RideLogEntry] {
        rideLog.filter { Calendar.current.isDateInToday($0.at) }.sorted { $0.at < $1.at }
    }

    private func saveLog() {
        if let data = try? JSONEncoder().encode(rideLog) { UserDefaults.standard.set(data, forKey: "planner.rideLog") }
    }

    /// First and last time today the app saw the phone inside each park.
    private func noteVisit(_ p: GeoPoint) {
        for (id, c) in parks.parkCenters where c.distance(to: p) < 1200 {
            let now = Date()
            if let r = parkVisits[id], Calendar.current.isDateInToday(r.lowerBound) {
                parkVisits[id] = r.lowerBound...now
            } else {
                parkVisits[id] = now...now
            }
        }
    }
}

extension PlannerModel: SignHost {
    var signSettings: AppSettings { settings }
    var signPhotos: [String] { [] }
    func signPhotoURL(_ name: String) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(name) }
    var jumpRequest: (screen: SignScreen, stamp: Int)? { nil }
    func signExit() {}
}
