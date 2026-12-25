import Metal
let src = """
#include <metal_stdlib>
using namespace metal;
kernel void probe(device float* a [[buffer(0)]], device float* b [[buffer(1)]], constant float& two [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    b[i * 3] = pow((a[i] + (-0.68)) / 0.52, 2.0);
    b[i * 3 + 1] = pow((a[i] + (-0.68)) / 0.52, two);
    b[i * 3 + 2] = exp(-pow((a[i] + (-0.68)) / 0.52, 2.0));
}
"""
let d = MTLCreateSystemDefaultDevice()!; print(d.name)
for v in [MTLLanguageVersion.version2_3, .version3_1] { for fast in [true, false] {
  let o = MTLCompileOptions(); o.languageVersion = v; o.fastMathEnabled = fast
  let p = try! d.makeComputePipelineState(function: d.makeLibrary(source: src, options: o).makeFunction(name: "probe")!)
  let a = d.makeBuffer(length: 32)!, b = d.makeBuffer(length: 96)!; for i in 0..<8 { a.contents().assumingMemoryBound(to: Float.self)[i] = Float(i) * 0.2 }
  let c = d.makeCommandQueue()!.makeCommandBuffer()!, e = c.makeComputeCommandEncoder()!; e.setComputePipelineState(p); e.setBuffer(a, offset: 0, index: 0); e.setBuffer(b, offset: 0, index: 1); var two: Float = 2; e.setBytes(&two, length: 4, index: 2)
  e.dispatchThreadgroups(MTLSize(width: 8, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1)); e.endEncoding(); c.commit(); c.waitUntilCompleted()
  print(v.rawValue, fast, (0..<24).map { b.contents().assumingMemoryBound(to: Float.self)[$0] })
} }
