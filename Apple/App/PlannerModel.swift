import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

/// A ride the guest rode today (tapped "Rode it").
struct RideLogEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    let rideId: String
    let name: String
    let at: Date
    /// Rides the phone saw you ride: minutes you stayed by it (line and ride), the wait posted and projected
    /// when you got there, and the MagicBands heard then (nil when Park Pulse wasn't open to count).
    var stayed: Double? = nil
    var postedThen: Int? = nil
    var projectedThen: Int? = nil
    var bandsThen: Int? = nil
    var parkId: String? = nil
    /// True once the home server has it (for the busy-park correction).
    var sent: Bool? = nil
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

/// iPhone, iPad and Mac: live waits, the home server's predictions and everything the planner screens show.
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
    let bands = BandCounter()
    let beacons = BeaconLog()
    let watchLink = WatchLink()
    #endif
    /// MagicBands heard by the paired phones, per park, from the home server.
    private(set) var bandDensity: [String: ServerBands] = [:]
    /// Why the newest band count didn't reach the home server, if it didn't.
    private(set) var bandSendProblem: String?
    private var appActive = false

    private(set) var parkVisits: [String: ClosedRange<Date>] = [:]

    var walkWeight: Double {
        didSet { UserDefaults.standard.set(walkWeight, forKey: "planner.walkWeight") }
    }
    var selectedParkId: String? {
        didSet { UserDefaults.standard.set(selectedParkId, forKey: "planner.park") }
    }
    /// Switch to the park the phone is in.
    var followLocation: Bool = UserDefaults.standard.object(forKey: "planner.followLocation") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(followLocation, forKey: "planner.followLocation")
            #if os(iOS)
            location.wantsAlways = followLocation
            if followLocation { location.begin(); updateInside() }
            #endif
        }
    }
    /// Pop up when another park's lines look clearly shorter than the one you're in.
    var hopAlerts: Bool = UserDefaults.standard.object(forKey: "planner.hopAlerts") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(hopAlerts, forKey: "planner.hopAlerts")
            if hopAlerts { alerts.askIfUndecided() }
        }
    }
    /// Count the MagicBands near the phone by Bluetooth while ParkWait is open, and send the count to the
    /// home server for the park you're in.
    var countBands: Bool = UserDefaults.standard.object(forKey: "planner.countBands") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(countBands, forKey: "planner.countBands")
            updateBandScan()
        }
    }
    /// Send the park beacons heard (each tied to the phone's GPS fix) to the home server, which works out where
    /// each beacon sits. On unless turned off.
    var streamBeacons: Bool = UserDefaults.standard.object(forKey: "planner.streamBeacons") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(streamBeacons, forKey: "planner.streamBeacons")
            #if os(iOS)
            beacons.streaming = streamBeacons
            #endif
            updateBandScan()
        }
    }
    /// Lightning Lane return times on the ride list, ride pages and map. Off unless turned on.
    var showReturnTimes: Bool = UserDefaults.standard.bool(forKey: "planner.showReturnTimes") {
        didSet { UserDefaults.standard.set(showReturnTimes, forKey: "planner.showReturnTimes") }
    }
    /// True on an iPhone Duo (a screen with a fold), so Duo-only layout never reaches other devices.
    var isDuo: Bool = DuoDevice.seen
    /// iPhone Duo: opening it part way switches to the Sign tab. On unless turned off.
    var signWhenHalfOpen: Bool = UserDefaults.standard.object(forKey: "planner.signWhenHalfOpen") as? Bool ?? true {
        didSet { UserDefaults.standard.set(signWhenHalfOpen, forKey: "planner.signWhenHalfOpen") }
    }
    /// The home server's next-hour picks at the top of Now.
    var showPicks: Bool = UserDefaults.standard.object(forKey: "planner.showPicks") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showPicks, forKey: "planner.showPicks"); refreshSoon() }
    }
    /// Look of the app (Theme.swift palettes).
    var themeId: String = Palette.current.id {
        didSet { Palette.select(themeId) }
    }
    /// Bumped when the theme's photo changes, so the screens redraw with it.
    var themeStamp = 0
    var showSettings = false
    var showWalkthrough = false
    var showWhatsNew = false
    /// The park the phone is in, from GPS while ParkWait is open and the park fences otherwise.
    private(set) var insideParkId: String? = UserDefaults.standard.string(forKey: "planner.insidePark")
    private var insideConfirmed: Date? = UserDefaults.standard.object(forKey: "planner.insideAt") as? Date
    /// A park hop suggestion to show on screen.
    var hopSuggestion: HopSuggestion?
    /// Bumped to open Park hop.
    private(set) var hopRequested = 0
    private var fenceSignature = ""
    private(set) var rideLog: [RideLogEntry] = []
    /// Rides, shows and restaurants starred by the guest.
    private(set) var favorites: Set<String> = []
    private var started = false
    #if os(iOS)
    /// The ride the phone is staying beside (in line or on it), for marking rides ridden (NextRide.swift).
    @ObservationIgnored var rideStay: RideStay?
    /// When the last what-to-ride-next alert went out.
    @ObservationIgnored var lastNextAlert: Date = .distantPast
    #endif

    init() {
        walkWeight = UserDefaults.standard.object(forKey: "planner.walkWeight") as? Double ?? 0.5
        selectedParkId = UserDefaults.standard.string(forKey: "planner.park")
        favorites = Set(UserDefaults.standard.stringArray(forKey: "planner.favorites") ?? [])
        if let data = UserDefaults.standard.data(forKey: "planner.rideLog"),
           let list = try? JSONDecoder().decode([RideLogEntry].self, from: data) {
            rideLog = list.filter { Date().timeIntervalSince($0.at) < 30 * 86_400 }
        }
        #if os(iOS)
        // Set here, not in start(): iOS can launch ParkWait in the background for a park fence, with no screen.
        location.onUpdate = { [weak self] p in
            self?.noteVisit(p)
            self?.updateInside()
            self?.trackRide(p)
        }
        location.onFence = { [weak self] in self?.fenceChanged() }
        location.wantsAlways = followLocation
        bands.onCount = { [weak self] n in self?.bandsCounted(n) }
        bands.onBeacon = { [weak self] sender, body, rssi in self?.beacons.note(sender: sender, body: body, rssi: rssi) }
        beacons.park = { [weak self] in self?.inParkForAlerts }
        beacons.location = location
        beacons.server = homeServer
        beacons.streaming = streamBeacons
        #endif
        alerts.onOpenHop = { [weak self] in self?.openParkHop() }
        // Waits on screen are projected ahead when the home server's ride model has them (NextRide.swift).
        parks.shown = { [weak self] b in self?.projected(b) ?? b }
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
        if followLocation, location.status != .denied, location.status != .restricted { location.begin() }
        #endif
        setActive(true)
        if hopAlerts || alerts.rainAlerts {
            Task { await alerts.readPermission(); alerts.askIfUndecided() }
        }
    }

    private func afterRefresh(_ boards: [ParkBoard]) {
        history.record(boards)
        if appActive { refreshBandDensity(); refreshSoon() }
        sendToWatch()
        refreshPredictions()
        updateFences()
        updateInside()
        Task {
            await weather.refresh(parks: parks.parkCenters)
            alerts.check(boards: boards, weather: weather.outlook, parkNames: parkNames, inPark: inParkForAlerts)
            checkHop(foreground: true)
        }
    }

    /// One read and alert check, for iOS background refresh.
    func backgroundRefresh() async {
        parks.onRefreshed = { [weak self] boards in self?.history.record(boards) }
        await parks.refreshOnce(chosen: settings.parkIds)
        parks.onRefreshed = { [weak self] boards in self?.afterRefresh(boards) }
        await weather.refresh(parks: parks.parkCenters)
        updateInside()
        alerts.check(boards: parks.posted, weather: weather.outlook, parkNames: parkNames, inPark: inParkForAlerts)
        checkHop(foreground: false)
        history.flush()
    }

    var parkNames: [String: String] {
        Dictionary(parks.boards.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: - Predictions (from the model on the home server)

    /// The home server's predictions per park, refreshed every few minutes while ParkWait is open.
    private(set) var serverPredictions: [String: ServerPredictions] = [:]
    /// Why the last fetch failed, if it did.
    private(set) var predictionError: String?
    /// True once a fetch has been tried since the server was paired.
    private(set) var predictionsTried = false
    private var predictionsFetched: [String: Date] = [:]
    private var fetchingPredictions = false

    func refreshPredictions(force: Bool = false) {
        guard homeServer.isSetUp else {
            serverPredictions = [:]
            predictionsFetched = [:]
            predictionError = nil
            predictionsTried = false
            return
        }
        guard !fetchingPredictions else { return }
        let ids = parks.boards.map(\.id)
        let due = ids.filter { force || Date().timeIntervalSince(predictionsFetched[$0] ?? .distantPast) > 10 * 60 }
        guard !due.isEmpty else { return }
        fetchingPredictions = true
        Task {
            var failure: String?
            for id in due {
                do {
                    serverPredictions[id] = try await homeServer.predictions(park: id, days: 7)
                    predictionsFetched[id] = Date()
                } catch {
                    failure = ServerError.describe(error)
                    break
                }
            }
            predictionError = failure
            predictionsTried = true
            fetchingPredictions = false
        }
    }

    /// The model the server trained, as reported with the last predictions.
    var serverModel: ServerPredictions.Model? {
        serverPredictions.values.compactMap(\.model).max { $0.ts < $1.ts }
    }

    private func serverDay(_ parkId: String, date: String) -> ServerPredictions.Day? {
        serverPredictions[parkId]?.days.first { $0.date == date }
    }

    private func todayPoints(_ id: String, board: ParkBoard) -> [CurvePoint] {
        guard let day = serverDay(board.id, date: HistoryStore.dayString(Date(), tz: board.timeZone)) else { return [] }
        let pts: [ServerPredictions.Point]
        if id == HistoryStore.parkKey(board.id) {
            pts = day.park
        } else {
            pts = day.rides?.first { $0.id == id }?.points ?? []
        }
        return pts.map { CurvePoint(at: Date(timeIntervalSince1970: $0.ts), minutes: $0.minutes) }
    }

    /// True when the server has a prediction for this ride (or park key) today.
    func hasPrediction(_ id: String, board: ParkBoard) -> Bool { !todayPoints(id, board: board).isEmpty }

    /// True when the server predicts anything for this park in the days ahead.
    func hasPredictions(_ board: ParkBoard) -> Bool { !(serverPredictions[board.id]?.days.isEmpty ?? true) }

    /// Rides at this park the server predicts today; the park average is over these.
    func predictedRides(_ board: ParkBoard) -> Set<String> {
        guard let day = serverDay(board.id, date: HistoryStore.dayString(Date(), tz: board.timeZone)) else { return [] }
        return Set((day.rides ?? []).map(\.id))
    }

    func now(in board: ParkBoard) -> (slot: Int, weekday: Int) {
        HistoryStore.slotAndWeekday(Date(), tz: board.timeZone)
    }

    /// The expected wait for this ride (or park key) in the current 15 minutes, from the server's model.
    func usualNow(_ id: String, board: ParkBoard) -> Double? {
        let t = Date()
        return todayPoints(id, board: board).last { $0.at <= t && t < $0.at.addingTimeInterval(900) }?.minutes
    }

    /// How much of the gap between the wait now and the forecast now still holds `minutes` later,
    /// measured by the server on days its model never saw.
    func carry(minutesAhead m: Double) -> Double {
        guard let table = serverModel?.sameDay, !table.isEmpty else { return 0 }
        let pts = table.compactMap { k, v in Double(k).map { ($0, v) } }.sorted { $0.0 < $1.0 }
        guard let first = pts.first, let last = pts.last else { return 0 }
        if m <= first.0 { return first.1 }
        if m >= last.0 { return last.1 }
        for (a, b) in zip(pts, pts.dropFirst()) where m <= b.0 {
            return a.1 + (b.1 - a.1) * (m - a.0) / (b.0 - a.0)
        }
        return last.1
    }

    /// Predicted waits from now to the end of the server's forecast for today, moved by how far the wait
    /// now runs from the forecast (fading out as the server measured).
    func curveToday(_ id: String, board: ParkBoard, current: Double?) -> [CurvePoint] {
        let pts = todayPoints(id, board: board)
        let t = Date()
        guard let nowIdx = pts.lastIndex(where: { $0.at <= t }) else {
            return pts.filter { $0.at > t }
        }
        let base = pts[nowIdx].minutes
        let gap = current.map { $0 - base }
        return pts[nowIdx...].map { p in
            guard let gap else { return p }
            let ahead = max(0, p.at.timeIntervalSince(t) / 60)
            return CurvePoint(at: p.at, minutes: max(0, p.minutes + carry(minutesAhead: ahead) * gap))
        }
    }

    /// The lowest predicted wait from 30 minutes out to the end of today's forecast.
    func bestLater(_ id: String, board: ParkBoard, current: Double?) -> CurvePoint? {
        let soon = Date().addingTimeInterval(30 * 60)
        return curveToday(id, board: board, current: current).filter { $0.at >= soon }.min { $0.minutes < $1.minutes }
    }

    /// Expected park average for a date ahead, from the server's forecast for that day.
    func forecast(parkId: String, name: String, date: String, tz: TimeZone) -> DayForecast? {
        guard let day = serverDay(parkId, date: date), !day.park.isEmpty else { return nil }
        let curve = day.park.map { CurvePoint(at: Date(timeIntervalSince1970: $0.ts), minutes: $0.minutes) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let weekday = cal.component(.weekday, from: curve[0].at)
        let avg = curve.map(\.minutes).reduce(0, +) / Double(curve.count)
        return DayForecast(parkId: parkId, parkName: name, date: date, weekday: weekday, average: avg,
                           quietest: curve.min { $0.minutes < $1.minutes },
                           busiest: curve.max { $0.minutes < $1.minutes },
                           curve: curve, hours: parks.hoursByDate[parkId]?[date])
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
        #if os(iOS)
        suggestNext(after: ride, marked: false)
        #endif
    }

    /// Marks a ride ridden that the phone saw you ride, unless you marked it in the last 30 minutes.
    func logRideSeen(_ ride: RideWait, stay: RideStay) {
        if rideLog.contains(where: { $0.rideId == ride.id && Date().timeIntervalSince($0.at) < 30 * 60 }) { return }
        rideLog.append(RideLogEntry(rideId: ride.id, name: ride.name, at: Date(),
                                    stayed: (Date().timeIntervalSince(stay.since) / 60).rounded(),
                                    postedThen: stay.postedThen, projectedThen: stay.projectedThen, bandsThen: stay.bandsThen,
                                    parkId: stay.park))
        saveLog()
        sendRideTimes()
        #if os(iOS)
        suggestNext(after: ride, marked: true)
        #endif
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

    // MARK: - Which park you're in

    /// The park you're in, when that's known now: the park fence says so (Always location), or GPS said so in
    /// the last 45 minutes. Rain and park hop alerts go out only then.
    var inParkForAlerts: String? {
        #if os(iOS)
        guard let id = insideParkId else { return nil }
        if location.fencesWork, location.fenced.contains(id) { return id }
        if let t = insideConfirmed, Date().timeIntervalSince(t) < 45 * 60 { return id }
        #endif
        return nil
    }

    func updateInside() {
        #if os(iOS)
        if let p = location.point, let at = location.pointAt, Date().timeIntervalSince(at) < 10 * 60,
           !parks.placeInfo.isEmpty {
            // Inside: within 250 m of one of the park's rides, shows or restaurants; out again past 600 m.
            var best: (id: String, d: Double)?
            for place in parks.placeInfo.values {
                let d = place.point.distance(to: p)
                if best == nil || d < best!.d { best = (place.parkId, d) }
            }
            if let best, best.d < 250 || (best.id == insideParkId && best.d < 600) {
                setInside(best.id)
            } else {
                setInside(nil)
            }
            return
        }
        if location.fencesWork {
            let f = location.fenced
            if f.isEmpty {
                setInside(nil)
            } else if let cur = insideParkId, f.contains(cur) {
                setInside(cur)
            } else if let last = location.point {
                setInside(f.min { (parks.parkCenters[$0]?.distance(to: last) ?? .infinity) < (parks.parkCenters[$1]?.distance(to: last) ?? .infinity) })
            } else {
                setInside(f.sorted().first)
            }
        }
        #endif
    }

    private func setInside(_ id: String?) {
        #if os(iOS)
        // GPS stays on with Park Pulse in the background only while you're in a park (ride detection).
        location.keepInBackground(followLocation && id != nil)
        if id == nil { rideStay = nil }
        #endif
        if id != nil {
            insideConfirmed = Date()
            UserDefaults.standard.set(insideConfirmed, forKey: "planner.insideAt")
        }
        guard id != insideParkId else { return }
        insideParkId = id
        UserDefaults.standard.set(id, forKey: "planner.insidePark")
        if let id, followLocation, parks.boards.contains(where: { $0.id == id }), selectedParkId != id {
            selectedParkId = id
        }
    }

    /// A circle around each of your parks, sized to its rides, for iOS to watch with ParkWait closed.
    private func updateFences() {
        #if os(iOS)
        guard followLocation || alerts.rainAlerts || hopAlerts else { return }
        var f: [String: (center: GeoPoint, radius: Double)] = [:]
        for b in parks.boards {
            guard let c = parks.parkCenters[b.id] else { continue }
            let far = parks.placeInfo.values.filter { $0.parkId == b.id && $0.kind == "ATTRACTION" }
                .map { $0.point.distance(to: c) }.max() ?? 600
            f[b.id] = (c, min(max(far + 150, 400), 2000))
        }
        let sig = f.keys.sorted().map { "\($0):\(Int(f[$0]!.radius))" }.joined(separator: ",")
        guard !f.isEmpty, sig != fenceSignature else { return }
        fenceSignature = sig
        location.fence(f)
        #endif
    }

    private func fenceChanged() {
        let before = inParkForAlerts
        updateInside()
        #if os(iOS)
        // Arrived at a park with ParkWait closed: read the waits and weather now, for the rain and hop checks.
        if UIApplication.shared.applicationState != .active, let arrived = inParkForAlerts, arrived != before {
            guard arrivalTask == .invalid else { return }
            arrivalTask = UIApplication.shared.beginBackgroundTask(withName: "park-arrival") { [weak self] in
                self?.endArrivalTask()
            }
            Task {
                await backgroundRefresh()
                endArrivalTask()
            }
        }
        #endif
    }

    #if os(iOS)
    private var arrivalTask = UIBackgroundTaskIdentifier.invalid

    private func endArrivalTask() {
        guard arrivalTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(arrivalTask)
        arrivalTask = .invalid
    }
    #endif

    // MARK: - MagicBands nearby

    /// ParkWait came on screen or left it: the band count runs only on screen (iOS gives no
    /// manufacturer-data broadcasts to a background scan).
    func setActive(_ active: Bool) {
        appActive = active
        updateBandScan()
        if active { refreshBandDensity(); refreshSoon() }
    }

    // MARK: - Next hour (the home server's ride model)

    /// Per park: the ride model's answer, newest first read.
    private(set) var soon: [String: ServerSoon] = [:]
    private(set) var soonError: String?
    /// The busy-park correction learned on the home server (nil until read).
    private(set) var busy: ServerBusy?
    @ObservationIgnored private var busyFetched: Date = .distantPast
    @ObservationIgnored private var sendingRideTimes = false
    private var soonFetched: [String: Date] = [:]

    func refreshSoon(force: Bool = false) {
        sendRideTimes()
        refreshBusy()
        guard showPicks, homeServer.isSetUp, let id = currentBoard?.id else { return }
        if !force, let t = soonFetched[id], Date().timeIntervalSince(t) < 60 { return }
        soonFetched[id] = Date()
        Task { await loadSoon(id) }
    }

    private func loadSoon(_ park: String) async {
        do {
            storeSoon(try await homeServer.soon(park: park), park: park)
        } catch {
            soonError = ServerError.describe(error)
        }
    }

    /// Sends the home server each ride the phone saw you ride that it doesn't have yet.
    func sendRideTimes() {
        guard homeServer.isSetUp, !sendingRideTimes else { return }
        let todo = rideLog.filter { $0.stayed != nil && $0.parkId != nil && $0.sent != true }
        guard !todo.isEmpty else { return }
        sendingRideTimes = true
        Task {
            for e in todo {
                guard let park = e.parkId, let stayed = e.stayed else { continue }
                do {
                    try await homeServer.sendRideTime(park: park, ride: e.rideId, at: e.at, stayed: stayed,
                                                      posted: e.postedThen, projected: e.projectedThen, bands: e.bandsThen)
                    if let i = rideLog.firstIndex(where: { $0.id == e.id }) { rideLog[i].sent = true }
                } catch {
                    break
                }
            }
            saveLog()
            sendingRideTimes = false
        }
    }

    /// The busy-park correction from the home server, read again every 10 minutes while Park Pulse is open.
    func refreshBusy() {
        guard homeServer.isSetUp, Date().timeIntervalSince(busyFetched) > 600 else { return }
        busyFetched = Date()
        Task { if let b = try? await homeServer.busy() { busy = b } }
    }

    /// Keeps the ride model's newest answer for a park.
    func storeSoon(_ s: ServerSoon, park: String) {
        soon[park] = s
        soonFetched[park] = Date()
        soonError = nil
        sendToWatch()
    }

    /// Minutes to walk there, or 0 without a location.
    func walkOrZero(_ rideId: String) -> Double { walkMinutes(to: rideId) ?? 0 }

    /// What the next hour holds for the rides in a park, ready for the screen and the Watch: rides far
    /// shorter than usual when you'd get there, rides about to drop (come back in N), rides far longer than
    /// usual, rides that often stop around now.
    func picks(_ park: String) -> [RidePick] {
        guard let s = soon[park] else { return [] }
        var out: [RidePick] = []
        for r in s.rides {
            let name = r.name ?? r.id
            let walk = walkMinutes(to: r.id)
            let at = walk ?? 0
            let arrive = r.wait(inMinutes: at)
            let usualThen = r.usual(inMinutes: at)
            var kind: RidePick.Kind?
            var comeBack: Int?
            var then = arrive
            if r.drop, Double(r.bestIn) > at + 5 {
                kind = .dropsSoon
                comeBack = max(0, Int((Double(r.bestIn) - at).rounded()))
                then = r.bestMinutes
            } else if let u = usualThen, u - arrive >= max(10, 0.3 * u) {
                kind = .shortNow
            } else if r.abnormal == true, let u = r.usual, r.minutes > u {
                kind = .longNow
            }
            if kind == nil, r.stopLikely == true { kind = .mayStop }
            guard let kind else { continue }
            out.append(RidePick(id: r.id, name: name, kind: kind, now: r.minutes, arrive: arrive, then: then,
                                usual: usualThen ?? r.usual, walk: walk, comeBackIn: comeBack,
                                stopLikely: r.stopLikely == true))
        }
        // Instead of a long one: the best short pick.
        let best = out.filter { $0.kind == .shortNow }.min { $0.arrive - ($0.usual ?? $0.arrive) < $1.arrive - ($1.usual ?? $1.arrive) }
        for i in out.indices where out[i].kind == .longNow || out[i].kind == .dropsSoon {
            if let best, best.id != out[i].id { out[i].instead = best.name }
        }
        return out.sorted { $0.kind.order != $1.kind.order ? $0.kind.order < $1.kind.order : $0.saving > $1.saving }
    }

    private func watchPicks(_ park: String) -> WatchPayload {
        let b = parks.boards.first { $0.id == park }
        return WatchPayload(park: b?.name ?? "", at: Date().timeIntervalSince1970,
                            picks: Array(picks(park).prefix(12)).map(\.watch),
                            waits: (b?.rides ?? []).filter { $0.status == .operating && $0.wait != nil }
                                .sorted { ($0.wait ?? 0) < ($1.wait ?? 0) }.prefix(25)
                                .map { WatchPayload.Wait(name: $0.name, minutes: $0.wait ?? 0, favorite: isFavorite($0.id)) })
    }

    /// Sends the newest picks and waits to the Watch (also after live waits change).
    func sendToWatch() {
        #if os(iOS)
        guard let id = currentBoard?.id else { return }
        watchLink.send(picks: watchPicks(id))
        #endif
    }

    private func updateBandScan() {
        #if os(iOS)
        // One Bluetooth scan serves both: the band count and the park beacons (mapping and position).
        if (countBands || streamBeacons) && appActive {
            bands.start()
            beacons.start()
        } else {
            bands.stop()
            beacons.stop()
        }
        #endif
    }

    private func bandsCounted(_ n: Int) {
        guard countBands, let park = inParkForAlerts else { return }
        guard homeServer.isSetUp else {
            bandSendProblem = "Pair the home server to keep these counts."
            return
        }
        Task {
            do {
                try await homeServer.sendBands(park: park, bands: n, windowSeconds: 60)
                bandSendProblem = nil
                await loadBandDensity(park)
            } catch {
                bandSendProblem = ServerError.describe(error)
            }
        }
    }

    func refreshBandDensity() {
        guard homeServer.isSetUp, let id = currentBoard?.id else { return }
        Task { await loadBandDensity(id) }
    }

    private func loadBandDensity(_ park: String) async {
        if let d = try? await homeServer.bands(park: park) { bandDensity[park] = d }
    }

    // MARK: - Park hop

    struct HopSuggestion: Identifiable, Equatable {
        var id: String { fromId + ">" + toId }
        let fromId: String
        let toId: String
        let fromName: String
        let toName: String
        let fromWait: Int
        let toWait: Int
        /// True when both come from the forecast for the next 3 hours, false when from the waits right now.
        let ahead: Bool

        var title: String { "Park hop? \(toName) looks shorter" }
        var body: String {
            ahead ? "Next 3 hours: about \(toWait) min average at \(toName), \(fromWait) min here at \(fromName)."
                  : "Right now: \(toWait) min average at \(toName), \(fromWait) min here at \(fromName)."
        }
    }

    /// How busy a park is: the average now, the same over the predicted rides, the usual for now, and the
    /// predicted average over the next 3 hours.
    func parkLoad(_ b: ParkBoard) -> (now: Double?, same: Double?, usual: Double?, next: Double?) {
        let now = averageNow(b)
        let same = averageNow(b, among: predictedRides(b))
        let pk = HistoryStore.parkKey(b.id)
        let usual = usualNow(pk, board: b)
        let soon = curveToday(pk, board: b, current: same).filter { $0.at < Date().addingTimeInterval(3 * 3600) }
        let next = soon.isEmpty ? nil : soon.map(\.minutes).reduce(0, +) / Double(soon.count)
        return (now, same, usual, next)
    }

    /// While you're in a park: when another open park nearby (same resort, open 2 more hours or longer)
    /// looks at least 15 minutes and a quarter shorter, says so once every 2 hours for that pair.
    func checkHop(foreground: Bool) {
        guard hopAlerts, let here = inParkForAlerts, let hb = parks.boards.first(where: { $0.id == here }),
              isOpenNow(hb) else { return }
        let hl = parkLoad(hb)
        var best: (board: ParkBoard, mine: Double, theirs: Double, ahead: Bool)?
        for b in parks.boards where b.id != here && isOpenNow(b) {
            if let c = b.mainHours?.closing, c.timeIntervalSinceNow < 2 * 3600 { continue }
            if let a = parks.parkCenters[here], let o = parks.parkCenters[b.id], a.distance(to: o) > 15_000 { continue }
            let l = parkLoad(b)
            let ahead = hl.next != nil && l.next != nil
            guard let mine = ahead ? hl.next : hl.now, let theirs = ahead ? l.next : l.now else { continue }
            guard mine - theirs >= 15, theirs <= mine * 0.75 else { continue }
            if best == nil || theirs < best!.theirs { best = (b, mine, theirs, ahead) }
        }
        guard let best else { return }
        var shown = UserDefaults.standard.dictionary(forKey: "planner.hopShown") as? [String: Double] ?? [:]
        let key = "\(here)>\(best.board.id)"
        if let t = shown[key], Date().timeIntervalSince1970 - t < 2 * 3600 { return }
        shown[key] = Date().timeIntervalSince1970
        UserDefaults.standard.set(shown, forKey: "planner.hopShown")
        let s = HopSuggestion(fromId: here, toId: best.board.id, fromName: hb.name, toName: best.board.name,
                              fromWait: Int(best.mine.rounded()), toWait: Int(best.theirs.rounded()), ahead: best.ahead)
        #if os(iOS)
        let onScreen = UIApplication.shared.applicationState == .active
        #else
        let onScreen = true
        #endif
        if foreground && onScreen {
            hopSuggestion = s
        } else {
            alerts.sendHop(key: key, title: s.title, body: s.body)
        }
    }

    func openParkHop() { hopRequested += 1 }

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
