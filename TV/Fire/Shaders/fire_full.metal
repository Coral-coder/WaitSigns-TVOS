// Made by Art/Fire/metal.py from full.vert. Change that, not this.
#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct fire_full_out
{
    float2 uv [[user(locn0)]];
    float4 gl_Position [[position]];
};

vertex fire_full_out fire_full(uint gl_VertexIndex [[vertex_id]])
{
    fire_full_out out = {};
    float2 p = float2(float((int(gl_VertexIndex) << 1) & 2), float(int(gl_VertexIndex) & 2));
    out.uv = p;
    out.gl_Position = float4((p * 2.0) - float2(1.0), 0.0, 1.0);
    out.gl_Position.y = -(out.gl_Position.y);    // Invert Y-axis for Metal
    return out;
}

