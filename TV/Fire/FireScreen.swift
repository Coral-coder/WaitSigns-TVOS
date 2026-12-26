import AVFoundation
import ImageIO
import Metal
import QuartzCore
import SwiftUI
import UIKit

/// What can be done to the fire: a log thrown on, harder or softer (0...1); the logs poked along, to the left (-1) or the right (1);
/// the embers stoked; the ash swept off them.
enum Move: Equatable { case toss(Double), poke, stoke, sweep }

/// The fire that is burning. It outlives the screen it is on, so leaving and coming back finds it as it was.
final class Hearth: @unchecked Sendable {
    static let shared = Hearth()
    private let lock = NSLock()
    private var kept: FireShow?
    /// How a fire looked when it was left.
    private var last: (of: UInt64, picture: CGImage)?

    /// The fire as it was left; `fresh` asks for a lit log if that one has burnt out.
    func take(fresh: Bool) -> FireShow {
        lock.withLock {
            if let kept, !(fresh && kept.pile.isOut) { return kept }
            let new = FireShow(seed: UInt64(Date().timeIntervalSince1970 * 1000))
            kept = new
            return new
        }
    }
    func keep(_ show: FireShow) { lock.withLock { kept = show } }
    func restart() { lock.withLock { kept = nil } }
    func leave(_ show: FireShow, _ picture: CGImage?) { lock.withLock { last = picture.map { (show.born, $0) } } }
    func picture(of show: FireShow) -> CGImage? { lock.withLock { last?.of == show.born ? last?.picture : nil } }
}

/// All that it takes to draw the fire, got ready before the yule log is asked for and kept while the app is up, so that it
/// is there the moment it is opened. Only one screen has it at a time.
final class FireStove: @unchecked Sendable {
    static let shared = FireStove()
    struct Ready { let fire: FireRenderer; var level: Int }

    private let turn = NSCondition()
    private var ready: Ready?
    /// `up`: this app is the one in front.
    private var making = false, up = false, out = 0, wanted = 0
    static let detail = "yule.detail.3", trying = "yule.trying.3"

    /// Gets it all ready in the background.
    func warm(widest: Int) {
        turn.withLock {
            up = true
            guard ready == nil, !making, out == 0 else { return }
            making = true
            let t = Thread { [self] in
                let made = autoreleasepool { () -> Ready? in
                    do { return try make(widest, ahead: true) } catch { FireTrace.shared.wrong("getting ready ahead", error); return nil }
                }
                turn.withLock {
                    making = false
                    if up { ready = made }
                    turn.broadcast()
                }
            }
            t.name = "yule-log-warm"
            t.qualityOfService = .userInitiated
            t.stackSize = 1 << 20
            t.start()
        }
    }

    /// What is ready, or being made ready; made here and now if there is neither.
    func take(widest: Int) throws -> Ready {
        let had = turn.withLock { () -> Ready? in
            // The screen that has just been left may still be handing it back.
            let until = Date(timeIntervalSinceNow: 0.7)
            wanted += 1
            defer { wanted -= 1 }
            while making || (ready == nil && out > 0) { if making { turn.wait() } else if !turn.wait(until: until) { break } }
            out += 1
            defer { ready = nil }
            return ready
        }
        if let had { return had }
        do { return try make(widest, ahead: false) } catch { turn.withLock { out -= 1; turn.broadcast() }; throw error }
    }

    /// Handed back by the screen that had it; nothing if it is of no more use.
    func give(_ back: Ready?) {
        turn.withLock {
            out -= 1
            if let back, back.fire.isWell, ready == nil, up { ready = back }
            turn.broadcast()
        }
    }

    /// Lets go of it: another app is in front (`away`), or memory is short.
    func drop(away: Bool) {
        turn.withLock { ready = nil; if away { up = false } }
        // The app being left, or closed, is not the same as brought down.
        if away { UserDefaults.standard.removeObject(forKey: Self.trying) }
    }

    private static func picture(_ name: String) throws -> CGImage {
        guard let url = Bundle.main.url(forResource: name, withExtension: "jpg"), let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { throw FireRenderer.Unfit.graphics(name) }
        return i
    }

