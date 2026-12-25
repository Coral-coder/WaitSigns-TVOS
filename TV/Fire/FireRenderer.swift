import CoreGraphics
import Foundation
import Metal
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

/// Draws the yule log with Metal. The flames are a real simulation of burning gas in three sheets, one behind, one
/// between and one before the logs. The logs, bricks and coals are solid shapes looked at ray by ray; that is slow, so
/// it is done a strip at a time and kept, along with how each part of the fire would light it, and every frame is lit
/// afresh from the flames of that moment. The Android app's FireRenderer.kt draws the same with the same shaders.
///
/// Every call must come from one thread.
final class FireRenderer {
    enum Unfit: Error { case graphics(String) }

    private struct Two {
        var a: MTLTexture
        var b: MTLTexture
        mutating func flip() { swap(&a, &b) }
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    private(set) var detail: FireDetail
    /// The most points across the screen has.
    private let widest: Int
    private var pipes: [String: MTLRenderPipelineState] = [:]
    private var surfaces: [String: MTLTexture] = [:]
    private let smooth: MTLSamplerState, tiled: MTLSamplerState

    private var air: [Two] = [], flame: [Two] = [], push: [Two] = []
    private var swell: MTLTexture!
    private var glow: Two, blur: Two, light: Two
    private let wood: MTLTexture

    /// The room as it is shown, and the one being drawn: colour, two of light, what stands in front.
    private var shown: [MTLTexture] = [], next: [MTLTexture] = []
    private var roomW = 0, roomH = 0

    private var seconds = 0.0
    private let seed: Float = 3.7
    private var pops = [SIMD4<Float>](repeating: .zero, count: FireShow.most * 2)
    private var popCount = 0
    private var pileNumbers = [SIMD4<Float>](repeating: .zero, count: 27)

    private let ears: [MTLBuffer]
    private var ear = 0
    private let level = NSLock()
    private var heard: Float = 0
    /// How strongly the flames burn, for their sound; a frame or two old.
    var strength: Float { level.withLock { heard } }

    // MARK: Setting up

