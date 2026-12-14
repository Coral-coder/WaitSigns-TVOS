import Foundation

/// A small wait-time model, trained on this device from recorded waits only.
///
/// The usual wait for a weekday and time of day is a ridge regression on daily cycles
/// (sine and cosine of the time of day), the day of the week and a weekend shape. How far today
/// runs above or below usual fades out over the next hours at a rate learned from the history
/// (an AR(1) on the leftovers), so a busy morning still says something about the afternoon.
struct WaitModel: Sendable {
    let weights: [Double]
    /// How much of a gap from usual carries over to the next 15 minutes.
    let carry: Double
    /// Mean miss in minutes on the newest recorded day, predicted from the days before it.
    let typicalMiss: Double?
    let days: Int
    let readings: Int
    /// Slots (0-95) where this series has ever been seen; nothing is predicted outside them.
    let seenSlots: Set<Int>

    static let minDays = 3
    static let minCells = 30

    static func features(weekday: Int, slot: Double) -> [Double] {
        let x = slot / 96 * 2 * .pi
        let weekend: Double = (weekday == 1 || weekday == 7) ? 1 : 0
        var f: [Double] = [1]
        for k in 1...4 {
            f.append(sin(Double(k) * x))
            f.append(cos(Double(k) * x))
        }
        f.append(weekend)
        f.append(weekend * sin(x))
        f.append(weekend * cos(x))
        for d in 2...7 { f.append(weekday == d ? 1 : 0) }
        return f
    }

    func usual(weekday: Int, slot: Int) -> Double? {
        guard seenSlots.contains(slot) else { return nil }
        let f = Self.features(weekday: weekday, slot: Double(slot))
        var y = 0.0
        for i in 0..<f.count { y += f[i] * weights[i] }
        return max(0, y)
    }

    /// Expected wait at `slot` today, given the wait seen now at `nowSlot`.
    func predict(weekday: Int, slot: Int, nowSlot: Int, now: Double?) -> Double? {
        guard let base = usual(weekday: weekday, slot: slot) else { return nil }
        guard let now, let baseNow = usual(weekday: weekday, slot: nowSlot), slot >= nowSlot else { return base }
        let fade = pow(carry, Double(slot - nowSlot))
        return max(0, base + fade * (now - baseNow))
    }

    // MARK: - Training

    struct Row {
        let dayIndex: Int
        let weekday: Int
        let slot: Int
        let value: Double
        let count: Int
    }

    static func rows(from samples: [(date: String, weekday: Int, day: SeriesDay)]) -> [Row] {
        var out: [Row] = []
        for (i, s) in samples.enumerated() {
            for slot in 0..<SeriesDay.slots {
                if let v = s.day.value(slot) {
                    out.append(Row(dayIndex: i, weekday: s.weekday, slot: slot, value: v, count: s.day.n[slot]))
                }
            }
        }
        return out
    }

    /// Nil until there are enough days to learn from.
    static func train(_ samples: [(date: String, weekday: Int, day: SeriesDay)]) -> WaitModel? {
        let all = rows(from: samples)
        let dayCount = Set(all.map(\.dayIndex)).count
        guard dayCount >= minDays, all.count >= minCells else { return nil }
        guard var model = fit(all, dayCount: samples.count) else { return nil }

        // Check it on the newest day, learned without that day.
        let last = all.map(\.dayIndex).max() ?? 0
        let train = all.filter { $0.dayIndex != last }
        let test = all.filter { $0.dayIndex == last }
        if Set(train.map(\.dayIndex)).count >= minDays - 1, !test.isEmpty,
           let check = fit(train, dayCount: samples.count) {
            var miss = 0.0, n = 0
            for r in test {
                if let p = check.usual(weekday: r.weekday, slot: r.slot) {
                    miss += abs(p - r.value); n += 1
                }
            }
            if n > 0 {
                model = WaitModel(weights: model.weights, carry: model.carry, typicalMiss: miss / Double(n),
                                  days: model.days, readings: model.readings, seenSlots: model.seenSlots)
            }
        }
        return model
    }

    private static func fit(_ rows: [Row], dayCount: Int) -> WaitModel? {
        let p = features(weekday: 1, slot: 0).count
        var a = Array(repeating: Array(repeating: 0.0, count: p), count: p)
        var b = Array(repeating: 0.0, count: p)
        let newest = rows.map(\.dayIndex).max() ?? 0
        for r in rows {
            // Recent days count more (half weight after three weeks); busier slots a little more.
            let age = Double(newest - r.dayIndex)
            let w = pow(0.5, age / 21) * min(Double(r.count), 20).squareRoot()
            let f = features(weekday: r.weekday, slot: Double(r.slot))
            for i in 0..<p {
                b[i] += w * f[i] * r.value
                for j in i..<p { a[i][j] += w * f[i] * f[j] }
            }
        }
        for i in 0..<p { for j in 0..<i { a[i][j] = a[j][i] } }
        for i in 1..<p { a[i][i] += 2.0 }
        guard let weights = solve(a, b) else { return nil }

        let tmp = WaitModel(weights: weights, carry: 0, typicalMiss: nil, days: 0, readings: 0,
                            seenSlots: Set(rows.map(\.slot)))
        // Carry-over: how a gap from usual in one slot follows into the next.
        var byDay: [Int: [Int: Double]] = [:]
        for r in rows {
            if let u = tmp.usual(weekday: r.weekday, slot: r.slot) { byDay[r.dayIndex, default: [:]][r.slot] = r.value - u }
        }
        var num = 0.0, den = 0.0
        for (_, gaps) in byDay {
            for (slot, g) in gaps {
                if let next = gaps[slot + 1] { num += g * next; den += g * g }
            }
        }
        let carry = den > 0 ? min(max(num / den, 0), 0.98) : 0.8
        return WaitModel(weights: weights, carry: carry, typicalMiss: nil,
                         days: Set(rows.map(\.dayIndex)).count, readings: rows.reduce(0) { $0 + $1.count },
                         seenSlots: Set(rows.map(\.slot)))
    }

    /// Gaussian elimination with partial pivoting.
    private static func solve(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        var m = a
        var v = b
        let n = v.count
        for col in 0..<n {
            var pivot = col
            for r in col..<n where abs(m[r][col]) > abs(m[pivot][col]) { pivot = r }
            guard abs(m[pivot][col]) > 1e-9 else { return nil }
            if pivot != col { m.swapAt(pivot, col); v.swapAt(pivot, col) }
            for r in (col + 1)..<n {
                let f = m[r][col] / m[col][col]
                if f == 0 { continue }
                for c in col..<n { m[r][c] -= f * m[col][c] }
                v[r] -= f * v[col]
            }
        }
        var x = Array(repeating: 0.0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var s = v[r]
            for c in (r + 1)..<n { s -= m[r][c] * x[c] }
            x[r] = s / m[r][r]
        }
        return x.allSatisfy(\.isFinite) ? x : nil
    }
}