    private func make(_ widest: Int, ahead: Bool) throws -> Ready {
        guard let device = MTLCreateSystemDefaultDevice(), let words = Bundle.main.url(forResource: "fire-shaders", withExtension: "json") else { throw FireRenderer.Unfit.graphics("none") }
        // Should the graphics bring the whole app down, twice running, they aren't got ready ahead any more, or the app could never be
        // opened again. Asked for, they are always tried.
        let tries = UserDefaults.standard.integer(forKey: Self.trying)
        guard !ahead || tries < 2 else { throw FireRenderer.Unfit.graphics("tried") }
        UserDefaults.standard.set(tries + 1, forKey: Self.trying)
        let level = min(FireDetail.all.count - 1, max(0, UserDefaults.standard.object(forKey: Self.detail) as? Int ?? (device.supportsFamily(.apple5) ? 2 : 4)))
        let fire = try FireRenderer(device: device, shaders: words, compiled: Bundle.main.url(forResource: "fire", withExtension: "metallib"),
                                    widest: widest, start: FireDetail.all[level], picture: Self.picture)
        // Lets it catch before it is first seen.
        let show = Hearth.shared.take(fresh: false)
        let hurry = { [self] in turn.withLock { wanted > 0 } }
        try fire.kindle(show, frames: 24, hurry: hurry)
        fire.ready(show, hurry: hurry)
        UserDefaults.standard.removeObject(forKey: Self.trying)
        return Ready(fire: fire, level: level)
    }
}

/// Watches whether the Apple TV keeps up, over hours if need be: one that gets warm and slows down is given a lighter
/// picture rather than a jerky one. It only ever goes down, so it can't swing back and forth.
struct Pace {
    private var late = 0, count = 0
    mutating func isBehind(gpu: Double, gap: Double, want: Double) -> Bool {
        count += 1
        if gap > want * 1.45 || gpu > want * 0.92 { late += 1 }
        guard count >= 240 else { return false }
        defer { late = 0; count = 0 }
        return late > count / 5
    }
}

/// Draws the fire on its own thread and makes its sound. The fire only burns while it is watched.
private final class FireWorker: NSObject, @unchecked Sendable {
    private let layer: CAMetalLayer
    private let fresh: Bool
    private let native: Int
    private let onLit: @Sendable () -> Void
    private let onUnfit: @Sendable () -> Void
    private let lock = NSLock()
    private var going = true, watched = false, half = false, brand = false, held = true, through = false, moves: [Move] = []
    private var loop: CFRunLoop?

    // Only touched on the worker's thread.
    private var fire: FireRenderer!
    private var show: FireShow!
    private let sound = FireSound()
    private var link: CADisplayLink?
    private var pace = Pace()
    private var level = 0
    private var before = 0.0, since = 0.0
    private var lit = false, sounding = false, drawn = 0
    private let room = DispatchSemaphore(value: 2)
    private let cost = Shared()

    /// The graphics chip's time for the newest frame, handed back from its own thread.
    private final class Shared: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0.0
        var gpu: Double {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    init(layer: CAMetalLayer, fresh: Bool, native: Int, onLit: @escaping @Sendable () -> Void, onUnfit: @escaping @Sendable () -> Void) {
        self.layer = layer
        self.fresh = fresh
        self.native = native
        self.onLit = onLit
        self.onUnfit = onUnfit
        super.init()
        let t = Thread { [self] in work() }
        t.name = "yule-log"
        t.qualityOfService = .userInteractive
        t.stackSize = 1 << 20
        t.start()
    }

    func set(watched: Bool, half: Bool, brand: Bool) {
        lock.withLock { self.watched = watched; self.half = half; self.brand = brand }
        // From the first moment, for the thud of the log.
        watched ? sound.start() : sound.stop()
        wake()
    }

    /// The flames of a new fire may come.
    func light() { lock.withLock { held = false } }
    /// The log lands in `ahead` seconds.
    func thud(in ahead: Double) { sound.play(Cue(noise: .land, strength: 0.8, side: 0, wait: 0), at: CACurrentMediaTime() + ahead) }

    /// The middle of the remote is held down: the oldest log burns through, for as long as it is.
    func burnThrough(_ on: Bool) { lock.withLock { through = on && watched } }

    func make(_ move: Move) { lock.withLock { if watched, moves.count < 3 { moves.append(move) } } }

    func finish() {
        lock.withLock { going = false }
        // Silent from this moment, whatever the thread that draws is in the middle of.
        sound.stop(forGood: true)
        // Left early is not the same as brought down.
        UserDefaults.standard.removeObject(forKey: FireStove.trying)
        wake()
    }

    private func wake() {
        guard let loop = lock.withLock({ loop }) else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) { [weak self] in
            self?.look()
            // A block alone doesn't make the loop come round, and the thread would wait there for ever.
            if self?.isGoing != true { CFRunLoopStop(CFRunLoopGetCurrent()) }
        }
        CFRunLoopWakeUp(loop)
    }

