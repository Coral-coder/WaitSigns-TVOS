import AppKit
import Foundation
import Metal
import simd
// The fire worked just as the app works it, frame by frame, as fast as it goes: long.swift ART LIB LEVEL FROM TO TOSS
let A = CommandLine.arguments, art = A[1]; setvbuf(stdout, nil, _IOLBF, 0)
let device = MTLCreateSystemDefaultDevice()!
func picture(_ n: String) throws -> CGImage { guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(art)/\(n).jpg") as CFURL, nil) else { throw FireRenderer.Unfit.graphics(n) }; return CGImageSourceCreateImageAtIndex(s, 0, nil)! }
let level = Int(A[3])!, from = Double(A[4])!, until = Double(A[5])!, every = Double(A[6])!
let fire = try FireRenderer(device: device, shaders: URL(fileURLWithPath: art + "/fire-shaders.json"), compiled: URL(fileURLWithPath: A[2]), widest: 1920, start: FireDetail.all[level], picture: picture)
var show = FireShow(seed: 5)
let s = fire.size(of: fire.detail), d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: s.x, height: s.y, mipmapped: false); d.usage = [.renderTarget]; d.storageMode = .private; let to = device.makeTexture(descriptor: d)!
try fire.kindle(show, frames: 24); fire.ready(show, hurry: { false }); fire.held = false
Slower.on = A.count > 7 ? Int(A[7])! : 1
func plainJob(_ q: MTLCommandQueue, _ name: String) { let c = q.makeCommandBuffer()!; let r = MTLRenderPassDescriptor(); r.colorAttachments[0].texture = to; r.colorAttachments[0].loadAction = .clear; r.colorAttachments[0].storeAction = .store; c.makeRenderCommandEncoder(descriptor: r)!.endEncoding(); c.commit(); c.waitUntilCompleted(); print("after it, \(name): status \(c.status.rawValue) \(String(describing: c.error))") }
let want = 1 / FireDetail.all[level].fps, budget = want > 0.02 ? 0.007 : 0.0035
let first = A.count > 8 ? Int(A[8])! : 0; var early = 0, started = Date()
var wall = 0.0, n = 0, bad = 0, told = 0, thrown = 0.0, all: [Double] = [], minute = 0, sum = 0.0
func able0() -> Bool { ((try? fire.canMove()) ?? false) && !fire.isRising }
while show.time < until { autoreleasepool {
    if early < first, able0(), show.time > 14 + Double(early) * 2 { early += 1; print("early \(show.toss(0.6, speed: 1)), logs \(show.pile.logs.count)") }
    if show.time > 30 + Double(first) * 2, show.time < from { while show.time < from { show.advance(1.0 / 60, speed: 1); show.cues.removeAll() }; print("skipped to \(show.time)") }
    let able = (try? fire.canMove()) ?? false
    if able, !fire.isRising, show.time > from, show.time - thrown > every { thrown = show.time; print("thrown at \(show.time): \(show.toss(0.6, speed: 1)), logs \(show.pile.logs.count)") }
    if fire.isAlight { show.advance(want, speed: 1) }; show.cues.removeAll()
    let c = fire.queue.makeCommandBuffer()!
    fire.tend(show, brand: false, budget: budget, c); fire.draw(show, dt: want, wall: wall, to: to, c); let how = fire.labSays; wall += want; n += 1
    c.commit(); c.waitUntilCompleted()
    if c.status != .completed { bad += 1; if bad < 20 { print("BAD frame \(n) fire \(show.time) \(String(describing: c.error)) \(how)") }; if bad == 1 || bad == 5 { plainJob(fire.queue, "same queue"); plainJob(device.makeCommandQueue()!, "new queue"); plainJob(MTLCreateSystemDefaultDevice()!.makeCommandQueue()!, "new device") } }
    let g = (c.gpuEndTime - c.gpuStartTime) * 1000; all.append(g); sum += Double(fire.strength)
let what = String(format: "%.0f ms fire %.1f s logs %d broke %d moving %.2f ", g, show.time, show.pile.logs.count, show.pile.logs.filter { $0.broke }.count, show.pile.moving) + how
    if g > 60 { told += 1; if told <= 400 { print("SLOW " + what) } }
    if Int(show.time / 60) != minute { minute = Int(show.time / 60); let b = all.sorted(); print(String(format: "minute %d: frames %d, middle %.1f ms, worst %.1f, bad %d, logs %d, strength %.3f, memory %d MB", minute, n, b[b.count / 2], b.last!, bad, show.pile.logs.count, sum / Double(all.count), device.currentAllocatedSize >> 20)); all = []; sum = 0 }
} }
print("took \(Int(-started.timeIntervalSinceNow)) s"); print("done \(n) frames, bad \(bad)")
