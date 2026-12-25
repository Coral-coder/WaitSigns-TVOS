// Made by Art/Fire/metal.py from glow.frag. Change that, not this.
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

struct fire_glow_out
{
    float4 color [[color(0)]];
};

struct fire_glow_in
{
    float2 uv [[user(locn0)]];
};

static inline __attribute__((always_inline))
float3 glowOf(thread const float2& f)
{
    float t = f.y;
    float soot = smoothstep(0.1500000059604644775390625, 0.37999999523162841796875, t) * smoothstep(0.0500000007450580596923828125, 0.319999992847442626953125, f.x);
    float3 c = mix(float3(1.0, 0.104999996721744537353515625, 0.007000000216066837310791015625), float3(1.0, 0.20000000298023223876953125, 0.0130000002682209014892578125), float3(smoothstep(0.119999997317790985107421875, 0.5, t)));
    c = mix(c, float3(1.0, 0.3350000083446502685546875, 0.02999999932944774627685546875), float3(smoothstep(0.4199999868869781494140625, 0.949999988079071044921875, t)));
    float3 _60 = c;
    float2 _62 = _60.yz * mix(0.449999988079071044921875, 1.0, soot);
    c.y = _62.x;
    c.z = _62.y;
    c = mix(c, float3(1.0, 0.519999980926513671875, 0.1500000059604644775390625), float3(smoothstep(0.800000011920928955078125, 1.14999997615814208984375, t)));
    float power = (0.07999999821186065673828125 + ((((6.400000095367431640625 * t) * t) * t) * t)) * (0.1599999964237213134765625 + (0.839999973773956298828125 * smoothstep(0.0500000007450580596923828125, 0.949999988079071044921875, f.x)));
    float3 blue = ((float3(0.02999999932944774627685546875, 0.0900000035762786865234375, 0.4199999868869781494140625) * smoothstep(0.02999999932944774627685546875, 0.180000007152557373046875, t)) * (1.0 - smoothstep(0.180000007152557373046875, 0.449999988079071044921875, t))) * smoothstep(0.550000011920928955078125, 1.0, f.x);
    return ((c * power) * soot) + (blue * 0.3499999940395355224609375);
}

fragment fire_glow_out fire_glow(fire_glow_in in [[stage_in]], constant Frame& _166 [[buffer(0)]], texture2d<float> flame0Tex [[texture(3)]], texture2d<float> flame1Tex [[texture(4)]], texture2d<float> flame2Tex [[texture(5)]], texture2d<float> lastTex [[texture(6)]], sampler flame0TexSmplr [[sampler(3)]], sampler flame1TexSmplr [[sampler(4)]], sampler flame2TexSmplr [[sampler(5)]], sampler lastTexSmplr [[sampler(6)]])
{
    fire_glow_out out = {};
    float3 sum = float3(0.0);
    float fore = 0.0;
    for (int j = 0; j < 4; j++)
    {
        for (int i = 0; i < 4; i++)
        {
            float2 p = in.uv + (((float2(float(i), float(j)) - float2(1.5)) * 0.25) * _166.grid.xy);
            float2 param = flame0Tex.sample(flame0TexSmplr, p).xy;
            float2 param_1 = flame1Tex.sample(flame1TexSmplr, p).xy;
            sum += (glowOf(param) + glowOf(param_1));
            float2 param_2 = flame2Tex.sample(flame2TexSmplr, p).xy;
            float3 g = glowOf(param_2);
            sum += g;
            fore += dot(g, float3(0.449999988079071044921875, 0.449999988079071044921875, 0.100000001490116119384765625));
        }
    }
    out.color = mix(lastTex.sample(lastTexSmplr, in.uv), float4(sum, fore) / float4(16.0), float4(0.550000011920928955078125));
    return out;
}

