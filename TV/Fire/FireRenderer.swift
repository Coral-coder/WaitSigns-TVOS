import CoreGraphics
import Foundation
import Metal
import QuartzCore
import simd

/// How finely the fire is worked out. The Apple TV picks the finest one it can keep up with.
struct FireDetail {
    let flame: SIMD2<Int>
    let air: SIMD2<Int>
    let rounds: Int
    let out: SIMD2<Int>
    let look: Float
    let fps: Double
    let parts: Int

    static let all = [
        FireDetail(flame: [1024, 768], air: [256, 192], rounds: 30, out: [3840, 2160], look: 48, fps: 60, parts: 1),
        FireDetail(flame: [800, 600], air: [224, 168], rounds: 26, out: [2880, 1620], look: 48, fps: 60, parts: 1),
        FireDetail(flame: [720, 540], air: [208, 156], rounds: 24, out: [1920, 1080], look: 46, fps: 60, parts: 1),
        FireDetail(flame: [560, 420], air: [176, 132], rounds: 22, out: [1920, 1080], look: 44, fps: 60, parts: 1),
        FireDetail(flame: [560, 420], air: [176, 132], rounds: 22, out: [1920, 1080], look: 42, fps: 30, parts: 2),
        FireDetail(flame: [400, 300], air: [144, 108], rounds: 18, out: [1600, 900], look: 38, fps: 30, parts: 2),
        FireDetail(flame: [320, 240], air: [120, 90], rounds: 16, out: [1280, 720], look: 34, fps: 30, parts: 2),
    ]

    /// Roughly how much work a frame is.
    var weight: Double {
        let sim = 9.0 * Double(flame.x * flame.y) + 3.0 * Double(air.x * air.y * (rounds + 6))
        return Double(parts) * sim + 2.2 * Double(out.x * out.y)
    }
}

/// The fire's shaders, made ready for this Apple TV once and kept. They come already compiled, in fire.metallib; the words
/// they were made from are only compiled here should that not load. The one that draws the logs and the bricks takes by far
/// the longest, so it is made on the side, once the fire is up with the picture it opens on.
final class FireKit: @unchecked Sendable {
    static let shared = FireKit()
    private let lock = NSLock(), side = NSLock()
    private var made: [MTLPixelFormat: [String: MTLRenderPipelineState]] = [:]
    private var last: Result<MTLRenderPipelineState, Error>?

    private var start: (() -> Void)?

    /// The one for the logs and the bricks, which starts being made when it is first asked for: nothing until it is there.
    func room() throws -> MTLRenderPipelineState? {
        try side.withLock {
            start?()
            start = nil
            return try last?.get()
        }
    }

    /// Whoever asks second waits for what the first is already making.
    func pipes(_ device: MTLDevice, _ screen: MTLPixelFormat, _ shaders: URL, _ compiled: URL?) throws -> [String: MTLRenderPipelineState] {
        lock.lock()
        defer { lock.unlock() }
        if let had = made[screen] { return had }
        let jobs = Self.jobs(screen)
        func all(_ from: Source) throws -> [String: MTLRenderPipelineState] {
            // Two at a time: an old Apple TV has little memory for its compiler, which gives up when it runs short.
            Dictionary(uniqueKeysWithValues: try Self.each(jobs.count, atOnce: 2) { (jobs[$0].name, try from.pipe(jobs[$0])) })
        }
        var from: Source?, got: [String: MTLRenderPipelineState]?
        if let compiled {
            do {
                let s = try Source(device, ready: device.makeLibrary(URL: compiled), words: [:])
                got = try all(s)
                from = s
            } catch { FireTrace.shared.wrong("fire.metallib", error) }
        }
        func spelled() throws -> Source { try Source(device, ready: nil, words: JSONDecoder().decode([String: String].self, from: Data(contentsOf: shaders))) }
        if got == nil {
            let s = try spelled()
            got = try all(s)
            from = s
        }
        made[screen] = got
        let source = from!
        side.withLock {
            guard last == nil else { return }
            start = { [self] in
                DispatchQueue.global(qos: .userInitiated).async { [self] in
                    let r = Result {
                        do { return try source.pipe(Self.room) } catch {
                            guard source.ready != nil else { throw error }
                            return try spelled().pipe(Self.room)
                        }
                    }
                    side.withLock { last = r }
                }
            }
        }
        return got!
    }

    private struct Job {
        let name: String
        var vertex = "fire_full"
        let formats: [MTLPixelFormat]
        var blend: (MTLBlendFactor, MTLBlendFactor)?
    }
    private static let four = [MTLPixelFormat](repeating: .rgba8Unorm, count: 4)
    private static let room = Job(name: "room", formats: four, blend: (.blendAlpha, .oneMinusBlendAlpha))
    private static func jobs(_ screen: MTLPixelFormat) -> [Job] {
        ["push", "swell", "press", "settle", "burn", "copy"].map { Job(name: $0, formats: [.rg16Float]) }
            + ["glow", "blur", "light", "ember", "field"].map { Job(name: $0, formats: [.rgba16Float]) }
            + [Job(name: "wood", formats: [.rgba8Unorm]), Job(name: "keep", formats: four, blend: (.blendAlpha, .oneMinusBlendAlpha)),
               Job(name: "scene", vertex: "fire_screen", formats: [screen]), Job(name: "spark", vertex: "fire_sparks", formats: [screen], blend: (.one, .oneMinusSourceColor))]
    }

    /// Where the shaders come from: compiled ahead of time, or their words.
    private struct Source {
        let device: MTLDevice, ready: MTLLibrary?, words: [String: String]
        private var vertices: [String: MTLFunction] = [:]

        init(_ device: MTLDevice, ready: MTLLibrary?, words: [String: String]) throws {
            self.device = device
            self.ready = ready
            self.words = words
            for v in ["fire_full", "fire_screen", "fire_sparks"] { vertices[v] = try function(v) }
        }

        private func function(_ name: String) throws -> MTLFunction {
            var f: MTLFunction?
            if let ready { f = ready.makeFunction(name: name) } else if let w = words[name] {
                let options = MTLCompileOptions()
                options.languageVersion = .version2_3
                f = try device.makeLibrary(source: w, options: options).makeFunction(name: name)
            }
            guard let f else { throw FireRenderer.Unfit.graphics(name) }
            return f
        }

        func pipe(_ job: Job) throws -> MTLRenderPipelineState {
            try FireTrace.shared.doing("shader \(job.name)") {
                var tries = 0
                while true {
                    do { return try make(job) } catch {
                        tries += 1
                        FireTrace.shared.wrong("shader \(job.name), try \(tries)", error)
                        guard tries < 3 else { throw error }
                        Thread.sleep(forTimeInterval: 0.5)
                    }
                }
            }
        }