    private var isGoing: Bool { lock.withLock { going } }

    private func work() {
        lock.withLock { loop = CFRunLoopGetCurrent() }
        do {
            let ready = try FireStove.shared.take(widest: native)
            fire = ready.fire
            level = ready.level
            layer.device = fire.device
            show = Hearth.shared.take(fresh: fresh)
            guard isGoing else { return FireStove.shared.give(ready) }
            // Left before it had caught, it starts over.
            if show.isUnlit { fire.lay() }
            UserDefaults.standard.set(UserDefaults.standard.integer(forKey: FireStove.trying) + 1, forKey: FireStove.trying)
            if UserDefaults.standard.object(forKey: FireStove.detail) == nil {
                // Up while there is time to spare, down while there isn't.
                let w = FireDetail.all, last = w.count - 1
                var time = try FireTrace.shared.doing("trying its speed") { try fire.measure(show) }, best = level
                while best > 0, time * w[best - 1].weight / w[best].weight < 0.62 / w[best - 1].fps { time *= w[best - 1].weight / w[best].weight; best -= 1 }
                while best < last, time > 0.72 / w[best].fps { time *= w[best + 1].weight / w[best].weight; best += 1 }
                if best != level {
                    level = best
                    try fire.use(FireDetail.all[level])
                }
                UserDefaults.standard.set(level, forKey: FireStove.detail)
            }
            let s = fire.size(of: fire.detail)
            layer.drawableSize = CGSize(width: s.x, height: s.y)
        } catch {
            FireTrace.shared.wrong("the fire", error)
            if fire != nil { FireStove.shared.give(nil) }
            lock.withLock { loop = nil }
            if isGoing { onUnfit() }
            return
        }
        // Something has to be on the run loop for it to wait.
        let port = Port()
        RunLoop.current.add(port, forMode: .default)
        look()
        while isGoing { RunLoop.current.run(mode: .default, before: .distantFuture) }
        link?.invalidate()
        Hearth.shared.keep(show)
        // Shown the next time, should the fire have to be made ready again. One that has yet to catch starts over.
        if lit, !show.isUnlit { Hearth.shared.leave(show, fire.picture(show)) }
        FireStove.shared.give(FireStove.Ready(fire: fire, level: level))
    }

