import AppKit
import Foundation
import Metal
import simd
let art = CommandLine.arguments[1]; setvbuf(stdout, nil, _IOLBF, 0)
let device = MTLCreateSystemDefaultDevice()!
func picture(_ n: String) throws -> CGImage { guard blind == false || !n.hasPrefix("opening"), let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(art)/\(n).jpg") as CFURL, nil) else { throw FireRenderer.Unfit.graphics(n) }; return CGImageSourceCreateImageAtIndex(s, 0, nil)! }
var blind = false; let t = Date(); func ms() -> Int { Int(Date().timeIntervalSince(t) * 1000) }
func make() throws -> FireRenderer { try FireRenderer(device: device, shaders: URL(fileURLWithPath: art + "/fire-shaders.json"), compiled: URL(fileURLWithPath: art + "/fire-mac.metallib"), widest: 1920, start: FireDetail.all[2], picture: picture) }
let fire = try make(); print("set up \(ms()) ms")
var show = FireShow(seed: 5), wall = 0.0
try fire.kindle(show, frames: 1); print("first picture \(ms()) ms")
try fire.kindle(show, frames: 23); let q = Date(); fire.ready(show) { false }; print("logs priced in \(Int(Date().timeIntervalSince(q) * 1000)) ms"); print("READY AFTER \(ms()) ms, all of it before it is opened")
let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false); d.usage = [.renderTarget]; d.storageMode = .private; let to = device.makeTexture(descriptor: d)!
func one(_ f: FireRenderer, _ dt: Double, _ budget: Double) -> Double { show.advance(dt, speed: 1); show.cues.removeAll(); wall += dt; let c = f.queue.makeCommandBuffer()!
    f.tend(show, brand: false, budget: budget, c); f.draw(show, dt: dt, wall: wall, to: to, c); c.commit(); c.waitUntilCompleted(); return (c.gpuEndTime - c.gpuStartTime) * 1000 }
let u = Date(); _ = one(fire, 1.0 / 60, 0.0035); print("OPENED: the fire shows after \(Int(Date().timeIntervalSince(u) * 1000)) ms")
while !(try fire.canMove()) { _ = one(fire, 1.0 / 60, 0.0035); usleep(4000) }; print("logs can be thrown \(ms()) ms after the very start, line \(Int(fire.lineCost * 1e6)) us")
func mid(_ n: Int, _ b: Double) -> String { let a = (0..<n).map { _ in one(fire, 1.0 / 60, b) }.sorted(); return String(format: "middle %.2f ms, slow tenth %.2f ms, worst %.2f", a[n / 2], a[n * 9 / 10], a[n - 1]) }
print("one log, as in the app: \(mid(150, 0.0035))"); show.advance(8, speed: 1); show.cues.removeAll(); print("while the room is drawn again: \(mid(200, 0.0035))")
let v = Date(); try fire.use(FireDetail.all[5]); print("to a lighter picture in \(Int(Date().timeIntervalSince(v) * 1000)) ms"); print("there: \(mid(60, 0.007))"); try fire.use(FireDetail.all[2]); print("and back: \(mid(60, 0.0035))")
// The opening picture beside the same room drawn here.
func room(_ f: FireRenderer) -> [[UInt8]] { f.shown.map { x in let n = x.width * x.height * 4, b = device.makeBuffer(length: n)!, c = f.queue.makeCommandBuffer()!, e = c.makeBlitCommandEncoder()!; e.copy(from: x, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: x.width, height: x.height, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: x.width * 4, destinationBytesPerImage: n); e.endEncoding(); c.commit(); c.waitUntilCompleted(); return Array(UnsafeBufferPointer(start: b.contents().assumingMemoryBound(to: UInt8.self), count: n)) } }
for k in 0..<3 { show = FireShow(seed: UInt64(k)); let a = try make(), b = try make(); blind = false; try a.kindle(show, frames: 1); blind = true; try b.kindle(show, frames: 1); for _ in 0..<60 { let c = b.queue.makeCommandBuffer()!; b.tend(show, brand: false, budget: 0.8, c); c.commit(); c.waitUntilCompleted() }; blind = false
    let x = room(a), y = room(b); print("opening \(k) beside the room drawn here, mean difference of 255: " + (0..<4).map { i in String(format: "%.2f", zip(x[i], y[i]).reduce(0.0) { $0 + Double(abs(Int($1.0) - Int($1.1))) } / Double(x[i].count)) }.joined(separator: " ")) }