    init(device: MTLDevice, shaders: Data, widest: Int, start: FireDetail, screen: MTLPixelFormat = .bgra8Unorm,
         picture: (String) throws -> CGImage) throws {
        self.device = device
        self.widest = widest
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

        let options = MTLCompileOptions()
        options.languageVersion = .version2_3
        var functions: [String: MTLFunction] = [:]
        for (name, words) in try JSONDecoder().decode([String: String].self, from: shaders) {
            functions[name] = try device.makeLibrary(source: words, options: options).makeFunction(name: name)
        }
        func pipe(_ vertex: String, _ fragment: String, _ formats: [MTLPixelFormat], blend: (MTLBlendFactor, MTLBlendFactor)? = nil) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            guard let v = functions[vertex], let f = functions[fragment] else { throw Unfit.graphics(fragment) }
            d.vertexFunction = v
            d.fragmentFunction = f
            for (i, form) in formats.enumerated() {
                let c = d.colorAttachments[i]!
                c.pixelFormat = form
                if let blend {
                    c.isBlendingEnabled = true
                    c.sourceRGBBlendFactor = blend.0
                    c.sourceAlphaBlendFactor = blend.0
                    c.destinationRGBBlendFactor = blend.1
                    c.destinationAlphaBlendFactor = blend.1
                }
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        for n in ["push", "swell", "press", "settle", "burn", "copy"] { pipes[n] = try pipe("fire_full", "fire_\(n)", [.rg16Float]) }
        for n in ["glow", "blur", "light"] { pipes[n] = try pipe("fire_full", "fire_\(n)", [.rgba16Float]) }
        pipes["wood"] = try pipe("fire_full", "fire_wood", [.rgba8Unorm])
        let four = [MTLPixelFormat](repeating: .rgba8Unorm, count: 4)
        pipes["room"] = try pipe("fire_full", "fire_room", four, blend: (.blendAlpha, .oneMinusBlendAlpha))
        pipes["keep"] = try pipe("fire_full", "fire_keep", four, blend: (.blendAlpha, .oneMinusBlendAlpha))
        pipes["scene"] = try pipe("fire_screen", "fire_scene", [screen])
        pipes["spark"] = try pipe("fire_sparks", "fire_spark", [screen], blend: (.one, .oneMinusSourceColor))

        func two(_ w: Int, _ h: Int, _ f: MTLPixelFormat) throws -> Two { Two(a: try Self.canvas(device, w, h, f), b: try Self.canvas(device, w, h, f)) }
        glow = try two(160, 120, .rgba16Float)
        blur = try two(160, 120, .rgba16Float)
        light = try two(4, 1, .rgba16Float)
        wood = try Self.canvas(device, 320, 240, .rgba8Unorm)
        ears = (0..<3).compactMap { _ in device.makeBuffer(length: 256, options: .storageModeShared) }
        guard ears.count == 3 else { throw Unfit.graphics("memory") }

        guard let setup = queue.makeCommandBuffer() else { throw Unfit.graphics("commands") }
        for t in [glow.a, glow.b, blur.a, blur.b, light.a, light.b, wood] { clear(t, setup) }
        for (name, file) in [("barkTex", "bark"), ("reliefTex", "relief"), ("endTex", "end"), ("brickTex", "brick"), ("brickReliefTex", "brickrelief"), ("coalTex", "coal")] {
            surfaces[name] = try upload(try picture(file), setup)
        }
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

    private func upload(_ image: CGImage, _ cmd: MTLCommandBuffer) throws -> MTLTexture {
        let w = image.width, h = image.height
        guard let bytes = device.makeBuffer(length: w * h * 4, options: .storageModeShared),
              // The numbers in the picture just as they are, with no colour matching.
              let c = CGContext(data: bytes.contents(), width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw Unfit.graphics("memory") }
        c.interpolationQuality = .none
        c.setBlendMode(.copy)
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        d.usage = [.shaderRead]
        d.storageMode = .private
        guard let t = device.makeTexture(descriptor: d), let blit = cmd.makeBlitCommandEncoder() else { throw Unfit.graphics("memory") }
        blit.copy(from: bytes, sourceOffset: 0, sourceBytesPerRow: w * 4, sourceBytesPerImage: w * h * 4, sourceSize: MTLSize(width: w, height: h, depth: 1),
                  to: t, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.generateMipmaps(for: t)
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
            roomW = s.x
            roomH = s.y
            shown = try (0..<4).map { _ in try Self.canvas(device, roomW, roomH, .rgba8Unorm) }
            next = try (0..<4).map { _ in try Self.canvas(device, roomW, roomH, .rgba8Unorm) }
            for t in shown + next { clear(t, cmd) }
            bakeNow()
        }
        cmd.commit()
        cmd.waitUntilCompleted()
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
        frame.mood = SIMD4(1, 1, Float(popCount), 1)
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
            set(SIMD4(a.x, a.y, f.x, f.y), dt: dt, sheet: k)
            run("push", air[k].b, cmd, ["airTex": air[k].a, "flameTex": flame[k].a]); air[k].flip()
            run("swell", swell, cmd, ["airTex": air[k].a, "flameTex": flame[k].a])
            for _ in 0..<detail.rounds { run("press", push[k].b, cmd, ["pressTex": push[k].a, "swellTex": swell]); push[k].flip() }
            run("settle", air[k].b, cmd, ["airTex": air[k].a, "pressTex": push[k].a]); air[k].flip()
            run("burn", flame[k].b, cmd, ["airTex": air[k].a, "flameTex": flame[k].a, "woodTex": wood]); flame[k].flip()
        }
    }

    /// Moves the flames on by `dt` seconds of the fire's time and draws the picture into `to`. `wall` is seconds on the
    /// wall, for the slow drift that keeps anything bright off one spot of the panel.
    func draw(_ show: FireShow, dt: Double, wall: Double, to: MTLTexture, _ cmd: MTLCommandBuffer) {
        (pops, popCount) = show.fill()
        for _ in 0..<detail.parts { step(dt / Double(detail.parts), cmd) }
        let f = ["flame0Tex": flame[0].a, "flame1Tex": flame[1].a, "flame2Tex": flame[2].a]
        set(SIMD4(1 / 160, 1 / 120, 0, 0), dt: dt)
        run("glow", glow.b, cmd, f.merging(["lastTex": glow.a]) { a, _ in a }); glow.flip()
        var from = glow.a
        for i in 1...3 {
            set(SIMD4(Float(i) / 160, 0, 0, 0)); run("blur", blur.b, cmd, ["srcTex": from])
            set(SIMD4(0, Float(i) / 120, 0, 0)); run("blur", blur.a, cmd, ["srcTex": blur.b])
            from = blur.a
        }
        set(.zero, dt: dt)
        run("light", light.b, cmd, ["glowTex": glow.a, "lastTex": light.a]); light.flip()
        listen(cmd)

        set(SIMD4(1 / Float(detail.air.x), 1 / Float(detail.air.y), 1 / Float(detail.flame.x), 1 / Float(detail.flame.y)), dt: dt,
            view: SIMD3(Float(sin(wall / 97) * 0.011), Float(sin(wall / 131 + 1) * 0.011), 1.03))
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = to
        d.colorAttachments[0].loadAction = .dontCare
        d.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: d) else { return }
        fit(e, "scene", f.merging(["tintTex": shown[0], "litATex": shown[1], "litBTex": shown[2], "frontTex": shown[3], "glowTex": from, "lightTex": light.a]) { a, _ in a })
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        if popCount > 0 {
            fit(e, "spark", [:])
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6 * 20 * popCount)
        }
        e.endEncoding()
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
    /// Seconds of burning before the logs are drawn again.
    private static let again = 6.0