    /// Starts or stops the clock, by whether anyone is watching.
    private func look() {
        let (go, on) = lock.withLock { (going, watched) }
        guard go, fire != nil else { link?.invalidate(); link = nil; return }
        if on, link == nil {
            before = 0
            let l = CADisplayLink(target: self, selector: #selector(tick))
            let f = Float(FireDetail.all[level].fps)
            l.preferredFrameRateRange = CAFrameRateRange(minimum: f, maximum: f, preferred: f)
            l.add(to: .current, forMode: .default)
            link = l
        } else if !on, link != nil {
            link?.invalidate()
            link = nil
            Hearth.shared.keep(show)
            if sounding { sounding = false; sound.stop() }
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        // It is ready, and under what comes before it: the graphics chip is left to that until its flames may come.
        let (go, wait) = lock.withLock { (going, held) }
        guard go, !(lit && wait) else { return }
        let want = 1 / FireDetail.all[level].fps
        // The last two frames are still being drawn: let this beat go by, and take a longer step next time.
        guard room.wait(timeout: .now()) == .success else { return }
        var handed = false
        defer { if !handed { room.signal() } }
        let at = link.targetTimestamp
        if before != 0, at - before < want * 0.75 { return }
        let dt = before == 0 ? want : min(0.10, at - before)
        fire.mend(at)
        if !fire.isBusy, pace.isBehind(gpu: cost.gpu, gap: dt, want: want), level < FireDetail.all.count - 1 {
            level += 1
            try? fire.use(FireDetail.all[level])
            let s = fire.size(of: fire.detail)
            layer.drawableSize = CGSize(width: s.x, height: s.y)
            let f = Float(FireDetail.all[level].fps)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: f, maximum: f, preferred: f)
        }
        // Should what draws the logs never come, the fire still burns on the picture it has.
        let able = (try? fire.canMove()) ?? false
        let (slow, marked, burning, waiting, asked) = lock.withLock { () -> (Bool, Bool, Bool, Bool, [Move]) in
            // A log thrown in the first moment waits until it can be drawn, and hurries a new fire along.
            fire.held = held
            let any = through || !moves.isEmpty
            if any { fire.hasten() }
            guard able, !fire.isRising else { return (half, brand, false, any && !able, []) }
            defer { moves.removeAll() }
            return (half, brand, through, false, moves)
        }
        watch(at, want, waiting)
        guard let drawable = layer.nextDrawable(), let cmd = fire.queue.makeCommandBuffer() else { return }
        before = at
        // The slow drift sets out from where the film and the picture of the fire stand.
        if since == 0 { since = at }
        if !sounding { sounding = true; sound.start() }

        let speed = slow ? 0.5 : 1.0
        // What is drawn now is on the screen about a beat after this one.
        let seen = at + link.duration
        show.lead = max(0.25, sound.delay + 0.12)
        for m in asked {
            switch m {
            case .toss(let power): _ = show.toss(power, speed: speed)
            case .poke: show.poke(show.pile.lean > 0 ? -1 : 1)
            case .stoke: show.stoke()
            case .sweep: show.sweep()
            }
        }
        if able { show.burnThrough(burning, dt * speed) }
        if fire.isAlight { show.advance(dt, speed: speed) }
        for c in show.cues { sound.play(c, at: seen + c.wait) }
        show.cues.removeAll()
        sound.roar(fire.strength)

        fire.begin()
        let toll = fire.toll
        fire.job { fire.tend(show, brand: marked, budget: want > 0.02 ? 0.007 : 0.0035, $0) }
        fire.draw(show, dt: dt * speed, wall: at - since, to: drawable.texture, cmd)
        cmd.present(drawable)
        let done = room, clock = cost
        cmd.addCompletedHandler { c in
            clock.gpu = toll(c)
            done.signal()
        }
        handed = true
        cmd.commit()
        drawn += 1
        if drawn == 120 { UserDefaults.standard.removeObject(forKey: FireStove.trying) }
        if !lit { lit = true; onLit() }
    }

    /// Whether the picture keeps up, two seconds at a time; twice running that it doesn't, or a throw that has to wait, is told.
    private var tally = (from: 0.0, frames: 0, gpu: 0.0, bad: 0, lost: 0)
    private func watch(_ at: Double, _ want: Double, _ waiting: Bool) {
        if tally.from == 0 { tally = (at, 0, 0, tally.bad, tally.lost) }
        tally.frames += 1
        tally.gpu += cost.gpu
        let long = at - tally.from
        guard long > 2 else { return }
        let fps = Double(tally.frames) / long, need = 1 / want
        tally.bad = fps < need * 0.7 ? tally.bad + 1 : 0
        let trouble = fire.trouble
        tally.lost = trouble == nil ? 0 : tally.lost + 1
        if waiting {
            FireTrace.shared.lagging("Logs can't be moved yet: \(FireTrace.shared.now ?? "getting ready")")
        } else if tally.lost > 1 {
            FireTrace.shared.lagging("The graphics chip isn't drawing the fire: \(trouble ?? "")")
        } else if tally.bad > 1 {
            FireTrace.shared.lagging(String(format: "Fire is lagging: %.0f of %.0f frames a second, graphics %.0f ms a frame, detail %d of %d", fps, need, tally.gpu / Double(tally.frames) * 1000, level + 1, FireDetail.all.count))
        } else { FireTrace.shared.lagging(nil) }
        tally = (at, 0, 0, tally.bad, tally.lost)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// What is on the screen until the fire itself can be drawn. A new fire is put together before your eyes, one thing at a time,
/// each as soon as it is ready: the bricks fade in, then the rack, then a log falls into it and warms until its first embers
/// glow. That much is two pictures and a short film, which any Apple TV has at once, and the embers stay until the fire itself is
/// ready to burn. A fire that had burnt for a while is the picture of how it was left.
@MainActor
private final class FireCover {
    enum Stage { case making, embers, left }
    let layer = CALayer()
    /// Where it has got to. The fire may take over at any but the first; at `embers` its flames have yet to come.
    private(set) var stage = Stage.making
    private var film: AVPlayer?
    private var work: Task<Void, Never>?
    private var hears: Any?
    /// When, in the film, the log lands, and its embers are there.
    private static let lands = 0.604, embers = 6.5
    /// Since when the embers have been waiting for the fire.
    private(set) var since: Double?

    struct Tell {
        /// Called some seconds, which it is given, before the log lands.
        let thud: @Sendable (Double) -> Void
        /// A stage at which the fire may take over. Says whether it does.
        let ready: () -> Bool
    }

    init?(_ show: FireShow, half: Bool, frame: CGRect, tell: Tell) {
        layer.frame = frame
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer.contentsGravity = .resizeAspectFill
        if show.isUnlit, let n = Pile.openings.firstIndex(of: show.pile.first), let url = Bundle.main.url(forResource: "falls-\(n)", withExtension: "mp4") {
            let bricks = Self.picture("hearth-bricks"), rack = Self.picture("hearth-rack")
            let player = AVPlayer(url: url), speed = half ? 0.5 : 1.0
            player.isMuted = true
            player.actionAtItemEnd = .pause
            player.automaticallyWaitsToMinimizeStalling = false
            film = player
            let ahead = 0.25, thud = tell.thud
            hears = player.addBoundaryTimeObserver(forTimes: [NSValue(time: CMTime(seconds: Self.lands - ahead * speed, preferredTimescale: 600))], queue: .main) { thud(ahead) }
            work = Task { [weak self] in
                await self?.play(n, bricks, rack, player, Float(speed), tell)
            }
        } else if let picture = Hearth.shared.picture(of: show) {
            layer.contents = picture
            stage = .left
        } else { return nil }
    }

    /// A picture from the app, unpacked away from the main thread.
    private static func picture(_ name: String) -> Task<CGImage?, Never> {
        Task.detached(priority: .userInitiated) {
            guard let url = Bundle.main.url(forResource: name, withExtension: "jpg"), let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
    }

    private func play(_ n: Int, _ bricks: Task<CGImage?, Never>, _ rack: Task<CGImage?, Never>, _ player: AVPlayer, _ speed: Float, _ tell: Tell) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        for (image, long) in [(bricks, 1.3), (rack, 1.1)] {
            guard let image = await image.value, !Task.isCancelled else { continue }
            let l = CALayer()
            l.contents = image
            l.contentsGravity = .resizeAspectFill
            add(l, long)
            await wait(long + 0.3)
        }
        let l = AVPlayerLayer(player: player)
        l.videoGravity = .resizeAspectFill
        l.opacity = 0.01
        add(l, nil)
        // The film begins on the empty rack, so it can come in unseen.
        let until = CACurrentMediaTime() + 10
        while !Task.isCancelled, !l.isReadyForDisplay, player.currentItem?.status != .failed, CACurrentMediaTime() < until { await wait(0.02) }
        Self.fade(l, 0, 1, 0.15)
        await wait(0.2)
        guard !Task.isCancelled else { return }
        player.rate = speed
        /// How far the film has got: to the end at once if it can't be played.
        func at() -> Double { player.currentItem?.status == .failed ? 99 : player.currentTime().seconds }
        while !Task.isCancelled, at() < Self.embers { await wait(0.02) }
        guard !Task.isCancelled else { return }
        stage = .embers
        player.pause()
        since = CACurrentMediaTime()
        _ = tell.ready()
    }

    private func add(_ l: CALayer, _ long: Double?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.frame = layer.bounds
        layer.addSublayer(l)
        CATransaction.commit()
        if let long { Self.fade(l, 0, 1, long) }
    }

    private static func fade(_ l: CALayer, _ from: Float, _ to: Float, _ long: Double) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = long
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.opacity = to
        l.add(a, forKey: "fade")
        CATransaction.commit()
    }

    func fit(_ to: CGRect) {
        guard layer.frame != to else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = to
        layer.sublayers?.forEach { $0.frame = layer.bounds }
        CATransaction.commit()
    }

    /// Gives way to the fire itself.
    func fade() {
        Self.fade(layer, 1, 0, 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [self] in close() }
    }

    func close() {
        work?.cancel()
        if let hears { film?.removeTimeObserver(hears) }
        hears = nil
        film?.pause()
        film?.replaceCurrentItem(with: nil)
        film = nil
        layer.removeFromSuperlayer()
    }
}

/// The layer the fire is drawn on.
final class FireUIView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var fresh = false
    var half = false { didSet { tell() } }
    var brand = false { didSet { tell() } }
    /// False while it is out of sight: it is made ready, then waits.
    var watched = true { didSet { if watched != oldValue { tell() } } }
    private var worker: FireWorker?
    private var cover: FireCover?
    private var isLit = false
    private var watchers: [NSObjectProtocol] = []
    private var awake: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        let l = layer as! CAMetalLayer
        l.pixelFormat = .bgra8Unorm
        l.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        l.framebufferOnly = true
        l.isOpaque = true
        l.maximumDrawableCount = 3
        l.contentsGravity = .resizeAspectFill
    }
    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        window == nil ? close() : open()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        cover?.fit(bounds)
    }

    private func open() {
        guard worker == nil, let window else { return }
        let native = window.screen.nativeBounds
        begin(Int(max(native.width, native.height)))
        // Nothing may be drawn while another app is in front; the fire waits where it was.
        watchers = [
            NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.end() }
            },
            NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { guard let self, self.window != nil else { return }; self.fresh = false; self.begin(Int(max(native.width, native.height))) }
            },
        ]
    }

    private func begin(_ native: Int) {
        guard worker == nil else { return }
        FireTrace.shared.gaveUp(false)
        isLit = false
        cover(Hearth.shared.take(fresh: fresh))
        layer.opacity = cover == nil ? 0 : 1
        worker = FireWorker(layer: layer as! CAMetalLayer, fresh: fresh, native: native, onLit: { [weak self] in
            DispatchQueue.main.async {
                self?.isLit = true
                self?.handOver()
            }
        }, onUnfit: { [weak self] in
            DispatchQueue.main.async { self?.stay() }
        })
        tell()
    }

    private func cover(_ show: FireShow) {
        cover = FireCover(show, half: half, frame: bounds.isEmpty ? window?.bounds ?? .zero : bounds, tell: FireCover.Tell(
            thud: { [weak self] ahead in MainActor.assumeIsolated { self?.worker?.thud(in: ahead) } },
            ready: { [weak self] in self?.handOver() ?? false }))
        if let cover { layer.addSublayer(cover.layer) }
    }

    /// The fire takes over once it can be drawn and what comes before it has been shown. Only then may its flames come.
    @discardableResult
    private func handOver() -> Bool {
        guard isLit else { return false }
        guard let old = cover else {
            layer.opacity = 1
            worker?.light()
            return true
        }
        guard old.stage != .making else { return false }
        cover = nil
        worker?.light()
        old.fade()
        return true
    }

    /// The fire can't be drawn on this Apple TV: what is up stays up, and the pop-up says why.
    private func stay() {
        guard worker != nil else { return }
        FireTrace.shared.gaveUp(true)
        guard cover == nil else { return }
        Hearth.shared.restart()
        cover(Hearth.shared.take(fresh: fresh))
        layer.opacity = 1
    }

    /// How long the embers have been waiting for the fire.
    private var waited: Double { cover?.since.map { CACurrentMediaTime() - $0 } ?? 0 }

    private func end() {
        worker?.finish()
        worker = nil
        FireTrace.shared.lagging(nil)
        FireTrace.shared.gaveUp(false)
        cover?.close()
        cover = nil
        tell()
    }

    private func close() {
        for w in watchers { NotificationCenter.default.removeObserver(w) }
        watchers = []
        end()
    }

    private static func stayAwake() {
        UIApplication.shared.isIdleTimerDisabled = false
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private var listening = false
    private func tell() {
        worker?.set(watched: watched, half: half, brand: brand)
        let on = worker != nil && watched
        guard on != listening else { return }
        listening = on
        awake?.invalidate()
        awake = nil
        if on {
            // The Apple TV's screen saver never comes on while the log is up. It is told again and again, as something else
            // may have told it otherwise.
            Self.stayAwake()
            let t = Timer(timeInterval: 20, repeats: true) { _ in MainActor.assumeIsolated { Self.stayAwake() } }
            RunLoop.main.add(t, forMode: .common)
            awake = t
        }
        if on { FireHand.shared.to = self } else if FireHand.shared.to === self { FireHand.shared.to = nil }
    }

    func make(_ move: Move) { worker?.make(move) }
    func burnThrough(_ on: Bool) { worker?.burnThrough(on) }
    /// What to say if getting the fire up takes longer than it should.
    var lag: String? {
        if waited > 2.5 { return "The live fire is still loading, \(Int(waited)) s: \(FireTrace.shared.now ?? "waiting for the graphics chip")" }
        return FireTrace.shared.lag
    }
}

