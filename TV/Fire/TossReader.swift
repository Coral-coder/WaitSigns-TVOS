import Foundation
import GameController
import QuartzCore

/// What a hand can do to the fire: throw a log on, harder or softer (0...1); poke the logs along, to the left (-1) or the
/// right (1); settle them.
enum Move: Equatable { case toss(Double), poke(Double), settle }

/// Tells a flick from everything else a thumb does on the remote's touch surface. Fed with where the thumb is; says
/// what it did: up throws a log, sideways pokes, down settles. Kept apart from the remote itself so it can be checked
/// on its own.
struct FlickSense {
    private var trail: [(t: Double, x: Double, y: Double)] = []
    private var thrown = false
    private var lastThrow = -9.0
    /// Pulled down, and waiting to see that it isn't only winding up to flick a log.
    private var pulled: Double?

    /// The thumb is at (`x`, `y`), -1...1 each way with up positive; (0, 0) exactly means it is off the surface.
    mutating func touch(_ x: Double, _ y: Double, at t: Double) -> Move? {
        if x == 0, y == 0 {
            trail.removeAll()
            defer { thrown = false; pulled = nil }
            return pulled == nil ? nil : settled(t)
        }
        trail.append((t, x, y))
        trail.removeAll { t - $0.t > 0.16 }
        guard !thrown, t - lastThrow > 0.45, let first = trail.min(by: { $0.y < $1.y }) else { return nil }
        // A flick goes a good way up the surface, fast, and mostly straight. A brush, a rest of the thumb or a slow
        // swipe does not.
        let up = y - first.y, across = abs(x - first.x), speed = up / max(0.008, t - first.t)
        if up > 0.55, speed > 5.5, across < up * 0.75 {
            thrown = true
            lastThrow = t
            pulled = nil
            return .toss(min(1, max(0, (speed - 5.5) / 14)))
        }
        if let pulled { return t - pulled > 0.15 ? settled(t) : nil }
        // The same sideways, and down, and straighter: a flick up goes round the thumb a little.
        for way in [-1.0, 1.0] {
            let from = trail.min(by: { $0.x * way < $1.x * way })!, far = (x - from.x) * way
            if far > 0.60, far / max(0.008, t - from.t) > 5.5, abs(y - from.y) < far * 0.5 {
                thrown = true
                lastThrow = t
                return .poke(way)
            }
        }
        let top = trail.max(by: { $0.y < $1.y })!, down = top.y - y
        if down > 0.60, down / max(0.008, t - top.t) > 5.5, abs(x - top.x) < down * 0.5 { pulled = t }
        return nil
    }

    private mutating func settled(_ t: Double) -> Move {
        pulled = nil
        thrown = true
        lastThrow = t
        return .settle
    }
}

/// The same for a swing of the whole remote, on the remotes that can feel it.
struct SwingSense {
    private var rising = 0.0
    private var lastTime: Double?
    private var lastThrow = -9.0

    /// `up` is how hard the remote is being pushed upward just now, in g, with gravity taken off.
    mutating func move(_ up: Double, at t: Double) -> Double? {
        let dt = min(0.05, max(0, t - (lastTime ?? t)))
        lastTime = t
        guard up > 0.55 else {
            let speed = rising
            rising = 0
            // Thrown as the swing stops, like letting go. Picking the remote up or putting it down is much gentler.
            guard speed > 1.5, t - lastThrow > 0.8 else { return nil }
            lastThrow = t
            return min(1, (speed - 1.5) / 2.5)
        }
        rising += up * 9.8 * dt
        return nil
    }
}

/// Listens to the remote for logs being thrown, poked and settled, while the yule log is up. Which way it can be done follows from what
/// the remote in use says it has: a touch surface, a ring of buttons, or movement.
@MainActor
final class TossReader {
    private var flick = FlickSense()
    private var swing = SwingSense()
    private var watchers: [NSObjectProtocol] = []
    private var made: ((Move) -> Void)?
    private var last = -9.0

    /// One movement of the hand is one thing done, however many ways the remote told of it.
    private func one(_ move: Move) {
        let now = CACurrentMediaTime()
        guard now - last > 0.45 else { return }
        last = now
        made?(move)
    }

    func start(_ made: @escaping (Move) -> Void) {
        stop()
        self.made = made
        for c in GCController.controllers() { listen(to: c) }
        watchers.append(NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            guard let c = n.object as? GCController else { return }
            MainActor.assumeIsolated { self?.listen(to: c) }
        })
    }

    func stop() {
        made = nil
        for w in watchers { NotificationCenter.default.removeObserver(w) }
        watchers = []
        for c in GCController.controllers() {
            c.microGamepad?.dpad.valueChangedHandler = nil
            c.physicalInputProfile.dpads[GCInputDirectionalCardinalDpad]?.up.pressedChangedHandler = nil
            if let m = c.motion {
                m.valueChangedHandler = nil
                if m.sensorsRequireManualActivation { m.sensorsActive = false }
            }
        }
    }

    private func listen(to c: GCController) {
        guard made != nil else { return }
        c.handlerQueue = .main
        if let pad = c.microGamepad, c.extendedGamepad == nil {
            // Where the thumb is, not how far it has moved since it came down.
            pad.reportsAbsoluteDpadValues = true
            pad.dpad.valueChangedHandler = { [weak self] _, x, y in
                MainActor.assumeIsolated {
                    guard let self, let move = self.flick.touch(Double(x), Double(y), at: CACurrentMediaTime()) else { return }
                    self.one(move)
                }
            }
        }
        // The ring's upper edge, for a remote with its touch surface switched off.
        c.physicalInputProfile.dpads[GCInputDirectionalCardinalDpad]?.up.pressedChangedHandler = { [weak self] _, _, down in
            MainActor.assumeIsolated { if down { self?.one(.toss(0.35 + 0.45 * Double.random(in: 0...1))) } }
        }
        if let m = c.motion, c.extendedGamepad == nil {
            if m.sensorsRequireManualActivation { m.sensorsActive = true }
            m.valueChangedHandler = { [weak self] m in
                let g = m.gravity, a = m.userAcceleration
                let size = max(0.001, (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot())
                let up = -(a.x * g.x + a.y * g.y + a.z * g.z) / size
                MainActor.assumeIsolated {
                    guard let self, let power = self.swing.move(up, at: CACurrentMediaTime()) else { return }
                    self.one(.toss(power))
                }
            }
        }
    }
}
