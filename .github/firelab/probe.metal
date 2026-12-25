#include <metal_stdlib>
using namespace metal;
kernel void probe(device float* a [[buffer(0)]], device float* b [[buffer(1)]], constant float& two [[buffer(2)]], uint i [[thread_position_in_grid]]) {
    b[i * 3] = pow((a[i] + (-0.68)) / 0.52, 2.0);
    b[i * 3 + 1] = pow((a[i] + (-0.68)) / 0.52, two);
    b[i * 3 + 2] = exp(-pow((a[i] + (-0.68)) / 0.52, 2.0));
}
