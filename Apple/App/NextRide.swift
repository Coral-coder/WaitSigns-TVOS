import Foundation
#if os(iOS)
import UIKit
#endif

/// Waits projected ahead, rides marked ridden from where the phone stayed, and what to ride next.
extension PlannerModel {
    /// Minutes ahead the waits on screen are projected to: where a line will be by the time you're in it.
    static let projectAhead = 15

    /// A board with each ride's wait projected `projectAhead` minutes out by the home server's ride model, and,
    /// in the park you're in, the busy-park extra added when more MagicBands are around you than usual.
    /// Rides the model has no fresh answer for keep the posted wait.
    func projected(_ b: ParkBoard) -> ParkBoard {
        var out = b
        let fresh = Date().timeIntervalSince1970 - 25 * 60
        let byId = Dictionary((soon[b.id]?.rides ?? []).filter { $0.asOf >= fresh }.map { ($0.id, $0) },
                              uniquingKeysWith: { a, _ in a })
        let extra = busyExtra(park: b.id)
        guard !byId.isEmpty || extra != nil else { return b }
        for i in out.rides.indices {
            let r = out.rides[i]
            guard r.status == .operating, let w = r.wait else { continue }
            var shown = Double(w)
            if let m = byId[r.id] {
                shown = m.wait(inMinutes: Double(Self.projectAhead))
                out.rides[i].projectedIn = Self.projectAhead
            }
            if let extra, w > 0 {
                // Never more than 30 minutes or double the wait.
                let add = min(extra, 30, max(shown, Double(w)))
                if add >= 2.5 {
                    shown += add
                    out.rides[i].busyExtra = Int((add / 5).rounded()) * 5
                }
            }
            // Posted waits come in fives; so do these. A posted wait over 0 never shows 0.
            var p = Int((shown / 5).rounded()) * 5
            if w > 0 { p = max(5, p) }
            out.rides[i].posted = w
            out.rides[i].wait = p
        }
        return out
    }

    /// Minutes to add to the waits in a park because it's busier around you than usual, or nil: only in the
    /// park you're in, with a band count from the last 3 minutes and a correction the server has learned.
    func busyExtra(park: String) -> Double? {
        #if os(iOS)
        guard let c = busy, c.ready, let typical = c.typicalBands, countBands, inParkForAlerts == park,
              let n = bands.count, let at = bands.countedAt, Date().timeIntervalSince(at) < 3 * 60 else { return nil }
        let extra = c.perBand * (Double(n) - typical)
        return extra > 0 ? extra : nil
        #else
        return nil
        #endif
    }

    /// What to ride next in a park from where you are: the ride with the least time to walk there and wait,
    /// counting a line that's shorter than usual then as time saved. Starred rides first when any are open.
    /// Leaves out `after` and anything ridden in the last 90 minutes, and rides that often stop around now.
    func nextRides(park: String, after: String?) -> [NextRidePick] {
        guard let b = parks.posted.first(where: { $0.id == park }) else { return [] }
        let fresh = Date().timeIntervalSince1970 - 25 * 60
        let model = Dictionary((soon[park]?.rides ?? []).filter { $0.asOf >= fresh }.map { ($0.id, $0) },
                               uniquingKeysWith: { a, _ in a })
        let recent = Set(rideLog.filter { Date().timeIntervalSince($0.at) < 90 * 60 }.map(\.rideId))
        var open = b.rides.filter { $0.status == .operating && $0.wait != nil && $0.id != after && !recent.contains($0.id) }
        if open.contains(where: { isFavorite($0.id) }) { open = open.filter { isFavorite($0.id) } }
        var out: [NextRidePick] = []
        for r in open {
            let m = model[r.id]
            if m?.stopLikely == true { continue }
            let walk = walkMinutes(to: r.id)
            let at = walk ?? 0
            let arrive = m?.wait(inMinutes: at) ?? Double(r.wait ?? 0)
            let usual = m?.usual(inMinutes: at) ?? usualNow(r.id, board: b)
            let saved = max(0, (usual ?? arrive) - arrive)
            out.append(NextRidePick(id: r.id, name: r.name, walk: walk, arrive: arrive, usual: usual,
                                    projected: m != nil, score: at + arrive - saved))
        }
        return out.sorted { $0.score < $1.score }
    }

