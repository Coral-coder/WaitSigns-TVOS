import Foundation
import Metal
// How long this Mac's graphics compiler takes over each shader: pipes LIBRARY...
let d = MTLCreateSystemDefaultDevice()!
for path in CommandLine.arguments.dropFirst() {
    let lib = try d.makeLibrary(URL: URL(fileURLWithPath: path)); var all = 0.0, out: [String] = []
    for n in ["room", "scene", "wood", "burn", "push", "light", "field", "blur"] {
        let p = MTLRenderPipelineDescriptor(); p.vertexFunction = lib.makeFunction(name: n == "scene" ? "fire_screen" : "fire_full"); p.fragmentFunction = lib.makeFunction(name: "fire_\(n)")
        for i in 0..<(n == "room" ? 4 : 1) { p.colorAttachments[i].pixelFormat = n == "scene" ? .bgra8Unorm : (n == "room" || n == "wood" ? .rgba8Unorm : (n == "burn" || n == "push" ? .rg16Float : .rgba16Float)) }
        let t = Date(); _ = try d.makeRenderPipelineState(descriptor: p); let s = Date().timeIntervalSince(t); all += s; out.append(String(format: "%@ %.2f", n, s))
    }
    print(path.split(separator: "/").last!, String(format: "%.2f s:", all), out.joined(separator: ", "))
}
