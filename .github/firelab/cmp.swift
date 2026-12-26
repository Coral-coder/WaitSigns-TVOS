import AppKit
import Foundation
import Metal
import simd
// The same fire drawn with the shaders as they were and as they are, turn and turn about, while he is up: cmp.swift ART OLD NEW
let art = CommandLine.arguments[1]; setvbuf(stdout, nil, _IOLBF, 0)
let device = MTLCreateSystemDefaultDevice()!
func picture(_ n: String) throws -> CGImage { guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: "\(art)/\(n).jpg") as CFURL, nil) else { throw FireRenderer.Unfit.graphics(n) }; return CGImageSourceCreateImageAtIndex(s, 0, nil)! }
let level = Int(CommandLine.arguments[4])!, lib = CommandLine.arguments[2]
let fire = try FireRenderer(device: device, shaders: URL(fileURLWithPath: art + "/fire-shaders.json"), compiled: URL(fileURLWithPath: lib), widest: 1920, start: FireDetail.all[level], picture: picture)
var show = FireShow(seed: 5), wall = 0.0
let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false); d.usage = [.renderTarget]; d.storageMode = .private; let to = device.makeTexture(descriptor: d)!
func one() -> Double { show.advance(1.0 / 60, speed: 1); show.cues.removeAll(); wall += 1.0 / 60; let c = fire.queue.makeCommandBuffer()!
    fire.draw(show, dt: 1.0 / 60, wall: wall, to: to, c); c.commit(); c.waitUntilCompleted(); return (c.gpuEndTime - c.gpuStartTime) * 1000 }
try fire.kindle(show, frames: 24)
var up: [Double] = [], down: [Double] = []
for _ in 0..<1500 { let ms = one(); let z = show.fill().numbers[26].z; if z > 0.95 { up.append(ms) } else if z < 0.01 { down.append(ms) } }
func say(_ a: [Double]) -> String { let b = a.sorted(); return b.isEmpty ? "none" : String(format: "middle %.2f ms, slow tenth %.2f (%d)", b[b.count / 2], b[b.count * 9 / 10], b.count) }
print("\(lib.split(separator: "/").last!) level \(level): with him up \(say(up)); without \(say(down))")
