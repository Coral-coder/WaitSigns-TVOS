import Foundation
import Metal
// How long the shaders alone take, never seen before by this Mac: stage.swift WORDS|LIB  one|many
let dev = MTLCreateSystemDefaultDevice()!, a = CommandLine.arguments; setvbuf(stdout, nil, _IOLBF, 0)
func pass(_ n: String) -> (String, [MTLPixelFormat])? {
    let k = String(n.dropFirst(5)); if ["full", "screen", "sparks"].contains(k) { return nil }
    if k == "room" || k == "keep" { return ("fire_full", [.rgba8Unorm, .rgba8Unorm, .rgba8Unorm, .rgba8Unorm]) }; if k == "scene" { return ("fire_screen", [.bgra8Unorm]) }; if k == "spark" { return ("fire_sparks", [.bgra8Unorm]) }
    if k == "wood" { return ("fire_full", [.rgba8Unorm]) }; return ("fire_full", [["glow", "blur", "light", "ember", "field"].contains(k) ? .rgba16Float : .rg16Float]) }
var f: [String: MTLFunction] = [:]; let lock = NSLock(); var t = Date(); func ms() -> Int { defer { t = Date() }; return Int(Date().timeIntervalSince(t) * 1000) }
let many = a[2] == "many"; func each(_ l: [String], _ w: (String) -> Void) { if many { DispatchQueue.concurrentPerform(iterations: l.count) { w(l[$0]) } } else { l.forEach(w) } }
if a[1].hasSuffix("json") {
    let words = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: a[1]))), o = MTLCompileOptions(); o.languageVersion = .version2_3
    each(Array(words.keys)) { n in let u = Date(), g = try! dev.makeLibrary(source: words[n]!, options: o).makeFunction(name: n)!; lock.withLock { f[n] = g }; let d = Date().timeIntervalSince(u) * 1000; if d > 150 { print("  words of \(n): \(Int(d)) ms") } }
} else { let l = try dev.makeLibrary(URL: URL(fileURLWithPath: a[1])); for n in l.functionNames { f[n] = l.makeFunction(name: n) } }
print("from words to functions: \(ms()) ms")
each(f.keys.filter { pass($0) != nil }) { n in let p = pass(n)!, u = Date(), d = MTLRenderPipelineDescriptor(); d.vertexFunction = f[p.0]; d.fragmentFunction = f[n]; for (i, x) in p.1.enumerated() { d.colorAttachments[i].pixelFormat = x }; _ = try! dev.makeRenderPipelineState(descriptor: d); let e = Date().timeIntervalSince(u) * 1000; if e > 150 { print("  pipeline \(n): \(Int(e)) ms") } }
print("functions to pipelines: \(ms()) ms")