    private var round = 0, row = 0, fade = 0
    private var idle = true
    private var drawnAt = -1e9
    private var drawnBrand = false
    private var wasMoving = false, rough = false
    private var lastBox = SIMD4<Int>.zero
    /// Seconds of the graphics chip's time that one line of the room takes, at its slowest.
    private(set) var lineCost = 0.0

    private func bakeNow() { drawnAt = -1e9; idle = true; fade = 0 }

    private func sendPile(_ show: FireShow, _ brand: Bool, look: Float, shrink: Float) {
        let px = 2.45 * 2 * 0.290323 / (Float(roomW) * shrink), w = Float(surfaces["barkTex"]!.width)
        let fine = SIMD4<Float>(log2(px * w / 0.96), log2(px * w / 3 / 0.24), log2(px * w / 2.4) + 0.2, log2(px * w))
        pileNumbers = show.pile.fill(steps: look, fine: simd_max(fine, .zero), brand: brand)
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
        set(SIMD4(j.x, j.y, 1 / Float(wide), 1 / Float(high)))
        guard box.z > 0, box.w > 0, let e = four(next, cmd) else { return }
        e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(wide), height: Double(high), znear: 0, zfar: 1))
        e.setScissorRect(MTLScissorRect(x: box.x, y: box.y, width: box.z, height: box.w))
        fit(e, "room", surfaces)
        e.setBlendColor(red: 0, green: 0, blue: 0, alpha: 1 / Float(max(0, look) + 1))
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    /// Draws a part of `next` over `shown`, `share` of the way.
    private func keep(_ share: Float, _ box: SIMD4<Int>, _ shrink: SIMD2<Float>, _ cmd: MTLCommandBuffer) {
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
        if drawnAt < -1e8 {
            // The first picture: all of it, timed, so later strips can be cut to fit.
            sendPile(show, brand, look: detail.look, shrink: 1)
            let strip = max(8, roomH / 24)
            var took: [Double] = [], y = 0
            while y < roomH {
                guard let c = queue.makeCommandBuffer() else { return }
                roomPass(0, SIMD4(0, y, roomW, min(strip, roomH - y)), roomW, roomH, c)
                c.commit()
                c.waitUntilCompleted()
                took.append((c.gpuEndTime - c.gpuStartTime) / Double(strip))
                y += strip
            }
            // One strip can have had to wait for something else, so the slowest but one stands for the slowest.
            lineCost = took.sorted().dropLast().last ?? 0.001
            keep(1, whole, .one, cmd)
            run("wood", wood, cmd, surfaces)
            drawnAt = show.time
            drawnBrand = brand
            round = 1; row = 0; idle = false; fade = 0
            return
        }
        if show.pile.moving > 0 {
            follow(show, brand, budget, cmd)
            wasMoving = true
            rough = true
            return
        }
        if wasMoving || brand != drawnBrand || (idle && abs(show.time - drawnAt) > Self.again) {
            wasMoving = false
            sendPile(show, brand, look: detail.look, shrink: 1)
            run("wood", wood, cmd, surfaces)
            drawnAt = show.time
            drawnBrand = brand
            round = 0; row = 0; idle = false; fade = 0
        }
        if idle { return }
        if fade > 0 {
            keep(1 / Float(fade), whole, .one, cmd)
            fade -= 1
            if fade == 0 { if rough { rough = false } else { idle = true } }
            return
        }
        let lines = min(roomH - row, max(2, Int(budget / max(lineCost, 1e-7))))
        roomPass(round, SIMD4(0, row, roomW, lines), roomW, roomH, cmd)
        row += lines
        if row >= roomH {
            row = 0
            round += 1
            // What was drawn in a hurry while a log was moving gives way to the first whole look.
            if round == 1, rough { fade = Self.fadeFrames / 2 }
            if round == Self.looks { fade = Self.fadeFrames }
        }
    }

