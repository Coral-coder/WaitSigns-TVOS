import AppKit
import Foundation
import Metal
import simd
// The same fire, frame by frame, its pictures written down: same.swift ART LIB OUT
var bandsMade = 0
let A = CommandLine.arguments, art = A[1]; setvbuf(stdout, nil, _IOLBF, 0)
let device = MTLCreateSystemDefaultDevice()!
func picture(_ n: String) throws -> CGImage { guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(art)/\(n).jpg") as CFURL, nil) else { throw FireRenderer.Unfit.graphics(n) }; return CGImageSourceCreateImageAtIndex(s, 0, nil)! }
let fire = try FireRenderer(device: device, shaders: URL(fileURLWithPath: art + "/fire-shaders.json"), compiled: URL(fileURLWithPath: A[2]), widest: 1920, start: FireDetail.all[4], picture: picture)
var show = FireShow(seed: 5)
let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false); d.usage = [.renderTarget]; d.storageMode = .private; let to = device.makeTexture(descriptor: d)!
let out = device.makeBuffer(length: 1920 * 1080 * 4, options: .storageModeShared)!
try fire.kindle(show, frames: 24); fire.ready(show, hurry: { false }); fire.held = false
var ms: [Double] = [], n = 0, tosses = 0, wall = 0.0, took = Date()
func frame() { autoreleasepool {
    _ = try? fire.canMove(); if fire.isAlight { show.advance(1.0 / 30, speed: 1) }; show.cues.removeAll(); wall += 1.0 / 30
    let c = fire.queue.makeCommandBuffer()!
    FRAME
    if n % 30 == 0 { let b = c.makeBlitCommandEncoder()!; b.copy(from: to, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: 1920, height: 1080, depth: 1), to: out, destinationOffset: 0, destinationBytesPerRow: 7680, destinationBytesPerImage: 7680 * 1080); b.endEncoding() }
    c.commit(); c.waitUntilCompleted(); ms.append(TIME * 1000)
    if n % 30 == 0 { let p = out.contents().assumingMemoryBound(to: UInt64.self); var h: UInt64 = 14695981039346656037; for i in 0..<(1920 * 1080 / 2) { h = (h ^ p[i]) &* 1099511628211 }; print("frame \(n) fire \(String(format: "%.2f", show.time)) logs \(show.pile.logs.count) broke \(show.pile.logs.filter { $0.broke }.count) picture \(String(h, radix: 16))")
        if n % 600 == 0 { FileManager.default.createFile(atPath: "\(A[3])-\(n).raw", contents: Data(bytes: out.contents(), count: 7680 * 1080)) } }
    n += 1
} }
while n < 1300 { if n > 420, n % 60 == 0, tosses < 6 { tosses += 1; _ = show.toss(0.6, speed: 1) }; if n == 860 { show.stoke() }; if n > 960, n < 1180 { show.burnThrough(true, 1.0 / 30) }; if n == 1180 { show.burnThrough(false, 0) }; frame() }
let b = ms.sorted(); print(String(format: "TIMES middle %.2f ms, slow tenth %.2f, slowest %.1f, in all %.1f s, bands %d", b[b.count / 2], b[b.count * 9 / 10], b.last!, -took.timeIntervalSinceNow, bandsMade))