/// Passes what the remote says on to the fire that is being watched.
@MainActor
final class FireHand {
    static let shared = FireHand()
    fileprivate(set) weak var to: FireUIView?
    private var last = -9.0

    /// The remote's ring, or a swipe the same way: up throws a log on, left pokes the logs, right stokes the embers, down sweeps the
    /// ash off. A long swipe says the same thing several times over, and counts once.
    func move(_ way: MoveCommandDirection) {
        let now = CACurrentMediaTime(), again = now - last < 0.30
        last = now
        guard !again else { return }
        switch way {
        case .up: to?.make(.toss(0.35 + 0.45 * Double.random(in: 0...1)))
        case .left: to?.make(.poke)
        case .right: to?.make(.stoke)
        case .down: to?.make(.sweep)
        @unknown default: break
        }
    }
}

private struct FireLayer: UIViewRepresentable {
    let fresh: Bool
    let watched: Bool
    let half: Bool
    let brand: Bool

    func makeUIView(context: Context) -> FireUIView {
        let v = FireUIView()
        v.fresh = fresh
        v.watched = watched
        v.half = half
        v.brand = brand
        return v
    }

    func updateUIView(_ v: FireUIView, context: Context) {
        if v.half != half { v.half = half }
        if v.brand != brand { v.brand = brand }
        v.watched = watched
    }
}

