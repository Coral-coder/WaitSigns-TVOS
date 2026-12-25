// Made by Art/Fire/metal.py from keep.frag. Change that, not this.
#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct Frame
{
    float4 grid;
    float4 now;
    float4 view;
    float4 mood;
};

struct fire_keep_out
{
    float4 tint [[color(0)]];
    float4 litA [[color(1)]];
    float4 litB [[color(2)]];
    float4 front [[color(3)]];
};

struct fire_keep_in
{
    float2 uv [[user(locn0)]];
};

fragment fire_keep_out fire_keep(fire_keep_in in [[stage_in]], constant Frame& _16 [[buffer(0)]], texture2d<float> tintTex [[texture(3)]], texture2d<float> litATex [[texture(4)]], texture2d<float> litBTex [[texture(5)]], texture2d<float> frontTex [[texture(6)]], sampler tintTexSmplr [[sampler(3)]], sampler litATexSmplr [[sampler(4)]], sampler litBTexSmplr [[sampler(5)]], sampler frontTexSmplr [[sampler(6)]])
{
    fire_keep_out out = {};
    float2 p = in.uv * _16.grid.xy;
    out.tint = tintTex.sample(tintTexSmplr, p);
    out.litA = litATex.sample(litATexSmplr, p);
    out.litB = litBTex.sample(litBTexSmplr, p);
    out.front = frontTex.sample(frontTexSmplr, p);
    return out;
}

