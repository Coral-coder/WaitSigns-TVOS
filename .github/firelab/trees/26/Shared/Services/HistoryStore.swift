import Foundation
import Observation

/// One day of observed waits for one ride (or one park's average), in 15-minute slots.
struct SeriesDay: Codable, Equatable {
    /// Mean standby minutes x 10 per slot; -1 where nothing was seen.
    var w: [Int]
    /// How many readings went into each slot's mean.
    var n: [Int]

    static let slots = 96

    init() {
        w = Array(repeating: -1, count: Self.slots)
        n = Array(repeating: 0, count: Self.slots)
    }

    mutating func add(_ minutes: Double, slot: Int) {
        guard slot >= 0, slot < Self.slots else { return }
        let count = n[slot]
        let old = count > 0 ? Double(w[slot]) / 10 : 0
        let mean = (old * Double(count) + minutes) / Double(count + 1)
        w[slot] = Int((mean * 10).rounded())
        n[slot] = min(count + 1, 250)
    }

    func value(_ slot: Int) -> Double? {
        guard slot >= 0, slot < Self.slots, n[slot] > 0, w[slot] >= 0 else { return nil }
        return Double(w[slot]) / 10
    }

    /// Keeps, slot by slot, whichever copy saw more readings. Merging the same day twice changes nothing.
    mutating func merge(_ other: SeriesDay) {
        guard other.w.count == Self.slots, other.n.count == Self.slots else { return }
        for i in 0..<Self.slots where other.n[i] > n[i] {
            w[i] = other.w[i]
            n[i] = other.n[i]
        }
    }
}

/// Everything recorded on one park-local calendar day.
struct DayRecord: Codable {
    var date: String
    /// 1 = Sunday ... 7 = Saturday.
    var weekday: Int
    var series: [String: SeriesDay] = [:]
    var names: [String: String] = [:]
    /// Ride id -> park id.
    var parkOf: [String: String] = [:]
}

/// Live waits recorded every time the app reads them, kept on the device so the wait model can
/// learn from them. The Apple TV, which stays on, records all day; iPhone, iPad and Mac also
/// copy its history over the home network.
@MainActor
@Observable
final class HistoryStore {
    enum Place { case caches, appSupport }

    nonisolated static func parkKey(_ parkId: String) -> String { "park:\(parkId)" }

    private(set) var days: [String: DayRecord] = [:]
    /// Bumped whenever the history changes in a way the model should see.
    private(set) var version = 0
    private(set) var loaded = false

    private let dir: URL
    private var dirty: Set<String> = []
    private var saveTask: Task<Void, Never>?
    private var lastBump: Date = .distantPast
    nonisolated static let keepDays = 400

    init(place: Place) {
        let fm = FileManager.default
        let base: URL
        switch place {
        case .caches: base = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        case .appSupport: base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        }
        dir = base.appendingPathComponent("ParkWait/History", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let d = dir
        Task {
            let found = await Task.detached { HistoryStore.readAll(d) }.value
            for (k, v) in found where self.days[k] == nil { self.days[k] = v }
            for (k, v) in found {
                guard var mine = self.days[k] else { continue }
                Self.merge(v, into: &mine)
                self.days[k] = mine
            }
            self.loaded = true
            self.version += 1
        }
    }

    nonisolated private static func readAll(_ dir: URL) -> [String: DayRecord] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        let cutoff = dayString(Date().addingTimeInterval(-Double(keepDays) * 86_400), tz: .current)
        var out: [String: DayRecord] = [:]
        let decoder = JSONDecoder()
        for name in names where name.hasSuffix(".json") {
            let url = dir.appendingPathComponent(name)
            let key = String(name.dropLast(5))
            if key < cutoff { try? fm.removeItem(at: url); continue }
            guard let data = try? Data(contentsOf: url),
                  let rec = try? decoder.decode(DayRecord.self, from: data) else { continue }
            out[rec.date] = rec
        }
        return out
    }