/// The yule log, full screen: real logs, a simulated fire and its crackle. `fresh` is for its own screen: it lights a log if the last
/// fire has burnt out.
struct HearthView: View {
    var fresh = false
    /// False while it is only being made ready for its turn.
    var watched = true
    @AppStorage(YuleChoice.half) private var half = false
    @AppStorage(YuleChoice.brand) private var brand = false

    var body: some View {
        ZStack {
            Color.black
            FireLayer(fresh: fresh, watched: watched, half: half, brand: brand)
        }
        .ignoresSafeArea()
    }
}

/// The yule log's own switches, kept between launches. Both start off.
enum YuleChoice {
    static let half = "yule.halfSpeed"
    static let brand = "yule.brand"
    /// What the remote does while the log is up, for the menu.
    static let controls: [(symbol: String, does: String)] = [
        ("arrow.up", "Throw on a log"), ("arrow.left", "Poke the logs"), ("arrow.right", "Stoke the embers"), ("arrow.down", "Sweep the ash"),
        ("hand.tap.fill", "Hold the center to burn through a log"),
    ]
}

/// The yule log opened from the menu: any day of the year, up until it is left.
struct YuleLogScreen: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool
    @State private var leaving = false
    @State private var lag: String?
    @State private var failed = false
    @State private var told = false

    var body: some View {
        // Quiet as soon as it is left, not once it has faded away.
        ZStack(alignment: .top) {
            HearthView(fresh: true, watched: !leaving && model.route == .yuleLog)
            // Held, the middle of the remote burns a log through.
            Button {} label: { Color.black.opacity(0.001) }
                .buttonStyle(HoldStyle { FireHand.shared.to?.burnThrough($0) })
                .focusEffectDisabled()
                .focused($focused)
                .onAppear { focused = true }
                .onMoveCommand { FireHand.shared.move($0) }
                .ignoresSafeArea()
            if let lag {
                Text(lag)
                    .font(.system(size: 24, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 30).padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
                    .background(.black.opacity(0.65))
                    .ignoresSafeArea()
            }
        }
        .onExitCommand { leaving = true; model.route = .menu }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                let now = leaving || FireTrace.shared.isDead ? nil : FireHand.shared.to?.lag
                if now != lag { lag = now }
                if FireTrace.shared.isDead, !failed, !leaving, !told { told = true; failed = true }
            }
        }
        .alert("The live fire couldn't load", isPresented: $failed) {
            Button("OK") { focused = true }
        } message: { Text(FireTrace.shared.report) }
    }
}

/// A button that shows nothing, and tells for how long it is held down.
private struct HoldStyle: ButtonStyle {
    let held: (Bool) -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: configuration.isPressed) { _, down in held(down) }
    }
}