        private func make(_ job: Job) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = vertices[job.vertex]
            d.fragmentFunction = try function("fire_\(job.name)")
            for (i, form) in job.formats.enumerated() {
                let c = d.colorAttachments[i]!
                c.pixelFormat = form
                if let blend = job.blend {
                    c.isBlendingEnabled = true
                    c.sourceRGBBlendFactor = blend.0
                    c.sourceAlphaBlendFactor = blend.0
                    c.destinationRGBBlendFactor = blend.1
                    c.destinationAlphaBlendFactor = blend.1
                }
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
    }

    /// Does `work` for every number under `count` at once, as far as there are cores for it.
    static func each<R>(_ count: Int, atOnce: Int = 8, _ work: (Int) throws -> R) throws -> [R] {
        let lock = NSLock()
        var out = [R?](repeating: nil, count: count), wrong: Error?, next = 0
        DispatchQueue.concurrentPerform(iterations: min(count, atOnce)) { _ in
            while let i = lock.withLock({ () -> Int? in defer { next += 1 }; return next < count && wrong == nil ? next : nil }) {
                do {
                    let r = try work(i)
                    lock.withLock { out[i] = r }
                } catch { lock.withLock { wrong = error } }
            }
        }
        if let wrong { throw wrong }
        return out.map { $0! }
    }
}

/// Draws the yule log with Metal. The flames are a real simulation of burning gas in three sheets, one behind, one
/// between and one before the logs. The logs, bricks and coals are solid shapes looked at ray by ray; that is slow, so
/// it is done a strip at a time and kept, along with how each part of the fire would light it, and every frame is lit
/// afresh from the flames of that moment.
///
/// Every call must come from one thread.
final class FireRenderer {
    enum Unfit: LocalizedError {
        case graphics(String)
        var errorDescription: String? {
            switch self {
            case .graphics("none"): return "No graphics chip answered."
            case .graphics("tried"): return "The app closed twice while getting it ready."
            case .graphics("memory"): return "There wasn't enough graphics memory."
            case .graphics(let what): return "The graphics chip couldn't do: \(what)."
            }
        }
    }

    private struct Two {
        var a: MTLTexture
        var b: MTLTexture
        mutating func flip() { swap(&a, &b) }
    }

    let device: MTLDevice
    private(set) var queue: MTLCommandQueue
    private(set) var detail: FireDetail
    /// The most points across the screen has.
    private let widest: Int
    private let picture: (String) throws -> CGImage
    private var pipes: [String: MTLRenderPipelineState] = [:]
    private var surfaces: [String: MTLTexture] = [:]
    private let smooth: MTLSamplerState, tiled: MTLSamplerState

    private var air: [Two] = [], flame: [Two] = [], push: [Two] = []
    private var swell: MTLTexture!
    private var glow: Two, blur: Two, light: Two
    private let wood: MTLTexture
    /// Where the embers glow, small; and which way the light of the flames, and of the embers, comes at each place.
    private let ember: MTLTexture, near: MTLTexture, low: MTLTexture

    /// The room as it is shown, and the one being drawn: colour, two of light, what stands in front.
    private var shown: [MTLTexture] = [], next: [MTLTexture] = []
    private var roomW = 0, roomH = 0

    private var seconds = 0.0
    private let seed: Float = 3.7
    private var pops = [SIMD4<Float>](repeating: .zero, count: FireShow.numbers)
    private var popCount = 0
    /// How hot the coals are, and how bright a fire the eye has got used to.
    private var coals: Float = 1, eye: Float = 0.4
    /// How tall the flames stand just now; it follows what is burning, slowly.
    private var tall: Float = 0.82
    private var pileNumbers = [SIMD4<Float>](repeating: .zero, count: Pile.numbers)

    private let ears: [MTLBuffer]
    private var ear = 0
    private let level = NSLock()
    private var heard: Float = 0
    /// How strongly the flames burn, for their sound; a frame or two old.
    var strength: Float { level.withLock { heard } }

    // MARK: Setting up

    init(device: MTLDevice, shaders: URL, compiled: URL?, widest: Int, start: FireDetail, screen: MTLPixelFormat = .bgra8Unorm,
         picture: @escaping (String) throws -> CGImage) throws {
        self.device = device
        self.widest = widest
        self.picture = picture
        detail = start
        guard let q = device.makeCommandQueue() else { throw Unfit.graphics("queue") }
        queue = q
        func sampler(_ wrap: MTLSamplerAddressMode, _ mips: Bool) throws -> MTLSamplerState {
            let d = MTLSamplerDescriptor()
            d.minFilter = .linear
            d.magFilter = .linear
            d.mipFilter = mips ? .linear : .notMipmapped
            d.sAddressMode = wrap
            d.tAddressMode = wrap
            guard let s = device.makeSamplerState(descriptor: d) else { throw Unfit.graphics("sampler") }
            return s
        }
        smooth = try sampler(.clampToEdge, false)
        tiled = try sampler(.repeat, true)

        pipes = try FireKit.shared.pipes(device, screen, shaders, compiled)

        func two(_ w: Int, _ h: Int, _ f: MTLPixelFormat) throws -> Two { Two(a: try Self.canvas(device, w, h, f), b: try Self.canvas(device, w, h, f)) }
        glow = try two(160, 120, .rgba16Float)
        blur = try two(160, 120, .rgba16Float)
        light = try two(4, 1, .rgba16Float)
        wood = try Self.canvas(device, 320, 240, .rgba8Unorm)
        ember = try Self.canvas(device, 160, 120, .rgba16Float)
        near = try Self.canvas(device, 96, 56, .rgba16Float)
        low = try Self.canvas(device, 96, 56, .rgba16Float)
        ears = (0..<3).compactMap { _ in device.makeBuffer(length: 256, options: .storageModeShared) }
        guard ears.count == 3 else { throw Unfit.graphics("memory") }

        guard let setup = queue.makeCommandBuffer() else { throw Unfit.graphics("commands") }
        for t in [glow.a, glow.b, blur.a, blur.b, light.a, light.b, wood, ember, near, low] { clear(t, setup) }
        let files = [("barkTex", "bark"), ("reliefTex", "relief"), ("endTex", "end"), ("brickTex", "brick"), ("brickReliefTex", "brickrelief"), ("coalTex", "coal")]
        let read = try FireTrace.shared.doing("pictures of the wood and bricks") { try FireKit.each(files.count, atOnce: 2) { try self.read(try picture(files[$0].1)) } }
        for (i, r) in read.enumerated() { surfaces[files[i].0] = try upload(r, mips: true, setup) }
        setup.commit()
        setup.waitUntilCompleted()
        try use(start)
    }

