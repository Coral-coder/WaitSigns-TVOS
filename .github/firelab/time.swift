import AppKit
import Metal
#if OLD
let plain = false
#else
let plain = YuleMark.none
#endif
// How long the fire takes to be ready, and what a frame costs: the same for the old one and the new.
let art = CommandLine.arguments[1], device = MTLCreateSystemDefaultDevice()!
func picture(_ n: String) throws -> CGImage { let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(art)/\(n).jpg") as CFURL, nil)!; return CGImageSourceCreateImageAtIndex(s, 0, nil)! }
let t = Date(); func since() -> Int { Int(Date().timeIntervalSince(t) * 1000) }
let words = try Data(contentsOf: URL(fileURLWithPath: art + "/fire-shaders.json"))
#if WARM
_ = try FireKit.shared.pipes(device, .bgra8Unorm, words); print("shaders made ahead of time: \(since()) ms"); let t2 = Date()
#else
let t2 = t
#endif
func ms() -> Int { Int(Date().timeIntervalSince(t2) * 1000) }
let fire = try FireRenderer(device: device, shaders: words, widest: 1920, start: FireDetail.all[2], picture: picture); print("set up \(ms()) ms")
var show = FireShow(seed: 5), wall = 0.0
let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false); d.usage = [.renderTarget]; d.storageMode = .private; let to = device.makeTexture(descriptor: d)!
func one(_ dt: Double, _ budget: Double) -> Double { show.advance(dt, speed: 1); show.cues.removeAll(); wall += dt; let c = fire.queue.makeCommandBuffer()!
    fire.tend(show, brand: plain, budget: budget, c); fire.draw(show, dt: dt, wall: wall, to: to, c); c.commit(); c.waitUntilCompleted(); return (c.gpuEndTime - c.gpuStartTime) * 1000 }
#if OLD
for i in 0..<40 { _ = one(1.0 / 40, 0.006); if i == 0 { print("first picture \(ms()) ms, line \(Int(fire.lineCost * 1e6)) us") } }
#else
for i in 0..<18 { _ = one(1.0 / 30, 0.006); if i == 0 { print("first picture \(ms()) ms, line \(Int(fire.lineCost * 1e6)) us") } }
#endif
print("SHOWS AFTER \(ms()) ms")
func mid(_ n: Int, _ b: Double) -> String { let a = (0..<n).map { _ in one(1.0 / 60, b) }.sorted(); return String(format: "middle %.2f ms, slow tenth %.2f ms", a[n / 2], a[n * 9 / 10]) }
print("one log, nothing being redrawn: \(mid(150, 1e-9))")
print("one log, as in the app: \(mid(150, 0.0035))")
_ = show.toss(0.5, speed: 1); _ = one(1.0 / 60, 0.0035); _ = show.toss(0.9, speed: 1); print("two logs flying and landing: \(mid(60, 0.0035))"); _ = mid(120, 0.0035)
print("three logs: \(mid(150, 1e-9))")
