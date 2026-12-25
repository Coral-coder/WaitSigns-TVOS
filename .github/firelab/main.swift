import AppKit
import Foundation
import Metal
import simd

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
    func path(_ p: [(Double, Double, Double)], lift: Bool = true) -> [Move] {
        var f = FlickSense(); var got: [Move] = []; var t = 10.0
        for k in 1..<p.count { let a = p[k - 1], b = p[k], n = max(1, Int(b.2 * 60)); for i in (k == 1 ? 0 : 1)...n { let q = Double(i) / Double(n); if let m = f.touch(a.0 + (b.0 - a.0) * q + 0.001, a.1 + (b.1 - a.1) * q + 0.001, at: t + b.2 * q) { got.append(m) } }; t += b.2 }
        if lift, let m = f.touch(0, 0, at: t + 0.01) { got.append(m) }; return got
    }
    func kinds(_ m: [Move]) -> String { m.map { switch $0 { case .toss: "up"; case .poke(let w): w < 0 ? "left" : "right"; case .settle: "down" } }.joined(separator: "+") }
    let tries: [(String, [(Double, Double, Double)], String)] = [
        ("quick flick up", [(0.1, -0.6, 0), (0.1, 0.7, 0.10)], "up"), ("flick up", [(0.1, -0.5, 0), (0.1, 0.5, 0.15)], "up"), ("flick up on a slant", [(-0.2, -0.6, 0), (0.3, 0.7, 0.10)], "up"),
        ("slow slide up", [(0.1, -0.8, 0), (0.1, 0.8, 0.5)], ""), ("brush", [(0.1, -0.1, 0), (0.1, 0.25, 0.08)], ""),
        ("swipe right", [(-0.6, 0, 0), (0.6, 0.1, 0.12)], "right"), ("swipe left", [(0.6, 0.1, 0), (-0.6, -0.1, 0.12)], "left"), ("slow slide sideways", [(-0.8, 0, 0), (0.8, 0, 0.6)], ""),
        ("swipe down", [(0, 0.7, 0), (0, -0.7, 0.12)], "down"), ("slow slide down", [(0, 0.8, 0), (0, -0.8, 0.6)], ""),
        ("wound up down, then flicked up", [(0, 0.6, 0), (0, -0.7, 0.10), (0, 0.7, 0.10)], "up"), ("up and back down", [(0, -0.6, 0), (0, 0.7, 0.10), (0, -0.7, 0.10)], "up"),
        ("right and back", [(-0.6, 0, 0), (0.6, 0, 0.12), (-0.6, 0, 0.12)], "right"), ("corner to corner", [(-0.6, -0.6, 0), (0.6, 0.6, 0.12)], ""),
    ]
    for (name, p, want) in tries { let got = kinds(path(p)); print("thumb, \(name): \(got.isEmpty ? "nothing" : got)"); check(got == want, "\(name) gave \(got), not \(want)") }
    func swing(_ peak: Double, _ time: Double) -> Double? { var s = SwingSense(); var got: Double?; for i in 0..<60 { let t = Double(i) / 60; let a = t < time ? peak * sin(.pi * t / time) : (t < 2 * time ? -peak * sin(.pi * (t - time) / time) : 0); if let p = s.move(a, at: t) { got = p } }; return got }
    print("swings: hard \(String(describing: swing(3, 0.15))) lift \(String(describing: swing(0.4, 0.4))) put down \(String(describing: swing(-0.8, 0.2)))")
    check(swing(3, 0.15) != nil && swing(0.4, 0.4) == nil && swing(-0.8, 0.2) == nil, "swing")
}
// The poker, and where the pops come from.
do {
    for seed in UInt64(0)..<30 {
        var s = FireShow(seed: seed); for _ in 0..<60 { s.advance(1.0 / 60, speed: 1) }
        _ = s.toss(0.5, speed: 1); for _ in 0..<200 { s.advance(1.0 / 60, speed: 1) }; _ = s.toss(0.5, speed: 1); for _ in 0..<320 { s.advance(1.0 / 60, speed: 1) }
        s.cues.removeAll(); check(s.pile.moving == 0, "still before the poke")
        let before = s.pile.logs.map { $0.p[1] }
        for k in 0..<3 {
            check(k == 2 ? s.settle() : s.poke(k == 0 ? -1 : 1), "poker takes it"); check(!s.poke(1) && !s.settle(), "one thing at a time")
            var n = 0; for _ in 0..<420 { s.advance(1.0 / 60, speed: 1); n += s.cues.count; s.cues.removeAll() }
            check(n >= 9, "seed \(seed) crackles \(n)"); check(s.pile.moving == 0, "seed \(seed) at rest after \(k)")
            for l in s.pile.logs { for q in l.p { check(abs(q.x) < 0.62 && q.y > -0.27 && q.y < 0.28 && q.z > 0.15 && q.z < 0.60, "seed \(seed) after \(k) at \(q)") } }
        }
        let moved = zip(before, s.pile.logs.map { $0.p[1] }).map { simd_length($0 - $1) }; if seed < 4 { print("poked left, right and settled: moved \(moved.map { Int($0 * 1000) }) mm") }
    }
    // A fresh log makes no pops of its own until it has caught.
    var s = FireShow(seed: 3); s.advance(1, speed: 1); _ = s.toss(0.5, speed: 1); var t = 0.0; var from: [Double] = []
    while t < 900 { s.advance(0.05, speed: 1); s.cues.removeAll(); t += 0.05; if from.isEmpty, let l = s.pile.logs.last, Pile.since(l, 0, 1) > 0.006 { from.append(t) } }
    print("a log on a burning one first pops after \(from.first ?? -1) s")
    // All burnt away: ash over the embers, then the poker.
    s = FireShow(seed: 6); s.advance(3700, speed: 1); s.advance(300, speed: 1); s.cues.removeAll(); let c = s.pile.cover, h = s.pile.heat
    check(s.pile.logs.isEmpty && c == 1, "ash over the embers \(c)"); check(!s.poke(1), "nothing to poke"); check(s.settle(), "rakes")
    for _ in 0..<300 { s.advance(1.0 / 60, speed: 1) }
    print("raked: ash \(c) to \(s.pile.cover), heat \(h) to \(s.pile.heat), heaped \(s.pile.heaped)"); check(s.pile.cover < 0.05 && s.pile.heaped > 0.95 && s.pile.heat > 0.6, "raked")
    _ = s.toss(0.4, speed: 1); t = 0; var caught = -1.0; while t < 900 { s.advance(0.1, speed: 1); s.cues.removeAll(); t += 0.1; if caught < 0, Pile.since(s.pile.logs[0], 0, 1) > 0 { caught = t } }
    print("a log on the embers catches after \(caught) s; at 15 minutes it is \(s.pile.logs[0].age) through"); check(caught > 10 && caught < 120, "slowly")
}
// The time of year.
do {
    func on(_ y: Int, _ m: Int, _ d: Int) -> Bool { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return YuleSeason.isOn(c.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!) }
    for (y, d) in [(2025, 27), (2026, 26), (2027, 25), (2028, 23), (2029, 22), (2030, 28)] { check(on(y, 11, d) && !on(y, 11, d - 1), "Thanksgiving \(y)") }
    check(on(2026, 12, 1) && on(2026, 12, 31) && !on(2027, 1, 1) && !on(2026, 10, 31) && on(2026, 11, 30), "season")
}
// A picture made into a silhouette.
do {
    func draw(_ back: CGColor?, _ ink: CGColor) -> CGImage {
        let c = CGContext(data: nil, width: 900, height: 700, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if let back { c.setFillColor(back); c.fill(CGRect(x: 0, y: 0, width: 900, height: 700)) }
        c.setFillColor(ink); c.fill(CGRect(x: 300, y: 100, width: 60, height: 400)); c.fill(CGRect(x: 300, y: 440, width: 250, height: 60)); c.fillEllipse(in: CGRect(x: 420, y: 120, width: 140, height: 140)); return c.makeImage()!
    }
    func file(_ i: CGImage, _ type: NSBitmapImageRep.FileType) -> Data { NSBitmapImageRep(cgImage: i).representation(using: type, properties: [:])! }
    let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1), white = CGColor(red: 1, green: 1, blue: 1, alpha: 1), red = CGColor(red: 0.7, green: 0.1, blue: 0.1, alpha: 1)
    var made: [(String, Data?)] = [("clear", Silhouette.make(from: file(draw(nil, black), .png))), ("on-white", Silhouette.make(from: file(draw(white, black), .jpeg))), ("on-black", Silhouette.make(from: file(draw(black, white), .jpeg))), ("red-on-white", Silhouette.make(from: file(draw(white, red), .jpeg)))]
    let first = made[0].1
    for (n, d) in made { check(d != nil && YuleStamp.keep(d!), "silhouette \(n)"); print("silhouette \(n): \(d?.count ?? 0) bytes") }
    check(Silhouette.make(from: file(draw(white, white), .png)) == nil, "blank has none"); check(Silhouette.make(from: Data("no".utf8)) == nil && !YuleStamp.keep(Data("no".utf8)), "no picture")
    let photos = (FileManager.default.enumerator(atPath: "/Library/User Pictures")?.compactMap { $0 as? String } ?? []).filter { $0.lowercased().hasSuffix("heic") || $0.hasSuffix("tif") || $0.hasSuffix("jpg") }.sorted()
    print("photos on this Mac: \(photos.count)")
    for (k, p) in photos.filter({ $0.contains("Animals") || $0.contains("Flowers") }).prefix(8).enumerated() { let t0 = Date(); if let d = try? Data(contentsOf: URL(fileURLWithPath: "/Library/User Pictures/" + p)) { let s = Silhouette.make(from: d); made.append(("photo-\(k)", s)); print("photo \(k) \(p): \(s?.count ?? 0) bytes in \(Date().timeIntervalSince(t0)) s"); if let i = NSBitmapImageRep(data: d) { try? i.representation(using: .jpeg, properties: [.compressionFactor: 0.6])!.write(to: URL(fileURLWithPath: "shape-photo-\(k)-from.jpg")) } } }
    for (n, d) in made { if let d { try d.write(to: URL(fileURLWithPath: "shape-\(n).png")) } }
    YuleStamp.remove(); check(YuleStamp.id.isEmpty && YuleStamp.picture() == nil, "removed"); check(YuleStamp.keep(first!) && YuleStamp.id == YuleStamp.name(first!), "kept")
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
for n in ["26", "27"] { let all = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: art + "/../../../.github/firelab/trees/\(n).json"))); var no = 0; for (name, words) in all { do { _ = try device.makeLibrary(source: words, options: nil) } catch { no += 1; print("WRONG: \(n) \(name) \(error)") } }; print("\(n): \(all.count) shaders, \(no) that don't compile") }
func picture(_ n: String) throws -> CGImage { let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(art)/\(n).jpg") as CFURL, nil)!; return CGImageSourceCreateImageAtIndex(s, 0, nil)! }
var t = Date(); let fire = try FireRenderer(device: device, shaders: Data(contentsOf: URL(fileURLWithPath: art + "/fire-shaders.json")), widest: 3840, start: FireDetail.all[2], picture: picture); print("ready in \(Date().timeIntervalSince(t)) s")
var show = FireShow(seed: 5), wall = 0.0
func canvas(_ m: MTLStorageMode) -> MTLTexture { let s = fire.size(of: fire.detail); let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: s.x, height: s.y, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = m; return device.makeTexture(descriptor: d)! }
var to = canvas(.private); var times: [Double] = []
func run(_ n: Int, speed: Double = 1, brand: YuleMark = .none, budget: Double = 0.02, each: ((Int) -> Void)? = nil) {
    for i in 0..<n { show.advance(1.0 / 60, speed: speed); show.cues.removeAll(); wall += 1.0 / 60; let c = fire.queue.makeCommandBuffer()!
        fire.tend(show, brand: brand, budget: budget, c); fire.draw(show, dt: speed / 60, wall: wall, to: to, c); c.commit(); c.waitUntilCompleted()
        if let e = c.error { print("ERROR \(e)") }; times.append(c.gpuEndTime - c.gpuStartTime); each?(i) }
}
/// The room as it stands, drawn whole however slow this machine's graphics are.
func settle(brand: YuleMark = .none) { let t = times; for i in 0..<240 { run(1, brand: brand, budget: 0.8); if i > 40, show.pile.moving == 0 { break } }; run(50, brand: brand, budget: 0.8); times = t }
func save(_ name: String) {
    let w = to.width, h = to.height, b = device.makeBuffer(length: w * h * 4)!, c = fire.queue.makeCommandBuffer()!, e = c.makeBlitCommandEncoder()!
    e.copy(from: to, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
    e.endEncoding(); c.commit(); c.waitUntilCompleted()
    let g = CGContext(data: b.contents(), width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    try! NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.9])!.write(to: URL(fileURLWithPath: name + ".jpg"))
}
func say(_ w: String) { let s = times.sorted(); print("\(w): middle \(s[s.count / 2] * 1000) ms, worst \(s.last! * 1000) ms, line \(fire.lineCost * 1e6) us, strength \(fire.strength), logs \(show.pile.logs.map { ($0.age * 100).rounded() / 100 })"); times = [] }
run(60); settle(); save("1-start"); say("one log")
_ = show.toss(0.6, speed: 1); run(24); save("2-flying"); say("in flight"); var falls = 0; while show.pile.moving > 0 { run(1, budget: 0.0035); falls += 1 }; var sharp = 0; while fire.isBusy, sharp < 900 { run(1, budget: 0.0035); sharp += 1 }; print("landed after \(falls) frames, sharp again \(sharp) frames later"); save("2-landed"); say("getting sharp"); show.poke(-1); run(28); save("3-poke"); run(60)
_ = show.toss(0.9, speed: 1); run(90); settle(); save("4-three-new"); show.advance(420, speed: 1); show.cues.removeAll(); settle(); run(60); save("5-three-burning"); say("three logs")
show.settle(); run(30); save("6-settle"); run(60)
for (name, minutes) in [("7-half", 18.0), ("8-late", 14.0)] { show.advance(minutes * 60, speed: 1); show.cues.removeAll(); settle(); run(40); save(name) }
show.advance(3000, speed: 1); show.cues.removeAll(); settle(); save("9-ash"); show.settle(); run(100); save("a-rake"); run(170); save("b-heap")
_ = show.toss(0.4, speed: 1); run(100); settle(); save("c-fresh-on-embers"); show.advance(60, speed: 1); show.cues.removeAll(); settle(); run(40); save("d-catching"); show.advance(400, speed: 1); show.cues.removeAll(); settle(); run(40); save("e-caught")
show = FireShow(seed: 5); run(200); settle(brand: .drawn); save("g-triangles"); _ = show.toss(0.4, speed: 1); run(200); settle(brand: .drawn); save("h-both"); settle(brand: .own(YuleStamp.id)); save("i-own")
try fire.use(FireDetail.all[0]); to = canvas(.private); settle(); save("f-4k"); say("4K")

print("done")
