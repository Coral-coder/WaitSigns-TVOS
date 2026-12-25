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

    /// The fire as it was left; `fresh` asks for a lit log if that one has burnt out.
    func take(fresh: Bool) -> FireShow {
        lock.withLock {
            if let kept, !(fresh && kept.pile.isOut) { return kept }
            return FireShow(seed: UInt64(Date().timeIntervalSince1970 * 1000))
        }
    }
    func keep(_ show: FireShow) { lock.withLock { kept = show } }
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
    private var going = true, watched = false, half = false, brand = YuleMark.none, moves: [Move] = []
    private var loop: CFRunLoop?

    // Only touched on the worker's thread.
    private var fire: FireRenderer!
    private var show: FireShow!
    private let sound = FireSound()
    private var link: CADisplayLink?
    private var pace = Pace()
    private var level = 0
    private var before = 0.0
    private var lit = false, sounding = false, drawn = 0
    private static let trying = "yule.trying.1"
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

    func set(watched: Bool, half: Bool, brand: YuleMark) {
        lock.withLock { self.watched = watched; self.half = half; self.brand = brand }
        wake()
    }

    func make(_ move: Move) { lock.withLock { if watched, moves.count < 3 { moves.append(move) } } }

    func finish() {
        lock.withLock { going = false }
        // Silent from this moment, whatever the thread that draws is in the middle of.
        sound.stop(forGood: true)
        // Left early is not the same as brought down.
        UserDefaults.standard.removeObject(forKey: Self.trying)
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

    private static func picture(_ name: String) throws -> CGImage {
        guard let url = Bundle.main.url(forResource: name, withExtension: "jpg"), let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { throw FireRenderer.Unfit.graphics(name) }
        return i
    }

    private func work() {
        lock.withLock { loop = CFRunLoopGetCurrent() }
        do {
            guard let device = MTLCreateSystemDefaultDevice(), let words = Bundle.main.url(forResource: "fire-shaders", withExtension: "json") else { throw FireRenderer.Unfit.graphics("none") }
            layer.device = device
            // Should the graphics bring the whole app down, twice running, they aren't tried again.
            let tries = UserDefaults.standard.integer(forKey: Self.trying)
            guard tries < 2 else { throw FireRenderer.Unfit.graphics("tried") }
            UserDefaults.standard.set(tries + 1, forKey: Self.trying)
            let saved = UserDefaults.standard.object(forKey: "yule.detail") as? Int
            let last = FireDetail.all.count - 1
            level = min(last, max(0, saved ?? 2))
            fire = try FireRenderer(device: device, shaders: Data(contentsOf: words), widest: native, start: FireDetail.all[level], picture: Self.picture)
            show = Hearth.shared.take(fresh: fresh)
            Hearth.shared.keep(show)
            guard isGoing else { return }
            let probe = try target()
            if saved == nil {
                // Up while there is time to spare, down while there isn't.
                var time = try measure(probe), best = level
                let w = FireDetail.all
                while best > 0, time * w[best - 1].weight / w[best].weight < 0.62 / w[best - 1].fps { time *= w[best - 1].weight / w[best].weight; best -= 1 }
                while best < last, time > 0.72 / w[best].fps { time *= w[best + 1].weight / w[best].weight; best += 1 }
                level = best
                try fire.use(FireDetail.all[level])
                UserDefaults.standard.set(level, forKey: "yule.detail")
            }
            // Lets it catch before it is first seen.
            for _ in 0..<18 where isGoing { _ = frame(1.0 / 30, 0, probe) }
            let s = fire.size(of: fire.detail)
            layer.drawableSize = CGSize(width: s.x, height: s.y)
        } catch {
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
    }

    private func target() throws -> MTLTexture {
        let s = fire.size(of: fire.detail)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: s.x, height: s.y, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        guard let t = fire.device.makeTexture(descriptor: d) else { throw FireRenderer.Unfit.graphics("memory") }
        return t
    }

    /// The graphics chip's time for one frame at the detail in use.
    private func measure(_ to: MTLTexture) throws -> Double {
        for _ in 0..<4 { _ = frame(1.0 / 60, 0, to) }
        var all: [Double] = []
        for _ in 0..<8 { if let t = frame(1.0 / 60, 0, to, tend: false) { all.append(t) } }
        return all.sorted()[safe: all.count / 2] ?? 1
    }

    /// One frame drawn out of sight, and how long it took the graphics chip.
    private func frame(_ dt: Double, _ wall: Double, _ to: MTLTexture, tend: Bool = true) -> Double? {
        guard let cmd = fire.queue.makeCommandBuffer() else { return nil }
        if tend { fire.tend(show, brand: lock.withLock { brand }, budget: 0.006, cmd) }
        fire.draw(show, dt: dt, wall: wall, to: to, cmd)
        cmd.commit()
        cmd.waitUntilCompleted()
        return cmd.gpuEndTime - cmd.gpuStartTime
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
        guard isGoing else { return }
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
        let (slow, marked, asked) = lock.withLock { () -> (Bool, YuleMark, [Move]) in
            defer { moves.removeAll() }
            return (half, brand, moves)
        }
        guard let drawable = layer.nextDrawable(), let cmd = fire.queue.makeCommandBuffer() else { return }
        before = at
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
        show.advance(dt, speed: speed)
        for c in show.cues { sound.play(c, at: seen + c.wait) }
        show.cues.removeAll()
        sound.roar(fire.strength)

        fire.tend(show, brand: marked, budget: want > 0.02 ? 0.007 : 0.0035, cmd)
        fire.draw(show, dt: dt * speed, wall: at, to: drawable.texture, cmd)
        cmd.present(drawable)
        let done = room, clock = cost
        cmd.addCompletedHandler { c in
            clock.gpu = c.gpuEndTime - c.gpuStartTime
            done.signal()
        }
        handed = true
        cmd.commit()
        drawn += 1
        if drawn == 120 { UserDefaults.standard.removeObject(forKey: Self.trying) }
        if !lit { lit = true; onLit() }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// The layer the fire is drawn on.
final class FireUIView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var fresh = false
    var half = false { didSet { tell() } }
    var brand = YuleMark.none { didSet { tell() } }
    /// False while it is out of sight: it is made ready, then waits.
    var watched = true { didSet { if watched != oldValue { tell() } } }
    /// Whether a sideways swipe pokes the logs. In the sign it goes to the next screen instead.
    var pokes = false
    var onUnfit: (() -> Void)?
    private var worker: FireWorker?
    private let reader = TossReader()
    private var watchers: [NSObjectProtocol] = []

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
        layer.opacity = 0
        worker = FireWorker(layer: layer as! CAMetalLayer, fresh: fresh, native: native, onLit: { [weak self] in
            DispatchQueue.main.async { self?.layer.opacity = 1 }
        }, onUnfit: { [weak self] in
            DispatchQueue.main.async { self?.onUnfit?() }
        })
        tell()
    }

    private func end() {
        worker?.finish()
        worker = nil
        tell()
    }

    private func close() {
        for w in watchers { NotificationCenter.default.removeObserver(w) }
        watchers = []
        end()
    }

    private var listening = false
    private func tell() {
        worker?.set(watched: watched, half: half, brand: brand)
        let on = worker != nil && watched
        guard on != listening else { return }
        listening = on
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
    let brand: YuleMark
    let onUnfit: () -> Void

    func makeUIView(context: Context) -> FireUIView {
        let v = FireUIView()
        v.fresh = fresh
        v.pokes = fresh
        v.watched = watched
        v.half = half
        v.brand = brand
        v.onUnfit = onUnfit
        return v
    }

    func updateUIView(_ v: FireUIView, context: Context) {
        if v.half != half { v.half = half }
        if v.brand != brand { v.brand = brand }
        v.watched = watched
    }
}

/// The yule log, full screen: real logs, a simulated fire, its crackle, and the remote's flicks and swipes. `fresh` is
/// for its own screen: it lights a log if the last fire has burnt out, and a sideways swipe pokes the logs. An Apple TV that can't draw it gets the painted one that came before.
struct HearthView: View {
    var fresh = false
    /// False while it is only being made ready for its turn.
    var watched = true
    @AppStorage(YuleChoice.half) private var half = false
    @AppStorage(YuleChoice.brand) private var brand = false
    @AppStorage(YuleStamp.idKey) private var stamp = ""
    @State private var unfit = false

    /// The silhouette from the phone while the yule log is in season, the app's own stamps otherwise.
    private var mark: YuleMark {
        guard brand else { return .none }
        return stamp.isEmpty || !YuleSeason.isOn() ? .drawn : .own(stamp)
    }

    var body: some View {
        ZStack {
            Color.black
            if unfit {
                if watched { YuleLogView() }
            } else {
                FireLayer(fresh: fresh, watched: watched, half: half, brand: mark) { unfit = true }
            }
        }
        .ignoresSafeArea()
    }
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