    private static func canvas(_ device: MTLDevice, _ w: Int, _ h: Int, _ format: MTLPixelFormat) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let t = device.makeTexture(descriptor: d) else { throw Unfit.graphics("memory") }
        return t
    }

    private struct Read { let bytes: MTLBuffer, w: Int, h: Int }

    /// The numbers in a picture just as they are, with no colour matching.
    private func read(_ image: CGImage) throws -> Read {
        let w = image.width, h = image.height
        guard let bytes = device.makeBuffer(length: w * h * 4, options: .storageModeShared),
              let c = CGContext(data: bytes.contents(), width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Unfit.graphics("memory") }
        c.interpolationQuality = .none
        c.setBlendMode(.copy)
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Read(bytes: bytes, w: w, h: h)
    }

    private func upload(_ r: Read, mips: Bool, _ cmd: MTLCommandBuffer) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: r.w, height: r.h, mipmapped: mips)
        d.usage = [.shaderRead]
        d.storageMode = .private
        guard let t = device.makeTexture(descriptor: d), let blit = cmd.makeBlitCommandEncoder() else { throw Unfit.graphics("memory") }
        blit.copy(from: r.bytes, sourceOffset: 0, sourceBytesPerRow: r.w * 4, sourceBytesPerImage: r.w * r.h * 4, sourceSize: MTLSize(width: r.w, height: r.h, depth: 1),
                  to: t, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        if mips { blit.generateMipmaps(for: t) }
        blit.endEncoding()
        return t
    }

    private func clear(_ t: MTLTexture, _ cmd: MTLCommandBuffer) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = t
        d.colorAttachments[0].loadAction = .clear
        d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        d.colorAttachments[0].storeAction = .store
        cmd.makeRenderCommandEncoder(descriptor: d)?.endEncoding()
    }

    /// The size of the picture at `level` on this screen.
    func size(of level: FireDetail) -> SIMD2<Int> {
        let w = min(level.out.x, max(1280, widest))
        return SIMD2(w, w * 9 / 16)
    }

    /// Goes over to `to`, keeping the fire that is burning.
    func use(_ to: FireDetail) throws {
        guard let cmd = queue.makeCommandBuffer() else { throw Unfit.graphics("commands") }
        let oldAir = air, oldFlame = flame
        detail = to
        func two(_ s: SIMD2<Int>) throws -> Two { Two(a: try Self.canvas(device, s.x, s.y, .rg16Float), b: try Self.canvas(device, s.x, s.y, .rg16Float)) }
        air = try (0..<3).map { _ in try two(to.air) }
        push = try (0..<3).map { _ in try two(to.air) }
        flame = try (0..<3).map { _ in try two(to.flame) }
        swell = try Self.canvas(device, to.air.x, to.air.y, .rg16Float)
        for t in (air + push + flame).flatMap({ [$0.a, $0.b] }) + [swell!] { clear(t, cmd) }
        if !oldAir.isEmpty {
            for k in 0..<3 {
                run("copy", air[k].a, cmd, ["srcTex": oldAir[k].a])
                run("copy", flame[k].a, cmd, ["srcTex": oldFlame[k].a])
            }
        }
        let s = size(of: to)
        if s.x != roomW {
            let old = shown
            roomW = s.x
            roomH = s.y
            shown = try (0..<4).map { _ in try Self.canvas(device, roomW, roomH, .rgba8Unorm) }
            next = try (0..<4).map { _ in try Self.canvas(device, roomW, roomH, .rgba8Unorm) }
            for t in shown + next { clear(t, cmd) }
            if old.isEmpty { bakeNow() } else {
                // The picture there is does until it has been drawn again at the new size.
                keep(1, whole, .one, from: old, cmd)
                lineCost *= Double(roomW) / Double(old[0].width)
                startOver()
            }
        }
        cmd.commit()
        cmd.waitUntilCompleted()
    }

    // MARK: Jobs for the graphics chip

    /// The graphics chip throws out a job that goes wrong or takes it too long, and may then ignore all that comes after it from the
    /// same queue: nothing moves on the screen any more, while the sound and the logs go on. So a frame goes to it as several short
    /// jobs rather than one long one, and every one is looked at when it is done.
    private final class Span: @unchecked Sendable {
        private let lock = NSLock()
        private var from = 0.0
        func began(_ at: Double) { lock.withLock { if at > 0, from == 0 { from = at } } }
        /// The chip's time for the whole frame, from its first job to `last`.
        func time(_ last: MTLCommandBuffer) -> Double { last.gpuEndTime - lock.withLock { from > 0 ? min(from, last.gpuStartTime) : last.gpuStartTime } }
    }
    private var span = Span()
    /// This frame's jobs so far. They set off together with its last one, so that the chip's time for a frame is only the chip's.
    private var jobs: [MTLCommandBuffer] = []
    /// Whether a job went wrong since the queue was last made anew; when the last one did, and what the chip said of it.
    private var isLost = false, lostAt = -1e9, lostWhy: Error?, mendedAt = -1e9
    /// Tells of the frame being put together, once its last job is done, how long it took the chip.
    var toll: @Sendable (MTLCommandBuffer) -> Double { let s = span; return { s.time($0) } }

    /// The jobs from here on are a new frame's.
    func begin() { span = Span(); jobs = [] }

    /// Makes `work` a job of its own. They are done in the order they are made; one made while another is being made comes before it.
    func job(_ work: (MTLCommandBuffer) -> Void) {
        guard let c = queue.makeCommandBuffer() else { return }
        work(c)
        let s = span
        c.addCompletedHandler { [weak self] c in
            s.began(c.gpuStartTime)
            self?.look(c)
        }
        jobs.append(c)
    }

    private func setOff() {
        for c in jobs { c.commit() }
        jobs = []
    }

    private func look(_ c: MTLCommandBuffer) {
        guard c.status == .error else { return }
        let first = level.withLock { () -> Bool in
            defer { isLost = true; lostAt = CACurrentMediaTime(); lostWhy = c.error }
            return !isLost
        }
        if first, let e = c.error { FireTrace.shared.wrong("a frame", e) }
    }

    /// What the chip said, if a job went wrong in the last moment.
    var trouble: String? {
        level.withLock {
            guard CACurrentMediaTime() - lostAt < 2 else { return nil }
            return lostWhy.map { "\(($0 as NSError).localizedDescription) (\(($0 as NSError).code))" } ?? "no reason given"
        }
    }

    /// After a job went wrong it goes on with a new queue: the same fire, from where it was.
    func mend(_ now: Double) {
        guard level.withLock({ isLost }), now - mendedAt > 1, let q = device.makeCommandQueue() else { return }
        mendedAt = now
        level.withLock { isLost = false }
        queue = q
        // These carry on from their own last picture, so whatever is wrong in one would stay in it.
        guard let cmd = q.makeCommandBuffer() else { return }
        for t in [glow.a, glow.b, blur.a, blur.b, light.a, light.b] { clear(t, cmd) }
        cmd.commit()
    }

    // MARK: Out of sight

    /// Nothing it drew out of sight went wrong.
    private(set) var isWell = true
    /// What the graphics chip said went wrong.
    private(set) var broke: Error?

    /// Draws the first `frames` frames of `show` out of sight, so that the flames have caught by the time it is seen.
    func kindle(_ show: FireShow, frames: Int, hurry: () -> Bool = { false }) throws {
        let to = try unseen()
        if show.isUnlit { lay() }
        try FireTrace.shared.doing("first frames") {
            for i in 0..<frames where i < 2 || !hurry() { _ = frame(show, 1.0 / 30, to) }
            guard isWell else { throw broke ?? Unfit.graphics("first frames") }
        }
    }

    /// The graphics chip's time for one frame at the detail in use.
    func measure(_ show: FireShow) throws -> Double {
        let to = try unseen()
        for _ in 0..<4 { _ = frame(show, 1.0 / 60, to) }
        let all = (0..<8).compactMap { _ in frame(show, 1.0 / 60, to) }.sorted()
        return all.isEmpty ? 1 : all[all.count / 2]
    }

    private func unseen() throws -> MTLTexture {
        let s = size(of: detail)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: s.x, height: s.y, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        guard let t = device.makeTexture(descriptor: d) else { throw Unfit.graphics("memory") }
        return t
    }

    /// How the fire looks at this moment, half the size; nothing if it can't be drawn now.
    func picture(_ show: FireShow) -> CGImage? {
        let w = 960, h = 540
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .private
        guard isWell, let t = device.makeTexture(descriptor: d), let out = device.makeBuffer(length: w * h * 4, options: .storageModeShared),
              let cmd = queue.makeCommandBuffer() else { return nil }
        begin()
        draw(show, dt: 1.0 / 60, wall: 0, to: t, cmd)
        guard let blit = cmd.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: w, height: h, depth: 1),
                  to: out, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
        blit.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()
        guard cmd.status == .completed, let data = CGDataProvider(data: Data(bytes: out.contents(), count: w * h * 4) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// One frame drawn out of sight, and how long it took the graphics chip.
    private func frame(_ show: FireShow, _ dt: Double, _ to: MTLTexture) -> Double? {
        begin()
        if drawnAt < -1e8 || owner != show.born { job { tend(show, brand: false, budget: 0, $0) } }
        guard let cmd = queue.makeCommandBuffer() else { return nil }
        let took = self.toll
        draw(show, dt: dt, wall: 0, to: to, cmd)
        cmd.commit()
        cmd.waitUntilCompleted()
        if cmd.status == .error { isWell = false; broke = cmd.error }
        if level.withLock({ isLost }) { isWell = false; broke = broke ?? level.withLock { lostWhy } }
        return took(cmd)
    }

    // MARK: A new fire catching

    /// Seconds a new fire takes to catch.
    private static let rise = 11.0
    /// Seconds since a new fire's flames were let come; nil once it burns as it will.
    private var rising: Double?
    private var vigour: Float = 1, dusk: Float = 0
    /// A new fire lies there in the dusk, with only its embers, until this is off.
    var held = true
    var isRising: Bool { rising != nil }
    /// There is fire enough for the wood to burn away and to crackle.
    var isAlight: Bool { (rising ?? Self.rise) > 4 }

    /// Something is to be done to it: it has all but caught by the next moment.
    func hasten() { if let r = rising, !held { rising = max(r, Self.rise - 1.2) } }

    /// Back to how a new fire starts: the log on the rack, embers at its bottom, not a flame yet.
    func lay() {
        guard let cmd = queue.makeCommandBuffer() else { return }
        for t in (air + push + flame).flatMap({ [$0.a, $0.b] }) + [swell!, glow.a, glow.b, blur.a, blur.b, light.a, light.b] { clear(t, cmd) }
        cmd.commit()
        rising = 0
        held = true
        eye = 0
    }

    /// The first flames are small and come from under the middle of the log; they grow, and creep out along it.
    private func catchOn(_ show: FireShow, _ dt: Double, _ cmd: MTLCommandBuffer) {
        guard let s = rising else { return }
        let t = held ? 0 : s + dt, far = pow(t / Self.rise, 1.4)
        rising = t < Self.rise ? t : nil
        vigour = rising == nil ? 1 : Float(ease(0, 0.8, t) * (0.25 + 0.75 * ease(0, 0.8 * Self.rise, t)))
        dusk = rising == nil ? 0 : Float(0.25 * (1 - ease(1.5, 0.9 * Self.rise, t)))
        sendPile(show, false, look: detail.look, shrink: 1, age: 0.013 + 0.107 * far, warm: ease(0, 0.7 * Self.rise, t))
        run("wood", wood, cmd, surfaces)
    }

    // MARK: Drawing

    private struct Frame {
        var grid = SIMD4<Float>.zero, now = SIMD4<Float>.zero, view = SIMD4<Float>(0, 0, 1, 1), mood = SIMD4<Float>(1, 1, 0, 1)
    }
    private var frame = Frame()

    private func set(_ grid: SIMD4<Float>, dt: Double = 0, sheet: Int = 0, view: SIMD3<Float> = SIMD3(0, 0, 1)) {
        frame.grid = grid
        frame.now = SIMD4(Float(seconds), Float(dt), Float(sheet), seed)
        frame.view = SIMD4(view.x, view.y, view.z, Float(roomW) / Float(max(1, roomH)))
        frame.mood = SIMD4(1, eye, Float(popCount), coals)
    }

    private func fit(_ e: MTLRenderCommandEncoder, _ pass: String, _ textures: [String: MTLTexture]) {
        e.setRenderPipelineState(pipes[pass]!)
        e.setFragmentBytes(&frame, length: MemoryLayout<Frame>.stride, index: 0)
        e.setVertexBytes(&frame, length: MemoryLayout<Frame>.stride, index: 0)
        pileNumbers.withUnsafeBytes { e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
        pops.withUnsafeBytes {
            e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2)
            e.setVertexBytes($0.baseAddress!, length: $0.count, index: 2)
        }
        for (name, at) in FirePlaces.of[pass] ?? [:] {
            guard let t = textures[name] else { continue }
            e.setFragmentTexture(t, index: at)
            e.setFragmentSamplerState(t.mipmapLevelCount > 1 ? tiled : smooth, index: at)
        }
    }

    private func run(_ pass: String, _ to: MTLTexture, _ cmd: MTLCommandBuffer, _ textures: [String: MTLTexture]) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = to
        d.colorAttachments[0].loadAction = .dontCare
        d.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: d) else { return }
        fit(e, pass, textures)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    /// One step of the burning gas.
    private func step(_ dt: Double, _ cmd: MTLCommandBuffer) {
        seconds += dt
        // Kept small so the shaders' sums stay exact after days; the fire just wanders on from elsewhere.
        if seconds > 4000 { seconds -= 4000 }
        let a = SIMD2<Float>(1 / Float(detail.air.x), 1 / Float(detail.air.y)), f = SIMD2<Float>(1 / Float(detail.flame.x), 1 / Float(detail.flame.y))
        for k in 0..<3 {
            set(SIMD4(a.x, a.y, f.x, f.y), dt: dt, sheet: k, view: SIMD3(0, 0, tall))
            run("push", air[k].b, cmd, ["airTex": air[k].a, "flameTex": flame[k].a]); air[k].flip()
            run("swell", swell, cmd, ["airTex": air[k].a, "flameTex": flame[k].a])
            for _ in 0..<detail.rounds { run("press", push[k].b, cmd, ["pressTex": push[k].a, "swellTex": swell]); push[k].flip() }
            run("settle", air[k].b, cmd, ["airTex": air[k].a, "pressTex": push[k].a]); air[k].flip()
            frame.mood.x = vigour
            run("burn", flame[k].b, cmd, ["airTex": air[k].a, "flameTex": flame[k].a, "woodTex": wood]); flame[k].flip()
        }
    }

    /// Moves the flames on by `dt` seconds of the fire's time and draws the picture into `to`. `wall` is seconds on the
    /// wall, for the slow drift that keeps anything bright off one spot of the panel.
    func draw(_ show: FireShow, dt: Double, wall: Double, to: MTLTexture, _ cmd: MTLCommandBuffer) {
        (pops, popCount) = show.fill()
        coals = Float(show.pile.heat * (1 - 0.75 * show.pile.cover) + 0.9 * show.flare)
        eye += (strength - eye) * Float(1 - exp(-dt / 1.6))
        tall += (Float(show.pile.tall) - tall) * Float(1 - exp(-dt / 2.5))
        if rising != nil { job { catchOn(show, dt, $0) } }
        // After a hitch the flames take more, smaller steps, and rather fall behind than break up.
        let n = dt > 0.030 * Double(detail.parts) ? detail.parts + 1 : detail.parts
        for _ in 0..<n { job { step(min(1.0 / 30, dt / Double(n)), $0) } }
        let f = ["flame0Tex": flame[0].a, "flame1Tex": flame[1].a, "flame2Tex": flame[2].a]
        set(SIMD4(1 / 160, 1 / 120, 0, 0), dt: dt)
        run("glow", glow.b, cmd, f.merging(["lastTex": glow.a]) { a, _ in a }); glow.flip()
        var from = glow.a
        for i in 1...3 {
            set(SIMD4(Float(i) / 160, 0, 0, 0)); run("blur", blur.b, cmd, ["srcTex": from])
            set(SIMD4(0, Float(i) / 120, 0, 0)); run("blur", blur.a, cmd, ["srcTex": blur.b])
            from = blur.a
        }
        set(SIMD4(1 / 160, 1 / 120, 0, 0)); run("ember", ember, cmd, ["litBTex": shown[2]])
        set(SIMD4(0.09, 0.5, 0, 0)); run("field", near, cmd, ["srcTex": from])
        set(SIMD4(0.04, 0, 0, 0)); run("field", low, cmd, ["srcTex": ember])
        set(.zero, dt: dt)
        run("light", light.b, cmd, ["glowTex": glow.a, "lastTex": light.a]); light.flip()
        listen(cmd)

        set(SIMD4(1 / Float(detail.air.x), 1 / Float(detail.air.y), 1 / Float(detail.flame.x), 1 / Float(detail.flame.y)), dt: dt,
            view: SIMD3(Float(sin(wall / 97) * 0.011), Float(sin(wall / 131 + 1) * 0.011), 1.03))
        frame.mood.x = dusk
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = to
        d.colorAttachments[0].loadAction = .dontCare
        d.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: d) else { return }
        fit(e, "scene", f.merging(["tintTex": shown[0], "litATex": shown[1], "litBTex": shown[2], "frontTex": shown[3], "glowTex": from, "lightTex": light.a, "fieldTex": near, "emberTex": low]) { a, _ in a })
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        if popCount > 0 {
            fit(e, "spark", [:])
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6 * 20 * popCount)
        }
        e.endEncoding()
        weigh(cmd)
        let s = span
        cmd.addCompletedHandler { [weak self] c in
            s.began(c.gpuStartTime)
            self?.look(c)
        }
        setOff()
    }

    /// Reads how bright the fire is, without making anything wait.
    private func listen(_ cmd: MTLCommandBuffer) {
        ear = (ear + 1) % ears.count
        let into = ears[ear]
        guard let blit = cmd.makeBlitCommandEncoder() else { return }
        blit.copy(from: light.a, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: 4, height: 1, depth: 1),
                  to: into, destinationOffset: 0, destinationBytesPerRow: 256, destinationBytesPerImage: 256)
        blit.endEncoding()
        cmd.addCompletedHandler { [weak self] _ in
            let p = into.contents().bindMemory(to: Float16.self, capacity: 16)
            func at(_ i: Int) -> Float { Float(p[i]) }
            let s = (at(0) + at(4) + at(8) + at(12)) * 0.6 + (at(1) + at(5) + at(9)) * 1.2
            self?.level.withLock { self?.heard = s.isFinite ? s : 0 }
        }
    }

    // MARK: The room, drawn again now and then as the logs burn, and at once wherever something moves

    /// How many slightly different looks are put together for clean edges.
    private static let looks = 6
    /// Seconds over which a new picture of the room takes the old one's place, in frames.
    private static let fadeFrames = 14
    /// How fine the very first picture is.
    private static let first = 0.5
    /// Seconds of burning before the logs are drawn again.
    private static let again = 6.0

    private var round = 0, row = 0, col = 0, fade = 0
    private var idle = true
    private var drawnAt = -1e9
    private var drawnBrand = false
    private var wasMoving = false, rough = false
    private var lastBox: SIMD4<Int>?
    /// Everywhere something has moved since it all began to (left, bottom, right, top); and the part being drawn again.
    private var dirty: SIMD4<Int>?
    private var area = SIMD4<Int>.zero
    /// What is to be drawn again after that.
    private var after: SIMD4<Int>?
    private var beat = 0
    /// The fire it is a picture of.
    private var owner: UInt64 = 0
    /// The whole room is still as coarse as it was first drawn.
    private var coarse = true
    /// True while something moves, and until where it moved is sharp again: frames then cost more than they usually do.
    var isBusy: Bool { wasMoving || rough }
    /// Seconds of the graphics chip's time that one line of the room takes, at its slowest.
    private(set) var lineCost = 0.0
    /// What the room costs beside what was reckoned, as the graphics chip tells it: every log on makes it cost more. And what a frame
    /// costs with none of the room in it, and what this frame's share of the room was reckoned at.
    private var weight = 1.0, plainFrame = 0.0, reckoned = 0.0
    private var pieces: Int { pileNumbers.prefix(Pile.pieces).reduce(0) { $0 + ($1.w > 0 ? 1 : 0) } }
    private var costNow: Double { max(1e-7, lineCost * (0.7 + 0.3 * Double(max(1, pieces))) * level.withLock { weight }) }
    /// Where each log stood when it was last drawn, by its number.
    private var stood: [Double: [SIMD3<Double>]] = [:]
    private func stand(_ show: FireShow) { stood = Dictionary(show.pile.logs.map { ($0.seed, $0.p) }) { a, _ in a } }

    /// What `tend` reckoned for this frame's share of the room, until it has been weighed.
    private var toWeigh: Double?

    private func weigh(_ cmd: MTLCommandBuffer) {
        guard let share = toWeigh else { return }
        toWeigh = nil
        let took = self.toll
        cmd.addCompletedHandler { [weak self] c in
            guard let self, c.gpuEndTime > c.gpuStartTime else { return }
            let t = took(c)
            level.withLock {
                if share == 0 { self.plainFrame = self.plainFrame == 0 ? t : self.plainFrame * 0.9 + t * 0.1 } else if self.plainFrame > 0, share > 0.0004 {
                    self.weight = min(60, max(0.3, self.weight * (0.7 + 0.3 * min(6, max(0.3, (t - self.plainFrame) / share)))))
                }
            }
        }
    }

    private func bakeNow() { drawnAt = -1e9; idle = true; fade = 0 }
    /// The whole room is to be drawn again, a little at a time, over what is there.
    private func startOver() {
        round = 0; row = 0; col = 0; fade = 0; idle = false
        rough = true; coarse = true; after = nil
        area = whole
    }

    /// Whether logs can be thrown and moved yet: for a moment after the app was first put on, what draws them is still being
    /// made ready. Throws when it can't be.
    func canMove() throws -> Bool {
        if pipes["room"] == nil { pipes["room"] = try FireKit.shared.room() }
        return pipes["room"] != nil && lineCost > 0
    }

    /// The picture a new fire opens on, drawn ahead of time: it is there at once and as sharp as it gets.
    private func open(_ show: FireShow, _ cmd: MTLCommandBuffer) throws -> Bool {
        guard let n = Pile.openings.firstIndex(of: show.pile.first), show.pile.isNew else { return false }
        let parts = try FireTrace.shared.doing("picture of the new fire") { try FireKit.each(6, atOnce: 3) { try self.read(try self.picture("opening-\(n)-\($0)")) } }
        guard let w = parts.first?.w, let h = parts.first?.h, parts.allSatisfy({ $0.w == w && $0.h == h }) else { return false }
        // Pictures hold three numbers to a point and these need four: the fourth of each is in the last two.
        _ = try FireKit.each(4) { k in
            let to = parts[k].bytes.contents().assumingMemoryBound(to: UInt8.self), from = parts[k < 3 ? 4 : 5].bytes.contents().assumingMemoryBound(to: UInt8.self)
            let at = k < 3 ? k : 0
            for i in 0..<w * h { to[i &* 4 &+ 3] = from[i &* 4 &+ at] }
        }
        keep(1, whole, .one, from: try (0..<4).map { try upload(parts[$0], mips: false, cmd) }, cmd)
        return true
    }

    /// Finds out what the room costs to draw, from a few lines of it, without making anything wait. The first time a shader is
    /// used costs extra, so it is done twice and the second one counts.
    private func price(_ show: FireShow, _ brand: Bool) -> MTLCommandBuffer? {
        guard !pricing, pipes["room"] != nil else { return nil }
        pricing = true
        sendPile(show, brand, look: detail.look, shrink: 1)
        let lines = 2, at = [0.22, 0.32, 0.42]
        var last: MTLCommandBuffer?
        for time in 0..<2 {
            guard let c = queue.makeCommandBuffer() else { return nil }
            for y in at { roomPass(0, SIMD4(0, Int(Double(roomH) * y), roomW, lines), roomW, roomH, c) }
            if time == 1 {
                c.addCompletedHandler { [weak self] c in
                    let t = (c.gpuEndTime - c.gpuStartTime) / Double(lines * at.count) * 1.3
                    self?.level.withLock { self?.priced = max(t, 1e-7) }
                }
            }
            c.commit()
            last = c
        }
        return last
    }

    /// Gets what draws the logs ready too, unless someone is waiting to see the fire.
    func ready(_ show: FireShow, hurry: () -> Bool) {
        while pipes["room"] == nil {
            if hurry() { return }
            usleep(5000)
            do { pipes["room"] = try FireKit.shared.room() } catch { return }
        }
        if !hurry() { price(show, false)?.waitUntilCompleted() }
    }
    private var pricing = false, priced = 0.0

    private func sendPile(_ show: FireShow, _ brand: Bool, look: Float, shrink: Float, age: Double? = nil, warm: Double = 1) {
        let px = 2.45 * 2 * 0.290323 / (Float(roomW) * shrink), w = Float(surfaces["barkTex"]!.width), b = Float(surfaces["brickTex"]!.width)
        let fine = SIMD4<Float>(log2(px * w / 0.96), log2(px * w / 3 / 0.24), log2(px * b / 2.4) + 1.2, log2(px * w))
        pileNumbers = show.pile.fill(steps: look, fine: simd_max(fine, .zero), brand: brand, age: age, warm: warm)
    }

    private func four(_ to: [MTLTexture], _ cmd: MTLCommandBuffer) -> MTLRenderCommandEncoder? {
        let d = MTLRenderPassDescriptor()
        for i in 0..<4 {
            d.colorAttachments[i].texture = to[i]
            d.colorAttachments[i].loadAction = .load
            d.colorAttachments[i].storeAction = .store
        }
        return cmd.makeRenderCommandEncoder(descriptor: d)
    }

    /// Looks at the part `box` (x, y, width, height, from the bottom up as everything off screen is) of a room `wide` x `high`.
    private func roomPass(_ look: Int, _ box: SIMD4<Int>, _ wide: Int, _ high: Int, _ cmd: MTLCommandBuffer) {
        let k = Float(max(0, look))
        let j = look < 0 ? SIMD2<Float>.zero : SIMD2(fmodf(k * 0.618034 + 0.5, 1) - 0.5, fmodf(k * 0.6494 + 0.5, 1) - 0.5)
        // Which look it is goes along: each is seen through another part of the lens.
        set(SIMD4(j.x, j.y, 1 / Float(wide), 1 / Float(high)), sheet: Int(k))
        guard box.z > 0, box.w > 0, let e = four(next, cmd) else { return }
        e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(wide), height: Double(high), znear: 0, zfar: 1))
        e.setScissorRect(MTLScissorRect(x: box.x, y: box.y, width: box.z, height: box.w))
        fit(e, "room", surfaces)
        e.setBlendColor(red: 0, green: 0, blue: 0, alpha: 1 / Float(max(0, look) + 1))
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    /// Draws a part of `next` over `shown`, `share` of the way.
    private func keep(_ share: Float, _ box: SIMD4<Int>, _ shrink: SIMD2<Float>, from: [MTLTexture]? = nil, _ cmd: MTLCommandBuffer) {
        let next = from ?? self.next
        set(SIMD4(shrink.x, shrink.y, 0, 0))
        guard let e = four(shown, cmd) else { return }
        e.setScissorRect(MTLScissorRect(x: box.x, y: box.y, width: box.z, height: box.w))
        fit(e, "keep", ["tintTex": next[0], "litATex": next[1], "litBTex": next[2], "frontTex": next[3]])
        e.setBlendColor(red: 0, green: 0, blue: 0, alpha: share)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    private var whole: SIMD4<Int> { SIMD4(0, 0, roomW, roomH) }

    /// Keeps the picture of the logs up with the logs, spending about `budget` seconds of the graphics chip's time. Call
    /// before `draw`.
    func tend(_ show: FireShow, brand: Bool, budget: Double, _ cmd: MTLCommandBuffer) {
        reckoned = 0
        defer { toWeigh = reckoned }
        if owner != show.born {
            // Another fire than the one it drew last.
            if owner != 0 { bakeNow() }
            owner = show.born
        }
        if drawnAt < -1e8, (try? open(show, cmd)) == true {
            sendPile(show, brand, look: detail.look, shrink: 1)
            run("wood", wood, cmd, surfaces)
            drawnAt = show.time
            stand(show)
            // The picture has no brand on it, and that is soon put right.
            drawnBrand = false
            round = 0; row = 0; col = 0; idle = true; fade = 0; rough = false; coarse = false; wasMoving = false
            return
        }
        if pipes["room"] == nil {
            pipes["room"] = try? FireKit.shared.room()
            if pipes["room"] == nil, drawnAt > -1e8 { return }
            while pipes["room"] == nil {
                // No picture to open on: there is nothing for it but to wait and draw one.
                usleep(5000)
                do { pipes["room"] = try FireKit.shared.room() } catch { return }
            }
        }
        if lineCost == 0, drawnAt > -1e8 {
            lineCost = level.withLock { priced }
            if lineCost == 0 { _ = price(show, brand); return }
        }
        if drawnAt < -1e8 {
            // The first picture: all of it, timed, so later strips can be cut to fit. A little coarse, so that it is up
            // sooner; the first whole look takes its place while the fire burns.
            let shrink = Self.first, wide = Int(Double(roomW) * shrink), high = Int(Double(roomH) * shrink)
            sendPile(show, brand, look: detail.look, shrink: Float(shrink))
            let strip = max(8, high / 16)
            var took: [Double] = [], y = 0
            while y < high {
                guard let c = queue.makeCommandBuffer() else { return }
                roomPass(-1, SIMD4(0, y, wide, min(strip, high - y)), wide, high, c)
                c.commit()
                c.waitUntilCompleted()
                took.append((c.gpuEndTime - c.gpuStartTime) / Double(strip) / shrink)
                y += strip
            }
            // One strip can have had to wait for something else, so the slowest but one stands for the slowest.
            lineCost = took.sorted().dropLast().last ?? 0.001
            keep(1, whole, SIMD2(Float(wide) / Float(roomW), Float(high) / Float(roomH)), cmd)
            sendPile(show, brand, look: detail.look, shrink: 1)
            run("wood", wood, cmd, surfaces)
            drawnAt = show.time
            stand(show)
            drawnBrand = brand
            startOver()
            return
        }
        // While it catches, the picture it opens on is all it needs.
        if rising != nil { return }
        if show.pile.moving > 0 {
            follow(show, brand, budget, cmd)
            wasMoving = true
            rough = true
            return
        }
        if wasMoving || brand != drawnBrand || (idle && abs(show.time - drawnAt) > Self.again) {
            // After a throw or a poke only the part that moved is drawn, so it is sharp again at once; the rest follows in its turn.
            // The logs come first, then what they went past.
            after = nil
            if wasMoving, !coarse, brand == drawnBrand, let d = dirty {
                let b = lastBox ?? d
                area = SIMD4(b.x, b.y, b.z - b.x, b.w - b.y)
                after = SIMD4(d.x, d.y, d.z - d.x, d.w - d.y)
            } else if !wasMoving, !coarse, !rough, brand != drawnBrand, let b = around(show.pile) {
                // Only the logs change when their brand comes or goes.
                area = SIMD4(b.x, b.y, b.z - b.x, b.w - b.y)
                rough = true
            } else { area = whole }
            wasMoving = false
            dirty = nil
            lastBox = nil
            sendPile(show, brand, look: detail.look, shrink: 1)
            run("wood", wood, cmd, surfaces)
            drawnAt = show.time
            stand(show)
            drawnBrand = brand
            round = 0; row = 0; col = 0; idle = false; fade = 0
        }
        if idle { return }
        if fade > 0 {
            keep(1 / Float(fade), area, .one, cmd)
            fade -= 1
            if fade == 0 {
                if !rough { idle = true } else if let a = after { after = nil; area = a; round = 0; row = 0; col = 0 } else { rough = false }
            }
            return
        }
        let one = costNow, spend = budget * (rough && !coarse ? 3 : 1), points = Int(spend / one * Double(roomW))
        if col == 0, points >= area.z * 2 {
            let lines = min(area.w - row, points / area.z)
            roomPass(round, SIMD4(area.x, area.y + row, area.z, lines), roomW, roomH, cmd)
            reckoned = one * Double(lines * area.z) / Double(roomW)
            row += lines
        } else {
            // Where a whole line costs more than there is to spend, a part of a few lines.
            let tall = min(8, area.w - row), wide = min(area.z - col, max(32, points / tall))
            roomPass(round, SIMD4(area.x + col, area.y + row, wide, tall), roomW, roomH, cmd)
            reckoned = one * Double(wide * tall) / Double(roomW)
            col += wide
            if col >= area.z { col = 0; row += tall }
        }
        if row >= area.w {
            row = 0
            round += 1
            // What was drawn in a hurry while a log was moving gives way to the first whole look.
            if area == whole { coarse = false }
            if round == 1, rough { fade = after != nil || area.z < roomW ? 3 : Self.fadeFrames / 2 }
            if round == Self.looks { fade = Self.fadeFrames }
        }
    }

    /// From the shaders' metres to points of the room: left, bottom, right, top.
    private func inPoints(_ lo: SIMD2<Double>, _ hi: SIMD2<Double>) -> SIMD4<Int> {
        func across(_ v: Double) -> Int { min(roomW, max(0, Int((v + 0.76819) / 1.5364 * Double(roomW)))) }
        func up(_ v: Double) -> Int { min(roomH, max(0, Int((v + 0.1167) / 0.8733 * Double(roomH)))) }
        return SIMD4(min(across(lo.x), roomW - 2), min(up(lo.y), roomH - 2), max(2, across(hi.x)), max(2, up(hi.y)))
    }

    /// The part of the room the logs are in.
    private func around(_ pile: Pile) -> SIMD4<Int>? {
        let at = pile.logs.flatMap(\.p).map { (Pile.seen($0), 2.62 / max(0.6, $0.y + 2.62) * 0.12) }
        guard let first = at.first else { return nil }
        return inPoints(at.reduce(first.0) { simd_min($0, $1.0 - $1.1) }, at.reduce(first.0) { simd_max($0, $1.0 + $1.1) })
    }

    /// The longest that drawing the logs may keep the graphics chip in one job, in seconds.
    private static let longest = 0.030

    /// Something is flying, falling or settling: the part of the room it is in is drawn afresh every frame.
    private func follow(_ show: FireShow, _ brand: Bool, _ budget: Double, _ cmd: MTLCommandBuffer) {
        idle = false
        // At sixty frames a second every other one is enough for the wood, and it can then be drawn twice as well.
        beat += 1
        // One that only burns through, or embers being raked, change slowly.
        let calm = !show.pile.logs.contains { Pile.flies($0) }
        if beat % (calm ? 3 : (detail.fps > 40 ? 2 : 1)) != 0, lastBox != nil { return }
        let spend = detail.fps > 40 ? budget * 2.8 : budget * 1.4
        var lo = SIMD2(9.0, 9.0), hi = SIMD2(-9.0, -9.0)
        func around(_ p: SIMD3<Double>, _ r: Double) {
            let m = Pile.seen(p), near = 2.62 / max(0.6, p.y + 2.62) * r
            lo = simd_min(lo, m - near)
            hi = simd_max(hi, m + near)
        }
        // Only what is really moving, so that all the rest stays as sharp as it was.
        // One that only creeps, as what lies under it burns away, is drawn again as soon as it stands somewhere else than in the picture.
        let logs = show.pile.logs
        for l in logs {
            let was = stood[l.seed]
            guard Pile.stirs(l) || was.map({ zip($0, l.p).contains { distance_squared($0, $1) > 2e-6 } }) ?? true else { continue }
            for q in l.p + (was ?? []) { around(q, 0.12) }
            stood[l.seed] = l.p
        }
        for (n, p) in stood where !logs.contains(where: { $0.seed == n }) {
            for q in p { around(q, 0.12) }
            stood[n] = nil
        }
        if show.isRaking || show.pile.logs.isEmpty {
            around(SIMD3(-0.44, -0.12, 0.03), 0.10)
            around(SIMD3(0.44, -0.12, 0.03), 0.10)
        }
        guard lo.x < hi.x || lastBox != nil else { return }
        let box = lo.x > hi.x ? lastBox! : inPoints(lo, hi)
        // Where it was a moment ago has to be put right as well.
        func with(_ a: SIMD4<Int>, _ b: SIMD4<Int>?) -> SIMD4<Int> { b.map { SIMD4(min(a.x, $0.x), min(a.y, $0.y), max(a.z, $0.z), max(a.w, $0.w)) } ?? a }
        let b = with(box, lastBox)
        lastBox = box
        dirty = with(b, dirty)
        let w = b.z - b.x, h = b.w - b.y
        let cost = costNow * Double(h) * Double(w) / Double(roomW)
        let shrink = cost <= spend ? 1 : max(0.5, (spend / cost).squareRoot())
        sendPile(show, brand, look: detail.look * (shrink < 1 ? 0.8 : 1), shrink: Float(shrink))
        run("wood", wood, cmd, surfaces)
        reckoned = cost * shrink * shrink
        let wide = Int(Double(roomW) * shrink), high = Int(Double(roomH) * shrink)
        let x = max(0, Int(Double(b.x) * shrink) - 2), y = max(0, Int(Double(b.y) * shrink) - 2)
        let across = min(wide - x, Int(Double(w) * shrink) + 5), up = min(high - y, Int(Double(h) * shrink) + 5)
        // Many logs on the move at once can take the chip a good while: that goes to it in bands, each a job of its own.
        let bands = min(8, max(1, Int((reckoned / Self.longest).rounded(.up)))), tallest = (up + bands - 1) / bands
        if bands == 1 { roomPass(-1, SIMD4(x, y, across, up), wide, high, cmd) } else {
            for b in 0..<bands { job { roomPass(-1, SIMD4(x, y + b * tallest, across, min(tallest, up - b * tallest)), wide, high, $0) } }
        }
        keep(1, SIMD4(b.x, b.y, w, h), SIMD2(Float(wide) / Float(roomW), Float(high) / Float(roomH)), cmd)
    }
}
