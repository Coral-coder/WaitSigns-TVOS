// Made by Art/Fire/metal.py from press.frag. Change that, not this.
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

struct fire_press_out
{
    float4 color [[color(0)]];
};

struct fire_press_in
{
    float2 uv [[user(locn0)]];
};

fragment fire_press_out fire_press(fire_press_in in [[stage_in]], constant Frame& _13 [[buffer(0)]], texture2d<float> pressTex [[texture(3)]], texture2d<float> swellTex [[texture(4)]], sampler pressTexSmplr [[sampler(3)]], sampler swellTexSmplr [[sampler(4)]])
{
    fire_press_out out = {};
    float2 px = _13.grid.xy;
    float2 cell = px * float2(1.36000001430511474609375, 1.019999980926513671875);
    float2 xs = float2(px.x, 0.0);
    float2 ys = float2(0.0, px.y);
    float l = pressTex.sample(pressTexSmplr, (in.uv - xs)).x;
    float r = pressTex.sample(pressTexSmplr, (in.uv + xs)).x;
    float b = pressTex.sample(pressTexSmplr, (in.uv - ys)).x;
    float _76;
    if (in.uv.y > (1.0 - px.y))
    {
        _76 = 0.0;
    }
    else
    {
        _76 = pressTex.sample(pressTexSmplr, (in.uv + ys)).x;
    }
    float t = _76;
    float d = swellTex.sample(swellTexSmplr, in.uv).x;
    float2 k = float2(1.0) / (cell * cell);
    out.color = float4(((((l + r) * k.x) + ((b + t) * k.y)) - d) / (2.0 * (k.x + k.y)), 0.0, 0.0, 1.0);
    return out;
}

