import AppKit
import Foundation
import Metal

// Draws the app's own fire on this Mac and checks its sums.
let art = CommandLine.arguments[1]
setvbuf(stdout, nil, _IOLBF, 0)
var bad = 0
func check(_ ok: Bool, _ what: String) { if !ok { bad += 1; print("WRONG: \(what)") } }

// The logs.
for seed in UInt64(0)..<40 {
    var p = Pile(seed: seed)
    for _ in 0..<60 { p.step(1.0 / 60) }
    check(p.burning == 1, "one to begin with")
    for n in 2...3 {
        check(p.toss(Double(seed % 5) / 4), "toss \(n)")
        for _ in 0..<300 { p.step(1.0 / 60) }
        check(p.events.filter { !$0.broke }.count == 1, "seed \(seed) landed \(p.events.count)")
        p.events.removeAll()
        check(p.moving == 0, "seed \(seed) still moving")
        check(p.burning == n, "burning")
    }
    check(!p.toss(1), "a fourth")
    for l in p.logs { for q in l.p { check(abs(q.x) < 0.62 && q.y > -0.26 && q.y < 0.27 && q.z > 0.15 && q.z < 0.60, "seed \(seed) at \(q)") } }
}
do {
    var p = Pile(seed: 9); var t = 0.0; let from = p.logs[0].age
    while !p.isOut { p.step(0.5); t += 0.5 }
    check(abs(t - 3600 * (1 - from)) < 5, "life \(t)")
    for _ in 0..<2000 { p.step(0.5) }
    check(p.logs.isEmpty, "none by itself")
}
for speed in [1.0, 0.5] {
    var s = FireShow(seed: 11); var wall = 0.0; var heard: [(Double, Float)] = []; var seen: [Int: (Double, Float)] = [:]
    for _ in 0..<3600 {
        s.advance(1.0 / 60, speed: speed); wall += 1.0 / 60
        for c in s.cues where [.tick, .pop, .snap].contains(c.noise) { heard.append((wall + c.wait, c.strength)) }
        s.cues.removeAll()
        for q in s.pops where seen[q.id] == nil { seen[q.id] = (wall - (s.time - q.due) / speed, q.strength) }
    }
    var worst = 0.0
    for (at, strength) in seen.values { worst = max(worst, heard.filter { $0.1 == strength }.map { abs($0.0 - at) }.min() ?? 9) }
    print("speed \(speed): \(seen.count) pops in a minute, furthest from its sound \(worst * 1000) ms"); check(worst < 0.005, "sync"); check(seen.count > 45, "pops")
    for seed in UInt64(0)..<12 {
        var s = FireShow(seed: seed); for _ in 0..<80 { s.advance(1.0 / 60, speed: speed) }; s.cues.removeAll()
        _ = s.toss(0.6, speed: speed); let thud = s.cues.first { $0.noise == .land }!; var wall = 0.0
        while s.pile.logs.contains(where: { !$0.down }) { s.advance(1.0 / 60, speed: speed); wall += 1.0 / 60 }
        check(abs(wall - thud.wait) < 0.02, "thud \(wall) \(thud.wait)")
    }
}
// The thumb.
do {
    func swipe(_ from: Double, _ to: Double, _ time: Double, _ dx: Double = 0) -> Double? {
        var f = FlickSense(); var got: Double?; let n = max(2, Int(time * 60))
        for i in 0...n { let q = Double(i) / Double(n); if let p = f.touch(0.1 + dx * q, from + (to - from) * q + 0.001, at: 10 + time * q) { got = p } }
        _ = f.touch(0, 0, at: 11); return got
    }
    print("flicks: quick \(String(describing: swipe(-0.6, 0.7, 0.10))) medium \(String(describing: swipe(-0.5, 0.5, 0.15))) slow \(String(describing: swipe(-0.8, 0.8, 0.5))) brush \(String(describing: swipe(-0.1, 0.25, 0.08))) down \(String(describing: swipe(0.7, -0.7, 0.1))) side \(String(describing: swipe(-0.3, 0.3, 0.1, 1.2)))")
    check(swipe(-0.6, 0.7, 0.10) != nil && swipe(-0.5, 0.5, 0.15) != nil, "flick"); check(swipe(-0.8, 0.8, 0.5) == nil && swipe(-0.1, 0.25, 0.08) == nil && swipe(0.7, -0.7, 0.1) == nil && swipe(-0.3, 0.3, 0.1, 1.2) == nil, "not a flick")
    func swing(_ peak: Double, _ time: Double) -> Double? { var s = SwingSense(); var got: Double?; for i in 0..<60 { let t = Double(i) / 60; let a = t < time ? peak * sin(.pi * t / time) : (t < 2 * time ? -peak * sin(.pi * (t - time) / time) : 0); if let p = s.move(a, at: t) { got = p } }; return got }
    print("swings: hard \(String(describing: swing(3, 0.15))) lift \(String(describing: swing(0.4, 0.4))) put down \(String(describing: swing(-0.8, 0.2)))")
    check(swing(3, 0.15) != nil && swing(0.4, 0.4) == nil && swing(-0.8, 0.2) == nil, "swing")
}
// The sound.
do {
    let m = FireMixer(); try m.load(wav: Data(contentsOf: URL(fileURLWithPath: art + "/crackle.wav")), index: Data(contentsOf: URL(fileURLWithPath: art + "/crackle.json")))
    var s = FireShow(seed: 5); let n = 735; var l = [Float](repeating: 0, count: n), r = l; var pcm: [Int16] = []; let t0 = Date()
    m.roar(0.5)
    for i in 0..<(60 * 24) {
        if i == 300 || i == 700 { _ = s.toss(0.7, speed: 1) }
        s.advance(1.0 / 60, speed: 1); for c in s.cues { m.add(c, at: Double(i + 1) / 60 + c.wait) }; s.cues.removeAll()
        m.mix(&l, &r, n, heard: Double(i) / 60); for k in 0..<n { pcm.append(Int16(l[k] * 32000)); pcm.append(Int16(r[k] * 32000)) }
    }
    print("24 s of sound took \(Date().timeIntervalSince(t0)) s, loudest \(pcm.map { abs(Int($0)) }.max()!)")
    var h = Data("RIFF".utf8); func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { h.append(contentsOf: $0) } }; func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { h.append(contentsOf: $0) } }
    u32(36 + pcm.count * 2); h.append(contentsOf: "WAVEfmt ".utf8); u32(16); u16(1); u16(2); u32(44100); u32(44100 * 4); u16(4); u16(16); h.append(contentsOf: "data".utf8); u32(pcm.count * 2)
    pcm.withUnsafeBytes { h.append(contentsOf: $0) }; try h.write(to: URL(fileURLWithPath: "sound.wav"))
}
print(bad == 0 ? "CHECKS PASS" : "\(bad) WRONG")

