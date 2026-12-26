import Foundation
import Metal
// What becomes of the jobs after one that never ends, on the same queue, on a new one, and on a new device
setvbuf(stdout, nil, _IOLBF, 0)
let dev = MTLCreateSystemDefaultDevice()!, q = dev.makeCommandQueue()!
let src = """
#include <metal_stdlib>
using namespace metal;
kernel void spin(device uint *b [[buffer(0)]], uint i [[thread_position_in_grid]]) { uint x = b[i] + i; while (b[0] != 12345u) { x = x * 1664525u + 1013904223u; b[1 + (x & 1023u)] = x; } b[i & 1023u] = x; }
kernel void easy(device uint *b [[buffer(0)]], uint i [[thread_position_in_grid]]) { b[i] = i; }
"""
let lib = try dev.makeLibrary(source: src, options: nil), spin = try dev.makeComputePipelineState(function: lib.makeFunction(name: "spin")!), easy = try dev.makeComputePipelineState(function: lib.makeFunction(name: "easy")!)
let buf = dev.makeBuffer(length: 8192, options: .storageModeShared)!
func job(_ q: MTLCommandQueue, _ p: MTLComputePipelineState, _ n: Int, _ name: String) {
    let c = q.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!; e.setComputePipelineState(p); e.setBuffer(buf, offset: 0, index: 0)
    e.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1)); e.endEncoding()
    let t = Date(); c.commit(); c.waitUntilCompleted()
    print(String(format: "%@: status %d in %.2f s, gpu %.3f s, ", name, c.status.rawValue, -t.timeIntervalSinceNow, c.gpuEndTime - c.gpuStartTime), c.error.map { "\(($0 as NSError).code) \($0.localizedDescription)" } ?? "no error") }
job(q, easy, 1024, "before")
for k in 1...3 {
    job(q, spin, 4096, "endless \(k)")
    for i in 1...4 { job(q, easy, 1024, "then on the same queue \(i)") }
    let n = dev.makeCommandQueue()!; job(n, easy, 1024, "on a new queue"); job(q, easy, 1024, "the old one again")
    sleep(2); job(q, easy, 1024, "the old one 2 s later")
}
