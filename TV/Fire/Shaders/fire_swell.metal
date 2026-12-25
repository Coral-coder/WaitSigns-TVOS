// Made by Art/Fire/metal.py from swell.frag. Change that, not this.
#pragma clang diagnostic ignored "-Wmissing-prototypes"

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

struct fire_swell_out
{
    float4 color [[color(0)]];
};

struct fire_swell_in
{
    float2 uv [[user(locn0)]];
};

static inline __attribute__((always_inline))
float2 air(thread const float2& p, texture2d<float> airTex, sampler airTexSmplr)
{
    return airTex.sample(airTexSmplr, p).xy;
}

fragment fire_swell_out fire_swell(fire_swell_in in [[stage_in]], constant Frame& _27 [[buffer(0)]], texture2d<float> airTex [[texture(3)]], texture2d<float> flameTex [[texture(4)]], sampler airTexSmplr [[sampler(3)]], sampler flameTexSmplr [[sampler(4)]])
{
    fire_swell_out out = {};
    float2 px = _27.grid.xy;
    float2 cell = px * float2(1.36000001430511474609375, 1.019999980926513671875);
    float2 param = in.uv + float2(px.x, 0.0);
    float2 param_1 = in.uv - float2(px.x, 0.0);
    float2 param_2 = in.uv + float2(0.0, px.y);
    float2 param_3 = in.uv - float2(0.0, px.y);
    float d = ((air(param, airTex, airTexSmplr).x - air(param_1, airTex, airTexSmplr).x) / (2.0 * cell.x)) + ((air(param_2, airTex, airTexSmplr).y - air(param_3, airTex, airTexSmplr).y) / (2.0 * cell.y));
    float2 f = flameTex.sample(flameTexSmplr, in.uv).xy;
    float burn = f.x * smoothstep(0.1500000059604644775390625, 0.5, f.y);
    out.color = float4(d - ((3.2000000476837158203125 * burn) * _27.mood.x), 0.0, 0.0, 1.0);
    return out;
}

