// Made by Art/Fire/metal.py from settle.frag. Change that, not this.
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

struct fire_settle_out
{
    float4 color [[color(0)]];
};

struct fire_settle_in
{
    float2 uv [[user(locn0)]];
};

fragment fire_settle_out fire_settle(fire_settle_in in [[stage_in]], constant Frame& _13 [[buffer(0)]], texture2d<float> airTex [[texture(3)]], texture2d<float> pressTex [[texture(4)]], sampler airTexSmplr [[sampler(3)]], sampler pressTexSmplr [[sampler(4)]])
{
    fire_settle_out out = {};
    float2 px = _13.grid.xy;
    float2 cell = px * float2(1.36000001430511474609375, 1.019999980926513671875);
    float2 g = float2(pressTex.sample(pressTexSmplr, (in.uv + float2(px.x, 0.0))).x - pressTex.sample(pressTexSmplr, (in.uv - float2(px.x, 0.0))).x, pressTex.sample(pressTexSmplr, (in.uv + float2(0.0, px.y))).x - pressTex.sample(pressTexSmplr, (in.uv - float2(0.0, px.y))).x) / (cell * 2.0);
    float2 v = airTex.sample(airTexSmplr, in.uv).xy - g;
    out.color = float4(v, 0.0, 1.0);
    return out;
}

