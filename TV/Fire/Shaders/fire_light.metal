// Made by Art/Fire/metal.py from light.frag. Change that, not this.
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

struct fire_light_out
{
    float4 color [[color(0)]];
};

struct fire_light_in
{
    float2 uv [[user(locn0)]];
};

fragment fire_light_out fire_light(fire_light_in in [[stage_in]], constant Frame& _152 [[buffer(0)]], texture2d<float> glowTex [[texture(3)]], texture2d<float> lastTex [[texture(4)]], sampler glowTexSmplr [[sampler(3)]], sampler lastTexSmplr [[sampler(4)]])
{
    fire_light_out out = {};
    float n = floor(in.uv.x * 4.0);
    float4 _27;
    if (n < 0.5)
    {
        _27 = float4(0.14000000059604644775390625, 0.4000000059604644775390625, 0.119999997317790985107421875, 0.62000000476837158203125);
    }
    else
    {
        float4 _39;
        if (n < 1.5)
        {
            _39 = float4(0.37999999523162841796875, 0.63999998569488525390625, 0.119999997317790985107421875, 0.660000026226043701171875);
        }
        else
        {
            _39 = select(float4(0.2199999988079071044921875, 0.7799999713897705078125, 0.579999983310699462890625, 0.959999978542327880859375), float4(0.62000000476837158203125, 0.87999999523162841796875, 0.119999997317790985107421875, 0.62000000476837158203125), bool4(n < 2.5));
        }
        _27 = _39;
    }
    float4 r = _27;
    float4 s = float4(0.0);
    for (int j = 0; j < 8; j++)
    {
        for (int i = 0; i < 8; i++)
        {
            s += glowTex.sample(glowTexSmplr, float2(mix(r.x, r.y, (float(i) + 0.5) / 8.0), mix(r.z, r.w, (float(j) + 0.5) / 8.0)));
        }
    }
    float2 want = float2(dot(s.xyz, float3(0.449999988079071044921875, 0.449999988079071044921875, 0.100000001490116119384765625)) - s.w, s.w) / float2(64.0);
    float2 had = lastTex.sample(lastTexSmplr, in.uv).xy;
    out.color = float4(mix(had, want, float2(1.0 - exp((-_152.now.y) * 16.0))), 0.0, 1.0);
    return out;
}

