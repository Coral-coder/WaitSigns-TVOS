import AVFoundation
import AppKit
import Metal
import simd
// Films how a new fire comes together, for the yule log to show until the fire itself can be drawn: hearth-bricks.jpg, the bricks
// alone; hearth-rack.jpg, with the rack and its cold coals; and falls-N.mp4 for each of Pile.openings: a log falls into the rack,
// warms, and its embers start to glow, up to the very picture the live fire begins with; then, for a fire that can't be drawn yet,
// its flames come. burns-N.mp4 goes on from there, round and round without a seam. Everything is drawn by the app's own code.
//   film ART OUT, on a Mac. Build it as main.swift with Pile, FireShow, FireMixer, FirePlaces, TossReader and FireRenderer with every
// "private" taken out; ART is TV/Fire/Art with fire-mac.metallib in it, the words of fire-shaders.json compiled for macOS. Film it
// again whenever the shaders, the opening pictures or how a fire begins change. FireCover.lands, embers and burns are when the log
// lands, the embers are there, and the film ends.
setvbuf(stdout, nil, _IOLBF, 0)
let art = CommandLine.arguments[1], out = CommandLine.arguments[2], device = MTLCreateSystemDefaultDevice()!, began = Date()
func note(_ s: String) { print(String(format: "%6.1f ", Date().timeIntervalSince(began)) + s) }
func picture(_ n: String) throws -> CGImage { guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(art)/\(n).jpg") as CFURL, nil) else { throw FireRenderer.Unfit.graphics(n) }; return CGImageSourceCreateImageAtIndex(s, 0, nil)! }
let W = 1920, H = 1080, bytes = W * H * 4
func canvas() throws -> MTLTexture { try FireRenderer.canvas(device, W, H, .rgba8Unorm) }
let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false); td.usage = .renderTarget; td.storageMode = .private
let to = device.makeTexture(descriptor: td)!, back = device.makeBuffer(length: bytes, options: .storageModeShared)!

func write(_ name: String) throws {
    let c = CGContext(data: back.contents(), width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: URL(fileURLWithPath: "\(out)/\(name).jpg"))
}

