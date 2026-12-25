// Made by Art/Fire/metal.py from burn.frag. Change that, not this.
#pragma clang diagnostic ignored "-Wmissing-prototypes"

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct Pops
{
    float4 popAt[12];
    float4 popHow[12];
};

struct Frame
{
    float4 grid;
    float4 now;
    float4 view;
    float4 mood;
};

struct fire_burn_out
{
    float4 color [[color(0)]];
};

struct fire_burn_in
{
    float2 uv [[user(locn0)]];
};

static inline __attribute__((always_inline))
float hash1(thread const float2& p)
{
    float3 q = fract(p.xyx * float3(0.103100001811981201171875, 0.10300000011920928955078125, 0.097300000488758087158203125));
    q += float3(dot(q, q.yzx + float3(33.3300018310546875)));
    return fract((q.x + q.y) * q.z);
}

static inline __attribute__((always_inline))
float vnoise(thread const float2& p)
{
    float2 i = floor(p);
    float2 f = fract(p);
    f = ((f * f) * f) * ((f * ((f * 6.0) - float2(15.0))) + float2(10.0));
    float2 param = i;
    float2 param_1 = i + float2(1.0, 0.0);
    float2 param_2 = i + float2(0.0, 1.0);
    float2 param_3 = i + float2(1.0);
    return mix(mix(hash1(param), hash1(param_1), f.x), mix(hash1(param_2), hash1(param_3), f.x), f.y);
}

static inline __attribute__((always_inline))
float fbm(thread float2& p)
{
    float s = 0.0;
    float a = 0.5;
    for (int i = 0; i < 4; i++)
    {
        float2 param = p;
        s += (a * vnoise(param));
        p = (float2x2(float2(1.60000002384185791015625, 1.2000000476837158203125), float2(-1.2000000476837158203125, 1.60000002384185791015625)) * p) + float2(7.30000019073486328125);
        a *= 0.5;
    }
    return s;
}

static inline __attribute__((always_inline))
float pick(thread const float3& c, thread const float& sheet)
{
    float _164;
    if (sheet < 0.5)
    {
        _164 = c.x;
    }
    else
    {
        float _173;
        if (sheet < 1.5)
        {
            _173 = c.y;
        }
        else
        {
            _173 = c.z;
        }
        _164 = _173;
    }
    return _164;
}

static inline __attribute__((always_inline))
float popAge(thread const int& i, constant Pops& v_191)
{
    return v_191.popAt[i].z;
}