    #if os(iOS)
    /// Tells you what to ride next when you got off a ride in the park you're in.
    func suggestNext(after ride: RideWait, marked: Bool) {
        guard let park = inParkForAlerts, parks.posted.first(where: { $0.id == park })?.rides.contains(where: { $0.id == ride.id }) == true
        else { return }
        guard Date().timeIntervalSince(lastNextAlert) > 3 * 60 else { return }
        lastNextAlert = Date()
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "next-ride") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        Task {
            // The newest projections first, so the pick uses where the lines are heading.
            if homeServer.isSetUp, let s = try? await homeServer.soon(park: park) { storeSoon(s, park: park) }
            let picks = nextRides(park: park, after: ride.id)
            var lines: [String] = []
            if marked { lines.append("Marked \(ride.name) as ridden.") }
            if let first = picks.first {
                lines.append(first.line)
                if let second = picks.dropFirst().first { lines.append("Or \(second.name), \(second.shortLine).") }
                alerts.sendNext(title: "Next: \(first.name)", body: lines.joined(separator: " "))
            } else if marked {
                alerts.sendNext(title: "Rode \(ride.name)", body: lines.joined(separator: " "))
            }
            if task != .invalid { UIApplication.shared.endBackgroundTask(task); task = .invalid }
        }
    }

    /// Watches where the phone stays: beside one ride long enough to have been in its line and on it, then
    /// walking away, marks it ridden. Stay counts within 70 m of the ride's place; leaving is past 120 m.
    func trackRide(_ p: GeoPoint) {
        guard followLocation, let park = insideParkId else { rideStay = nil; return }
        // Loose GPS (indoors, under cover) says nothing either way; beacon fixes count.
        let beacon = location.beaconAt.map { Date().timeIntervalSince($0) < 15 } ?? false
        guard beacon || (location.gpsAccuracy ?? 999) <= 40 else { return }
        let now = Date()
        if let s = rideStay, let place = parks.places[s.rideId] {
            let d = place.distance(to: p)
            if d <= 120 {
                rideStay?.last = now
                return
            }
            rideStay = nil
            let stayed = now.timeIntervalSince(s.since) / 60
            let gap = now.timeIntervalSince(s.last) / 60
            if s.park == park, gap <= 30, stayed >= s.needMinutes,
               let r = parks.posted.first(where: { $0.id == park })?.rides.first(where: { $0.id == s.rideId }) {
                logRideSeen(r, stay: s)
            }
        }
        guard rideStay == nil, let b = parks.posted.first(where: { $0.id == park }) else { return }
        var best: (ride: RideWait, d: Double)?
        for r in b.rides where r.status == .operating {
            guard let place = parks.places[r.id] else { continue }
            let d = place.distance(to: p)
            if d <= 70, best == nil || d < best!.d { best = (r, d) }
        }
        guard let best else { return }
        // Long enough for the ride and at least half its posted line, so walking past or leaving a long
        // line early doesn't count.
        let need = max(8, Double(best.ride.wait ?? 0) / 2)
        let shown = parks.boards.first { $0.id == park }?.rides.first { $0.id == best.ride.id }
        let bandsNow = countBands && bands.countedAt.map { now.timeIntervalSince($0) < 3 * 60 } == true ? bands.count : nil
        rideStay = RideStay(rideId: best.ride.id, park: park, since: now, last: now, needMinutes: need,
                            postedThen: best.ride.wait,
                            // The projection alone, without any busy extra, so the server learns the extra fresh.
                            projectedThen: shown?.projectedIn != nil ? shown.flatMap { r in r.wait.map { $0 - (r.busyExtra ?? 0) } } : nil,
                            bandsThen: bandsNow)
    }
    #endif
}

/// The ride the phone is staying beside.
struct RideStay {
    let rideId: String
    let park: String
    let since: Date
    var last: Date
    /// Minutes the stay has to last to count as a ride.
    let needMinutes: Double
    /// Kept with the ride once it's marked, to learn later how long lines really run against these.
    let postedThen: Int?
    let projectedThen: Int?
    let bandsThen: Int?
}

/// One ride to do next, with the time to walk there and the wait expected then.
struct NextRidePick: Identifiable {
    let id: String
    let name: String
    let walk: Double?
    let arrive: Double
    let usual: Double?
    /// True when `arrive` comes from the ride model (otherwise it's the posted wait).
    let projected: Bool
    let score: Double

    private func five(_ v: Double) -> Int { max(5, Int((v / 5).rounded()) * 5) }

    var line: String {
        var s = "About \(five(arrive)) min wait when you get there"
        if let w = walk { s += ", \(max(1, Int(w.rounded()))) min walk" }
        s += "."
        if let u = usual, u - arrive >= 10 { s += " Usual \(five(u))." }
        return s
    }

    var shortLine: String {
        var s = "about \(five(arrive)) min"
        if let w = walk { s += ", \(max(1, Int(w.rounded()))) min walk" }
        return s
    }
}
