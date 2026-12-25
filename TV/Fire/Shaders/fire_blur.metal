// Made by Art/Fire/metal.py from blur.frag. Change that, not this.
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

struct fire_blur_out
{
    float4 color [[color(0)]];
};

struct fire_blur_in
{
    float2 uv [[user(locn0)]];
};

fragment fire_blur_out fire_blur(fire_blur_in in [[stage_in]], constant Frame& _26 [[buffer(0)]], texture2d<float> srcTex [[texture(3)]], sampler srcTexSmplr [[sampler(3)]])
{
    fire_blur_out out = {};
    float4 s = srcTex.sample(srcTexSmplr, in.uv) * 0.19640000164508819580078125;
    s += ((srcTex.sample(srcTexSmplr, (in.uv + (_26.grid.xy * 1.40999996662139892578125))) + srcTex.sample(srcTexSmplr, (in.uv - (_26.grid.xy * 1.40999996662139892578125)))) * 0.2969000041484832763671875);
    s += ((srcTex.sample(srcTexSmplr, (in.uv + (_26.grid.xy * 3.28999996185302734375))) + srcTex.sample(srcTexSmplr, (in.uv - (_26.grid.xy * 3.28999996185302734375)))) * 0.094499997794628143310546875);
    s += ((srcTex.sample(srcTexSmplr, (in.uv + (_26.grid.xy * 5.179999828338623046875))) + srcTex.sample(srcTexSmplr, (in.uv - (_26.grid.xy * 5.179999828338623046875)))) * 0.010400000028312206268310546875);
    out.color = s;
    return out;
}

