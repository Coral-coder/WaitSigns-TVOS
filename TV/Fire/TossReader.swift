import Foundation
import GameController
import QuartzCore

/// Tells a flick from everything else a thumb does on the remote's touch surface. Fed with where the thumb is; says
/// when a log has been thrown and how hard. Kept apart from the remote itself so it can be checked on its own.
struct FlickSense {
    private var trail: [(t: Double, x: Double, y: Double)] = []
    private var thrown = false
    private var lastThrow = -9.0

    /// The thumb is at (`x`, `y`), -1...1 each way with up positive; (0, 0) exactly means it is off the surface.
    /// Returns how hard (0...1) at the moment of a throw.
    mutating func touch(_ x: Double, _ y: Double, at t: Double) -> Double? {
        if x == 0, y == 0 {
            trail.removeAll()
            thrown = false
            return nil
        }
        trail.append((t, x, y))
        trail.removeAll { t - $0.t > 0.16 }
        guard !thrown, t - lastThrow > 0.45, let first = trail.min(by: { $0.y < $1.y }), first.t < t else { return nil }
        // A flick goes a good way up the surface, fast, and mostly straight. A brush, a rest of the thumb or a slow
        // swipe does not.
        let up = y - first.y, across = abs(x - first.x), speed = up / max(0.008, t - first.t)
        guard up > 0.55, speed > 5.5, across < up * 0.75 else { return nil }
        thrown = true
        lastThrow = t
        return min(1, max(0, (speed - 5.5) / 14))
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

/// Listens to the remote for logs being thrown, while the yule log is up. Which way it can be done follows from what
/// the remote in use says it has: a touch surface, a ring of buttons, or movement.
@MainActor
final class TossReader {
    private var flick = FlickSense()
    private var swing = SwingSense()
    private var watchers: [NSObjectProtocol] = []
    private var toss: ((Double) -> Void)?
    private var last = -9.0

    /// One movement of the hand is one log, however many ways the remote told of it.
    private func throwOne(_ power: Double) {
        let now = CACurrentMediaTime()
        guard now - last > 0.45 else { return }
        last = now
        toss?(power)
    }

    func start(_ toss: @escaping (Double) -> Void) {
        stop()
        self.toss = toss
        for c in GCController.controllers() { listen(to: c) }
        watchers.append(NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] n in
            guard let c = n.object as? GCController else { return }
            MainActor.assumeIsolated { self?.listen(to: c) }
        })
    }

    func stop() {
        toss = nil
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
        guard toss != nil else { return }
        c.handlerQueue = .main
        if let pad = c.microGamepad, c.extendedGamepad == nil {
            // Where the thumb is, not how far it has moved since it came down.
            pad.reportsAbsoluteDpadValues = true
            pad.dpad.valueChangedHandler = { [weak self] _, x, y in
                MainActor.assumeIsolated {
                    guard let self, let power = self.flick.touch(Double(x), Double(y), at: CACurrentMediaTime()) else { return }
                    self.throwOne(power)
                }
            }
        }
        // The ring's upper edge, for a remote with its touch surface switched off.
        c.physicalInputProfile.dpads[GCInputDirectionalCardinalDpad]?.up.pressedChangedHandler = { [weak self] _, _, down in
            MainActor.assumeIsolated { if down { self?.throwOne(0.35 + 0.45 * Double.random(in: 0...1)) } }
        }
        if let m = c.motion, c.extendedGamepad == nil {
            if m.sensorsRequireManualActivation { m.sensorsActive = true }
            m.valueChangedHandler = { [weak self] m in
                let g = m.gravity, a = m.userAcceleration
                let size = max(0.001, (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot())
                let up = -(a.x * g.x + a.y * g.y + a.z * g.z) / size
                MainActor.assumeIsolated {
                    guard let self, let power = self.swing.move(up, at: CACurrentMediaTime()) else { return }
                    self.throwOne(power)
                }
            }
        }
    }
}