/// A film of what is in `back`, frame by frame. The numbers are the screen's own: said to be sRGB, so nothing is matched to anything.
final class Film {
    let writer: AVAssetWriter, input: AVAssetWriterInput, feed: AVAssetWriterInputPixelBufferAdaptor
    var count = 0
    init(_ name: String) throws {
        let url = URL(fileURLWithPath: "\(out)/\(name).mp4"); try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4); writer.shouldOptimizeForNetworkUse = true
        let colour: [String: Any] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        let how: [String: Any] = [AVVideoAverageBitRateKey: 8_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoExpectedSourceFrameRateKey: 60, AVVideoMaxKeyFrameIntervalKey: 60]
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H, AVVideoColorPropertiesKey: colour, AVVideoCompressionPropertiesKey: how])
        input.expectsMediaDataInRealTime = false
        feed = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
    }
    func put() {
        while !input.isReadyForMoreMediaData { usleep(500) }
        var made: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, feed.pixelBufferPool!, &made); let b = made!
        CVBufferSetAttachment(b, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(b, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
        CVBufferSetAttachment(b, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVPixelBufferLockBaseAddress(b, []); let q = CVPixelBufferGetBaseAddress(b)!, row = CVPixelBufferGetBytesPerRow(b)
        for y in 0..<H { memcpy(q + y * row, back.contents() + y * W * 4, W * 4) }
        CVPixelBufferUnlockBaseAddress(b, [])
        _ = feed.append(b, withPresentationTime: CMTime(value: CMTimeValue(count), timescale: 60)); count += 1
    }
    func end() -> Bool { input.markAsFinished(); let s = DispatchSemaphore(value: 0); writer.finishWriting { s.signal() }; s.wait(); return writer.status == .completed }
}

/// Seconds into the film: the still rack, the fall, the bounces; then the log warms.
let still = 0.2, land = 0.604, warmAt = 1.3, end = 6.6
/// How high one end of the log is, `t` seconds in, that falls from `from` metres; and it bounces twice, a little.
func high(_ t: Double, _ from: Double) -> Double {
    let g = 9.8, lands = land + ((2 * from / g).squareRoot() - (2 * 0.8 / g).squareRoot())
    if t < lands { let f = max(0, t - (lands - (2 * from / g).squareRoot())); return from - 0.5 * g * f * f }
    var v = 0.80, at = t - lands
    for _ in 0..<3 { let long = 2 * v / g; if at < long { return v * at - 0.5 * g * at * at }; at -= long; v *= 0.33 }
    return 0
}

for n in 0..<Pile.openings.count {
    let show = FireShow(seed: UInt64(n))
    let fire = try FireRenderer(device: device, shaders: URL(fileURLWithPath: art + "/fire-shaders.json"), compiled: URL(fileURLWithPath: art + "/fire-mac.metallib"), widest: W, start: FireDetail.all[2], picture: picture)
    try fire.kindle(show, frames: 1)
    while fire.pipes["room"] == nil { usleep(5000); fire.pipes["room"] = try FireKit.shared.room() }
    func copy(_ a: [MTLTexture], _ b: [MTLTexture]) { let c = fire.queue.makeCommandBuffer()!, e = c.makeBlitCommandEncoder()!; for i in 0..<4 { e.copy(from: a[i], to: b[i]) }; e.endEncoding(); c.commit(); c.waitUntilCompleted() }
    func new() throws -> [MTLTexture] { try (0..<4).map { _ in try canvas() } }
    /// Draws the part `box` of the room into `next`, one look after the other, each with the numbers that `numbers` gives for it.
    func draw(_ box: SIMD4<Int>, _ numbers: (Int) -> [SIMD4<Float>]) {
        for look in 0..<6 {
            fire.pileNumbers = numbers(look)
            var y = 0
            while y < box.w { let c = fire.queue.makeCommandBuffer()!, h = min(180, box.w - y); fire.roomPass(look, SIMD4(box.x, box.y + y, box.z, h), W, H, c); c.commit(); c.waitUntilCompleted(); if c.status == .error { note("ERROR \(String(describing: c.error))") }; y += h }
        }
    }
    func plain(_ age: Double, _ warm: Double) -> [SIMD4<Float>] { fire.sendPile(show, false, look: fire.detail.look, shrink: 1, age: age, warm: warm); return fire.pileNumbers }
    func room(_ numbers: [SIMD4<Float>]) throws -> [MTLTexture] { draw(fire.whole) { _ in numbers }; let t = try new(); copy(fire.next, t); return t }
    func shoot() { fire.held = true; live() }
    func live() { let c = fire.queue.makeCommandBuffer()!; fire.draw(show, dt: 1.0 / 60, wall: 0, to: to, c); let e = c.makeBlitCommandEncoder()!
        e.copy(from: to, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: W, height: H, depth: 1), to: back, destinationOffset: 0, destinationBytesPerRow: W * 4, destinationBytesPerImage: bytes); e.endEncoding(); c.commit(); c.waitUntilCompleted() }

    let last = try new(); copy(fire.shown, last)
    let cold = plain(0, 0); var none = cold; none[0].w = 0
    let rack = try room(none)
    fire.emberShare = 0
    if n == 0 {
        copy(rack, fire.shown); shoot(); try write("hearth-rack")
        // The bricks alone: the same shader with the rack, the coals and the ash taken out of it.
        var words = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: art + "/fire-shaders.json")))["fire_room"]!
        for (f, v) in [("grateShape", "9.0"), ("heap", "0.0"), ("ashOn", "0.0")] {
            let r = try NSRegularExpression(pattern: "\nfloat \(f)\\([^\n]*\\)\n\\{"), m = r.firstMatch(in: words, range: NSRange(words.startIndex..., in: words))!, at = Range(m.range, in: words)!
            words.replaceSubrange(at, with: words[at] + "\n    if (true) { return \(v); }")
        }
        let o = MTLCompileOptions(); o.languageVersion = .version2_3
        let d = MTLRenderPipelineDescriptor(); d.vertexFunction = try device.makeLibrary(URL: URL(fileURLWithPath: art + "/fire-mac.metallib")).makeFunction(name: "fire_full"); d.fragmentFunction = try device.makeLibrary(source: words, options: o).makeFunction(name: "fire_room")
        for i in 0..<4 { let c = d.colorAttachments[i]!; c.pixelFormat = .rgba8Unorm; c.isBlendingEnabled = true; c.sourceRGBBlendFactor = .blendAlpha; c.sourceAlphaBlendFactor = .blendAlpha; c.destinationRGBBlendFactor = .oneMinusBlendAlpha; c.destinationAlphaBlendFactor = .oneMinusBlendAlpha }
        let whole = fire.pipes["room"]; fire.pipes["room"] = try device.makeRenderPipelineState(descriptor: d)
        var bare = none; bare[24] = SIMD4(0, 0, 0, bare[24].w)
        copy(try room(bare), fire.shown); shoot(); try write("hearth-bricks"); fire.pipes["room"] = whole
        note("pictures")
    }
    // How far it has warmed: the log's age and the heat of the coals.
    let stages = try [(0.0, 0.0), (0.012, 0.25), (0.030, 0.5), (0.065, 0.8)].map { try room(plain($0.0, $0.1)) } + [last]
    note("rooms")
    let film = try Film("falls-\(n)"), a0 = cold[0], b0 = cold[6]
    func pose(_ t: Double) -> [SIMD4<Float>] {
        var p = cold; let left = land - t, u = max(0, t - land)
        let mid = (SIMD3<Double>(Double(a0.x), Double(a0.y), Double(a0.z)) + SIMD3(Double(b0.x), Double(b0.y), Double(b0.z))) / 2, half = SIMD3<Double>(Double(b0.x), Double(b0.y), Double(b0.z)) - mid
        let turn = left > 0 ? -0.30 * left : 0, h = SIMD3(half.x * cos(turn) - half.y * sin(turn), half.x * sin(turn) + half.y * cos(turn), half.z)
        var a = mid - h, b = mid + h; a.z += high(t, 0.92); b.z += high(t, 0.80)
        let c = (a + b) / 2, d = normalize(b - a) * length(half); a = c - d; b = c + d
        p[0] = SIMD4(Float(a.x), Float(a.y), Float(a.z), a0.w); p[6] = SIMD4(Float(b.x), Float(b.y), Float(b.z), b0.w)
        let roll = atan2(Double(cold[18].y), Double(cold[18].x)) + (left > 0 ? 0.9 * left : -0.05 * sin(u * 26) * exp(-u * 8))
        p[18].x = Float(cos(roll)); p[18].y = Float(sin(roll)); return p
    }
    for i in 0..<Int(end * 60) {
        let t = Double(i) / 60
        if t <= still { copy(rack, fire.shown); fire.emberShare = 0 } else if t < 1.0 {
            // Falling: only where it is, and what it darkens, is drawn afresh; the looks are spread over the time a shutter is open.
            copy(rack, fire.next)
            let p = pose(t), pad = 0.20, ends = [p[0], p[6]].map { SIMD3(Double($0.x), Double($0.y), Double($0.z)) }.map { Pile.seen($0) }
            let lo = simd_min(ends[0], ends[1]) - pad, hi = simd_max(ends[0], ends[1]) + pad
            let b = fire.inPoints(SIMD2(lo.x, min(lo.y, 0.02)), hi)
            draw(SIMD4(b.x, b.y, b.z - b.x, b.w - b.y)) { pose(t + Double($0) / 6 / 110) }
            copy(fire.next, fire.shown)
        } else if t < warmAt { copy(stages[0], fire.shown) } else {
            let s = min(1, (t - warmAt) / (end - 0.25 - warmAt)), at = min(3.999, 4 * s), k = Int(at), f = at - Double(k)
            fire.emberShare = Float(ease(0.1, 1, s))
            let c = fire.queue.makeCommandBuffer()!; fire.keep(1, fire.whole, .one, from: stages[k], c); fire.keep(Float(s == 1 ? 1 : f), fire.whole, .one, from: stages[k + 1], c); c.commit(); c.waitUntilCompleted()
        }
        shoot(); film.put()
        if [0, 24, 30, 36, 39, 44, 60, 150, 250, 395].contains(i) { try write("look-\(n)-\(i)") }
    }
    // The flames come just as they do in the app, but for its pops.
    fire.held = false
    while fire.isRising || film.count % 60 != 0 { live(); film.put(); if [420, 480, 540, 660, 840].contains(film.count) { try write("rise-\(n)-\(film.count)") } }
    // The first of what goes round and round is the last of this one, so that they join.
    let OVER = 45, LOOP = 300; var first: [[UInt8]] = []
    let p = back.contents().assumingMemoryBound(to: UInt8.self)
    for _ in 0..<OVER { live(); film.put(); first.append(Array(UnsafeBufferPointer(start: p, count: bytes))) }
    note("falls-\(n): \(film.count) frames, \(Double(film.count) / 60) s, \(film.end()), strength \(fire.strength)")
    let round = try Film("burns-\(n)")
    for i in OVER..<LOOP + OVER {
        live()
        if i >= LOOP {
            let k = i - LOOP, share = Int32(256 * (k + 1) / (OVER + 1))
            first[k].withUnsafeBufferPointer { f in for j in 0..<bytes { p[j] = UInt8((Int32(p[j]) * (256 - share) + Int32(f[j]) * share + 128) >> 8) } }
        }
        round.put()
    }
    note("burns-\(n): \(round.count) frames, \(round.end())")
}