    /// Something is flying, falling or settling: the part of the room it is in is drawn afresh every frame.
    private func follow(_ show: FireShow, _ brand: Bool, _ budget: Double, _ cmd: MTLCommandBuffer) {
        idle = false
        var lo = SIMD2(9.0, 9.0), hi = SIMD2(-9.0, -9.0)
        func around(_ p: SIMD3<Double>, _ r: Double) {
            let m = Pile.seen(p), near = 2.62 / max(0.6, p.y + 2.62) * r
            lo = simd_min(lo, m - near)
            hi = simd_max(hi, m + near)
        }
        for l in show.pile.logs { for q in l.p { around(q, 0.13) } }
        around(SIMD3(-0.40, 0, 0.05), 0.10)
        around(SIMD3(0.40, 0, 0.05), 0.10)
        func across(_ v: Double) -> Int { min(roomW, max(0, Int((v + 0.76065) / 1.5213 * Double(roomW)))) }
        func up(_ v: Double) -> Int { min(roomH, max(0, Int((v + 0.0560) / 0.8557 * Double(roomH)))) }
        let box = SIMD4(min(across(lo.x), roomW - 2), min(up(lo.y), roomH - 2), max(2, across(hi.x)), max(2, up(hi.y)))
        // Where it was a moment ago has to be put right as well.
        let b = wasMoving ? SIMD4(min(box.x, lastBox.x), min(box.y, lastBox.y), max(box.z, lastBox.z), max(box.w, lastBox.w)) : box
        lastBox = box
        let w = b.z - b.x, h = b.w - b.y
        let cost = lineCost * Double(h) * Double(w) / Double(roomW)
        let shrink = cost <= budget ? 1 : max(0.30, (budget / cost).squareRoot())
        sendPile(show, brand, look: detail.look * (shrink < 1 ? 0.8 : 1), shrink: Float(shrink))
        run("wood", wood, cmd, surfaces)
        let wide = Int(Double(roomW) * shrink), high = Int(Double(roomH) * shrink)
        let x = max(0, Int(Double(b.x) * shrink) - 2), y = max(0, Int(Double(b.y) * shrink) - 2)
        roomPass(-1, SIMD4(x, y, min(wide - x, Int(Double(w) * shrink) + 5), min(high - y, Int(Double(h) * shrink) + 5)), wide, high, cmd)
        keep(1, SIMD4(b.x, b.y, w, h), SIMD2(Float(wide) / Float(roomW), Float(high) / Float(roomH)), cmd)
    }
}
