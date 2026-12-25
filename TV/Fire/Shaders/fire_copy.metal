// Made by Art/Fire/metal.py from copy.frag. Change that, not this.
#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct fire_copy_out
{
    float4 color [[color(0)]];
};

struct fire_copy_in
{
    float2 uv [[user(locn0)]];
};

fragment fire_copy_out fire_copy(fire_copy_in in [[stage_in]], texture2d<float> srcTex [[texture(3)]], sampler srcTexSmplr [[sampler(3)]])
{
    fire_copy_out out = {};
    out.color = srcTex.sample(srcTexSmplr, in.uv);
    return out;
}