guard let device = MTLCreateSystemDefaultDevice() else { print("no graphics here"); exit(0) }
print("graphics: \(device.name)")
func picture(_ n: String) throws -> CGImage { let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(art)/\(n).jpg") as CFURL, nil)!; return CGImageSourceCreateImageAtIndex(s, 0, nil)! }
var t = Date(); let fire = try FireRenderer(device: device, shaders: Data(contentsOf: URL(fileURLWithPath: art + "/fire-shaders.json")), widest: 3840, start: FireDetail.all[2], picture: picture); print("ready in \(Date().timeIntervalSince(t)) s")
var show = FireShow(seed: 5), wall = 0.0
func canvas(_ m: MTLStorageMode) -> MTLTexture { let s = fire.size(of: fire.detail); let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: s.x, height: s.y, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = m; return device.makeTexture(descriptor: d)! }
var to = canvas(.private); var times: [Double] = []
func run(_ n: Int, speed: Double = 1, brand: Bool = false, budget: Double = 0.02, each: ((Int) -> Void)? = nil) {
    for i in 0..<n { show.advance(1.0 / 60, speed: speed); show.cues.removeAll(); wall += 1.0 / 60; let c = fire.queue.makeCommandBuffer()!
        fire.tend(show, brand: brand, budget: budget, c); fire.draw(show, dt: speed / 60, wall: wall, to: to, c); c.commit(); c.waitUntilCompleted()
        if let e = c.error { print("ERROR \(e)") }; times.append(c.gpuEndTime - c.gpuStartTime); each?(i) }
}
/// The room as it stands, drawn whole however slow this machine's graphics are.
func settle(brand: Bool = false) { let t = times; for i in 0..<480 { run(1, brand: brand, budget: 0.8); if i > 40, show.pile.moving == 0 { break } }; run(50, brand: brand, budget: 0.8); times = t }
func save(_ name: String) {
    let w = to.width, h = to.height, b = device.makeBuffer(length: w * h * 4)!, c = fire.queue.makeCommandBuffer()!, e = c.makeBlitCommandEncoder()!
    e.copy(from: to, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
    e.endEncoding(); c.commit(); c.waitUntilCompleted()
    let g = CGContext(data: b.contents(), width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    try! NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: URL(fileURLWithPath: name + ".jpg"))
}
func say(_ w: String) { let s = times.sorted(); print("\(w): middle \(s[s.count / 2] * 1000) ms, worst \(s.last! * 1000) ms, line \(fire.lineCost * 1e6) us, strength \(fire.strength), logs \(show.pile.logs.map { ($0.age * 100).rounded() / 100 })"); times = [] }
run(120); say("one log"); settle(); save("1-one")
_ = show.toss(0.6, speed: 1); run(24); save("2-flying"); run(10); save("3-landed"); say("throwing"); run(110)
_ = show.toss(0.9, speed: 1); run(90); say("three logs"); settle(); save("4-three")
run(24) { i in if i % 4 == 0 { save("5-motion-\(i / 4)") } }
for (name, minutes) in [("6-quarter", 15.0), ("7-half", 18.0), ("8-late", 14.0), ("9-coals", 16.0)] { show.advance(minutes * 60, speed: 1); show.cues.removeAll(); run(60); say(name); settle(); save(name) }
show = FireShow(seed: 8); run(60, brand: true); say("brand"); settle(brand: true); save("a-brand")
for k in [0, 5] { try fire.use(FireDetail.all[k]); to = canvas(.private); run(90); say("level \(k)"); settle(); save("b-level-\(k)") }

print("done")