    nonisolated static func dayString(_ date: Date, tz: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Slot (0-95) and weekday (1-7) of a moment in the park's own time.
    nonisolated static func slotAndWeekday(_ date: Date, tz: TimeZone) -> (slot: Int, weekday: Int) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let c = cal.dateComponents([.hour, .minute, .weekday], from: date)
        return (((c.hour ?? 0) * 60 + (c.minute ?? 0)) / 15, c.weekday ?? 1)
    }

    /// Adds one reading of every operating ride, and each park's average across its rides.
    func record(_ boards: [ParkBoard]) {
        for board in boards {
            guard let at = board.liveUpdated, Date().timeIntervalSince(at) < 600 else { continue }
            let key = Self.dayString(at, tz: board.timeZone)
            let sw = Self.slotAndWeekday(at, tz: board.timeZone)
            var rec = days[key] ?? DayRecord(date: key, weekday: sw.weekday)
            var waits: [Double] = []
            for ride in board.rides where ride.status == .operating {
                guard let w = ride.wait else { continue }
                var s = rec.series[ride.id] ?? SeriesDay()
                s.add(Double(w), slot: sw.slot)
                rec.series[ride.id] = s
                rec.names[ride.id] = ride.name
                rec.parkOf[ride.id] = board.id
                waits.append(Double(w))
            }
            if waits.count >= 3 {
                let pk = Self.parkKey(board.id)
                var s = rec.series[pk] ?? SeriesDay()
                s.add(waits.reduce(0, +) / Double(waits.count), slot: sw.slot)
                rec.series[pk] = s
                rec.names[pk] = board.name
                rec.parkOf[pk] = board.id
            }
            if !waits.isEmpty {
                days[key] = rec
                dirty.insert(key)
            }
        }
        // The model only needs a fresh look now and then, not on every reading.
        if Date().timeIntervalSince(lastBump) > 30 * 60 {
            lastBump = Date()
            version += 1
        }
        scheduleSave()
    }

    private static func merge(_ other: DayRecord, into mine: inout DayRecord) {
        for (id, s) in other.series {
            var m = mine.series[id] ?? SeriesDay()
            m.merge(s)
            mine.series[id] = m
        }
        mine.names.merge(other.names) { a, _ in a }
        mine.parkOf.merge(other.parkOf) { a, _ in a }
    }

    /// Merges days copied from another device. Returns how many days changed.
    @discardableResult
    func merge(_ records: [DayRecord]) -> Int {
        var changed = 0
        for r in records {
            guard r.date.count == 10 else { continue }
            var mine = days[r.date] ?? DayRecord(date: r.date, weekday: r.weekday)
            let before = mine.series
            Self.merge(r, into: &mine)
            if mine.series != before {
                days[r.date] = mine
                dirty.insert(r.date)
                changed += 1
            }
        }
        if changed > 0 {
            version += 1
            scheduleSave()
        }
        return changed
    }

    /// Days on or after `since` (yyyy-MM-dd), as JSON, for another device.
    func export(since: String) -> Data {
        let list = days.values.filter { $0.date >= since }.sorted { $0.date < $1.date }
        return (try? JSONEncoder().encode(list)) ?? Data("[]".utf8)
    }

    var dayCount: Int { days.count }
    var firstDay: String? { days.keys.min() }

    /// Everything recorded for one series, oldest day first.
    func samples(for id: String) -> [(date: String, weekday: Int, day: SeriesDay)] {
        days.values.compactMap { r in r.series[id].map { (r.date, r.weekday, $0) } }
            .sorted { $0.date < $1.date }
    }

    func name(of id: String) -> String? {
        for r in days.values { if let n = r.names[id] { return n } }
        return nil
    }

    private func scheduleSave() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20 * 1_000_000_000)
            self?.flush()
        }
    }

    /// Writes changed days now (also called when the app goes to the background).
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        let keys = dirty
        dirty.removeAll()
        let items = keys.compactMap { k in days[k].map { (k, $0) } }
        let d = dir
        guard !items.isEmpty else { return }
        Task.detached(priority: .utility) {
            let enc = JSONEncoder()
            for (k, rec) in items {
                guard let data = try? enc.encode(rec) else { continue }
                try? data.write(to: d.appendingPathComponent("\(k).json"), options: .atomic)
            }
        }
    }
}