fragment fire_burn_out fire_burn(fire_burn_in in [[stage_in]], constant Frame& _201 [[buffer(0)]], constant Pops& v_191 [[buffer(2)]], texture2d<float> airTex [[texture(3)]], texture2d<float> flameTex [[texture(4)]], texture2d<float> woodTex [[texture(5)]], sampler airTexSmplr [[sampler(3)]], sampler flameTexSmplr [[sampler(4)]], sampler woodTexSmplr [[sampler(5)]])
{
    fire_burn_out out = {};
    float dt = _201.now.y;
    float2 v = airTex.sample(airTexSmplr, in.uv).xy;
    v = airTex.sample(airTexSmplr, (in.uv - ((v * (0.5 * dt)) / float2(1.36000001430511474609375, 1.019999980926513671875)))).xy;
    float2 back = in.uv - ((v * dt) / float2(1.36000001430511474609375, 1.019999980926513671875));
    float2 px = _201.grid.zw;
    float2 f = flameTex.sample(flameTexSmplr, back).xy;
    float2 there = back + ((airTex.sample(airTexSmplr, back).xy * dt) / float2(1.36000001430511474609375, 1.019999980926513671875));
    float2 fix = f + ((flameTex.sample(flameTexSmplr, in.uv).xy - flameTex.sample(flameTexSmplr, there).xy) * 0.5);
    float2 a = flameTex.sample(flameTexSmplr, (back + (px * float2(-0.5)))).xy;
    float2 b = flameTex.sample(flameTexSmplr, (back + (px * float2(0.5, -0.5)))).xy;
    float2 c = flameTex.sample(flameTexSmplr, (back + (px * float2(-0.5, 0.5)))).xy;
    float2 d = flameTex.sample(flameTexSmplr, (back + (px * float2(0.5)))).xy;
    float2 plain = (((a + b) + c) + d) * 0.25;
    f = fast::clamp(mix(plain, fix, float2(0.7200000286102294921875)), fast::min(fast::min(a, b), fast::min(c, d)), fast::max(fast::max(a, b), fast::max(c, d)));
    float fuel = f.x;
    float heat = f.y;
    float rate = mix(8.80000019073486328125, 3.2999999523162841796875, smoothstep(0.20000000298023223876953125, 0.949999988079071044921875, fuel));
    float used = fast::min(fuel, ((fuel * rate) * dt) + (0.2199999988079071044921875 * dt));
    fuel -= used;
    heat += (used * 1.2999999523162841796875);
    heat -= ((dt * ((1.5 * heat) + ((((2.599999904632568359375 * heat) * heat) * heat) * heat))) + (0.0500000007450580596923828125 * dt));
    float2 m = in.uv * float2(1.36000001430511474609375, 1.019999980926513671875);
    float s = (_201.now.z * 31.0) + _201.now.w;
    float2 param = float2((m.x * 9.0) + s, (_201.now.x * 0.64999997615814208984375) + (m.y * 3.0));
    float _420 = fbm(param);
    float patches = _420;
    float2 param_1 = float2((m.x * 38.0) - s, (_201.now.x * 0.89999997615814208984375) + (m.y * 9.0));
    float2 param_2 = float2((m.x * 95.0) + s, _201.now.x * 1.2999999523162841796875);
    float jets = (vnoise(param_1) * 0.60000002384185791015625) + (vnoise(param_2) * 0.4000000059604644775390625);
    float wood = 0.0;
    for (int i = 0; i < 5; i++)
    {
        float3 param_3 = woodTex.sample(woodTexSmplr, mix(in.uv, back, float2((float(i) + jets) / 5.0))).xyz;
        float param_4 = _201.now.z;
        wood += pick(param_3, param_4);
    }
    float give = (((wood * 0.20000000298023223876953125) * (0.0500000007450580596923828125 + (0.949999988079071044921875 * smoothstep(0.36000001430511474609375, 0.569999992847442626953125, patches)))) * (0.550000011920928955078125 + (0.64999997615814208984375 * jets))) * _201.mood.x;
    float blend = 1.0 - exp(((-dt) * 20.0) * give);
    fuel = mix(fuel, 0.75 + (0.550000011920928955078125 * jets), blend);
    heat = mix(heat, 0.7400000095367431640625 - (0.3400000035762786865234375 * jets), blend);
    for (int i_1 = 0; i_1 < 12; i_1++)
    {
        float s_ = v_191.popAt[i_1].w;
        bool _546 = s_ <= 0.0;
        bool _555;
        if (!_546)
        {
            int param_5 = i_1;
            _555 = popAge(param_5, v_191) > 0.100000001490116119384765625;
        }
        else
        {
            _555 = _546;
        }
        if (_555)
        {
            break;
        }
        int param_6 = i_1;
        bool _563 = popAge(param_6, v_191) > 0.0900000035762786865234375;
        bool _575;
        if (!_563)
        {
            _575 = abs(v_191.popHow[i_1].y - _201.now.z) > 0.5;
        }
        else
        {
            _575 = _563;
        }
        if (_575)
        {
            continue;
        }
        int param_7 = i_1;
        float2 d_1 = ((float2(-0.680000007152557373046875, 0.0) + m) - v_191.popAt[i_1].xy) - ((v_191.popHow[i_1].zw * popAge(param_7, v_191)) * 0.5);
        float r = 0.006000000052154064178466796875 + (0.01600000075995922088623046875 * s_);
        float k = exp((-dot(d_1, d_1)) / (r * r)) * fast::min(1.0, dt * 40.0);
        fuel = mix(fuel, 1.10000002384185791015625, k);
        heat = mix(heat, 0.85000002384185791015625, k);
    }
    float2 rim = smoothstep(float2(0.0), float2(0.0500000007450580596923828125), in.uv) * smoothstep(float2(0.0), float2(0.0500000007450580596923828125), float2(1.0) - in.uv);
    out.color = float4(fast::max((float2(fuel, heat) * rim.x) * rim.y, float2(0.0)), 0.0, 1.0);
    return out;
}

