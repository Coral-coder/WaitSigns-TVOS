import AVFoundation
import ImageIO
import Metal
import QuartzCore
import SwiftUI
import UIKit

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
    static let detail = "yule.detail.2", trying = "yule.trying.2"

    /// Gets it all ready in the background.
    func warm(widest: Int) {
        turn.withLock {
            up = true
            guard ready == nil, !making, out == 0 else { return }
            making = true
            let t = Thread { [self] in
                let made = autoreleasepool { () -> Ready? in
                    do { return try make(widest) } catch { NSLog("Yule log: not ready ahead: %@", "\(error)"); return nil }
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
        do { return try make(widest) } catch { turn.withLock { out -= 1; turn.broadcast() }; throw error }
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

    private func make(_ widest: Int) throws -> Ready {
        guard let device = MTLCreateSystemDefaultDevice(), let words = Bundle.main.url(forResource: "fire-shaders", withExtension: "json") else { throw FireRenderer.Unfit.graphics("none") }
        // Should the graphics bring the whole app down, twice running, they aren't tried again.
        let tries = UserDefaults.standard.integer(forKey: Self.trying)
        guard tries < 2 else { throw FireRenderer.Unfit.graphics("tried") }
        UserDefaults.standard.set(tries + 1, forKey: Self.trying)
        let level = min(FireDetail.all.count - 1, max(0, UserDefaults.standard.object(forKey: Self.detail) as? Int ?? 2))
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
    private var going = true, watched = false, half = false, brand = false, held = true, caught = false, moves: [Move] = []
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

    /// The flames of a new fire may come; `caught` if they have been seen to already, on film.
    func light(caught: Bool) { lock.withLock { self.caught = caught; held = false } }
    /// How loud a fire on film is, until the real one is there.
    func murmur(_ strength: Float) { sound.roar(strength) }
    /// The log lands in `ahead` seconds.
    func thud(in ahead: Double) { sound.play(Cue(noise: .land, strength: 0.8, side: 0, wait: 0), at: CACurrentMediaTime() + ahead) }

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
                var time = try fire.measure(show), best = level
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
            NSLog("Yule log: can't be drawn: %@", "\(error)")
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
        let (go, wait, late) = lock.withLock { (going, held, caught) }
        guard go, !(lit && wait) else { return }
        if late, fire.isRising { fire.burnUp() }
        let want = 1 / FireDetail.all[level].fps
        // The last two frames are still being drawn: let this beat go by, and take a longer step next time.
        guard room.wait(timeout: .now()) == .success else { return }
        var handed = false
        defer { if !handed { room.signal() } }
        let at = link.targetTimestamp
        if before != 0, at - before < want * 0.75 { return }
        let dt = before == 0 ? want : min(0.10, at - before)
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
        let (slow, marked, asked) = lock.withLock { () -> (Bool, Bool, [Move]) in
            // A log thrown in the first moment waits until it can be drawn.
            fire.held = held
            guard able, !fire.isRising else { return (half, brand, []) }
            defer { moves.removeAll() }
            return (half, brand, moves)
        }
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
            case .poke(let way): show.poke(way)
            case .settle: show.settle()
            }
        }
        if fire.isAlight { show.advance(dt, speed: speed) }
        for c in show.cues { sound.play(c, at: seen + c.wait) }
        show.cues.removeAll()
        sound.roar(fire.strength)

        fire.tend(show, brand: marked, budget: want > 0.02 ? 0.007 : 0.0035, cmd)
        fire.draw(show, dt: dt * speed, wall: at - since, to: drawable.texture, cmd)
        cmd.present(drawable)
        let done = room, clock = cost
        cmd.addCompletedHandler { c in
            clock.gpu = c.gpuEndTime - c.gpuStartTime
            done.signal()
        }
        handed = true
        cmd.commit()
        drawn += 1
        if drawn == 120 { UserDefaults.standard.removeObject(forKey: FireStove.trying) }
        if !lit { lit = true; onLit() }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// What is on the screen until the fire itself can be drawn. A new fire is put together before your eyes, one thing at a time,
/// each as soon as it is ready: the bricks fade in, then the rack, then a log falls into it and warms until its first embers
/// glow. That much is two pictures and a film, which any Apple TV has at once. If the fire is ready by then its flames start;
/// if not, the film goes on and shows them, for as long as it takes. A fire that had burnt for a while is the picture of how it
/// was left.
@MainActor
private final class FireCover {
    enum Stage { case making, embers, burning, left }
    let layer = CALayer()
    /// Where it has got to. The fire may take over at any but the first; at `embers` its flames have yet to come.
    private(set) var stage = Stage.making
    private var film: AVPlayer?
    private var looper: AVPlayerLooper?
    private var work: Task<Void, Never>?
    private var hears: Any?
    /// When, in the film, the log lands, its embers are there, and it burns as it will.
    private static let lands = 0.604, embers = 6.5, burns = 17.0

    struct Tell {
        /// Called some seconds, which it is given, before the log lands.
        let thud: @Sendable (Double) -> Void
        /// How strongly the fire on film burns.
        let burns: (Float) -> Void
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
        if tell.ready() { return }
        stage = .making
        while !Task.isCancelled, at() < Self.burns, player.rate != 0 || at() < Self.burns - 0.5 {
            tell.burns(Float(0.15 * ease(Self.embers, Self.embers + 8, at())))
            await wait(0.05)
        }
        guard !Task.isCancelled else { return }
        // It goes round and round from where the film ends.
        if let url = Bundle.main.url(forResource: "burns-\(n)", withExtension: "mp4") {
            let p = AVQueuePlayer(), l = AVPlayerLayer(player: p)
            p.isMuted = true
            looper = AVPlayerLooper(player: p, templateItem: AVPlayerItem(url: url))
            l.videoGravity = .resizeAspectFill
            l.opacity = 0.01
            add(l, nil)
            let until = CACurrentMediaTime() + 10
            while !Task.isCancelled, !l.isReadyForDisplay, CACurrentMediaTime() < until { await wait(0.02) }
            guard !Task.isCancelled else { return }
            Self.fade(l, 0, 1, 0.4)
            p.rate = speed
            film = p
        }
        stage = .burning
        tell.burns(0.15)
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
        looper?.disableLooping()
        looper = nil
        film?.pause()
        film?.replaceCurrentItem(with: nil)
        film = nil
        hears = nil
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
    /// Whether a sideways swipe pokes the logs. In the sign it goes to the next screen instead.
    var pokes = false
    private var worker: FireWorker?
    private var cover: FireCover?
    private var isLit = false
    private let reader = TossReader()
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
        isLit = false
        cover(Hearth.shared.take(fresh: fresh))
        layer.opacity = cover == nil ? 0 : 1
        worker = FireWorker(layer: layer as! CAMetalLayer, fresh: fresh, native: native, onLit: { [weak self] in
            DispatchQueue.main.async {
                self?.isLit = true
                self?.handOver()
            }
        }, onUnfit: { [weak self] in
            DispatchQueue.main.async { self?.stayOnFilm() }
        })
        tell()
    }

    private func cover(_ show: FireShow) {
        cover = FireCover(show, half: half, frame: bounds.isEmpty ? window?.bounds ?? .zero : bounds, tell: FireCover.Tell(
            thud: { [weak self] ahead in MainActor.assumeIsolated { self?.worker?.thud(in: ahead) } },
            burns: { [weak self] strength in self?.worker?.murmur(strength) },
            ready: { [weak self] in self?.handOver() ?? false }))
        if let cover { layer.addSublayer(cover.layer) }
    }

    /// The fire takes over once it can be drawn and what comes before it has been shown. Only then may its flames come.
    @discardableResult
    private func handOver() -> Bool {
        guard isLit else { return false }
        guard let old = cover else {
            layer.opacity = 1
            worker?.light(caught: false)
            return true
        }
        guard old.stage != .making else { return false }
        cover = nil
        let caught = old.stage == .burning
        worker?.light(caught: caught)
        // After a film of flames, the real ones first grow to their size out of sight.
        DispatchQueue.main.asyncAfter(deadline: .now() + (caught ? 2 : 0)) { old.fade() }
        return true
    }

    /// The fire can't be drawn on this Apple TV: the film of it does instead, from the start if what is up is only a picture.
    private func stayOnFilm() {
        guard worker != nil, cover == nil || cover?.stage == .left else { return }
        cover?.close()
        Hearth.shared.restart()
        cover(Hearth.shared.take(fresh: fresh))
        layer.opacity = 1
    }

    private func end() {
        worker?.finish()
        worker = nil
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
        if on { reader.start { [weak self] move in
            guard let self else { return }
            if case .poke = move, !pokes { return }
            worker?.make(move)
        } } else { reader.stop() }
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
        v.pokes = fresh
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

/// The yule log, full screen: real logs, a simulated fire, its crackle, and the remote's flicks and swipes. `fresh` is
/// for its own screen: it lights a log if the last fire has burnt out, and a sideways swipe pokes the logs. An Apple TV that can't draw it gets a film of it.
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
}

/// The yule log opened from the menu: any day of the year, up until it is left.
struct YuleLogScreen: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool
    @State private var leaving = false

    var body: some View {
        // Quiet as soon as it is left, not once it has faded away.
        HearthView(fresh: true, watched: !leaving && model.route == .yuleLog)
            .focusable()
            .focused($focused)
            .onAppear { focused = true }
            // The remote's flicks and swipes are read by the fire itself; they move nothing else here.
            .onMoveCommand { _ in }
            .onExitCommand { leaving = true; model.route = .menu }
    }
}
