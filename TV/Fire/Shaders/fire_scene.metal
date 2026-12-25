// Made by Art/Fire/metal.py from scene.frag. Change that, not this.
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

struct fire_scene_out
{
    float4 color [[color(0)]];
};

struct fire_scene_in
{
    float2 uv [[user(locn0)]];
};

static inline __attribute__((always_inline))
float2 soft(texture2d<float> t, sampler tSmplr, thread const float2& p, constant Frame& v_292)
{
    float2 s = (p / v_292.grid.zw) - float2(0.5);
    float2 i = floor(s);
    float2 f = s - i;
    float2 w0 = f * (float2(-0.5) + (f * (float2(1.0) - (f * 0.5))));
    float2 w1 = float2(1.0) + ((f * f) * (float2(-2.5) + (f * 1.5)));
    float2 w2 = f * (float2(0.5) + (f * (float2(2.0) - (f * 1.5))));
    float2 w3 = (f * f) * (float2(-0.5) + (f * 0.5));
    float2 w12 = w1 + w2;
    float2 o = w2 / w12;
    float2 p0 = (i - float2(0.5)) * v_292.grid.zw;
    float2 p3 = (i + float2(2.5)) * v_292.grid.zw;
    float2 p12 = ((i + float2(0.5)) + o) * v_292.grid.zw;
    float2 r = (((((t.sample(tSmplr, float2(p12.x, p0.y)).xy * w12.x) * w0.y) + ((t.sample(tSmplr, float2(p0.x, p12.y)).xy * w0.x) * w12.y)) + ((t.sample(tSmplr, p12).xy * w12.x) * w12.y)) + ((t.sample(tSmplr, float2(p3.x, p12.y)).xy * w3.x) * w12.y)) + ((t.sample(tSmplr, float2(p12.x, p3.y)).xy * w12.x) * w3.y);
    float k = ((((w12.x * w0.y) + (w0.x * w12.y)) + (w12.x * w12.y)) + (w3.x * w12.y)) + (w12.x * w3.y);
    return fast::max(r / float2(k), float2(0.0));
}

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
float2 lamp(thread const float& n, texture2d<float> lightTex, sampler lightTexSmplr)
{
    return lightTex.sample(lightTexSmplr, float2((n + 0.5) / 4.0, 0.5)).xy;
}

static inline __attribute__((always_inline))
float popAge(thread const int& i, constant Pops& v_281)
{
    return v_281.popAt[i].z;
}

static inline __attribute__((always_inline))
float3 glowOf(thread const float2& f)
{
    float t = f.y;
    float soot = smoothstep(0.1500000059604644775390625, 0.37999999523162841796875, t) * smoothstep(0.0500000007450580596923828125, 0.319999992847442626953125, f.x);
    float3 c = mix(float3(1.0, 0.104999996721744537353515625, 0.007000000216066837310791015625), float3(1.0, 0.20000000298023223876953125, 0.0130000002682209014892578125), float3(smoothstep(0.119999997317790985107421875, 0.5, t)));
    c = mix(c, float3(1.0, 0.3350000083446502685546875, 0.02999999932944774627685546875), float3(smoothstep(0.4199999868869781494140625, 0.949999988079071044921875, t)));
    float3 _212 = c;
    float2 _214 = _212.yz * mix(0.449999988079071044921875, 1.0, soot);
    c.y = _214.x;
    c.z = _214.y;
    c = mix(c, float3(1.0, 0.519999980926513671875, 0.1500000059604644775390625), float3(smoothstep(0.800000011920928955078125, 1.14999997615814208984375, t)));
    float power = (0.07999999821186065673828125 + ((((6.400000095367431640625 * t) * t) * t) * t)) * (0.1599999964237213134765625 + (0.839999973773956298828125 * smoothstep(0.0500000007450580596923828125, 0.949999988079071044921875, f.x)));
    float3 blue = ((float3(0.02999999932944774627685546875, 0.0900000035762786865234375, 0.4199999868869781494140625) * smoothstep(0.02999999932944774627685546875, 0.180000007152557373046875, t)) * (1.0 - smoothstep(0.180000007152557373046875, 0.449999988079071044921875, t))) * smoothstep(0.550000011920928955078125, 1.0, f.x);
    return ((c * power) * soot) + (blue * 0.3499999940395355224609375);
}

fragment fire_scene_out fire_scene(fire_scene_in in [[stage_in]], constant Frame& v_292 [[buffer(0)]], constant Pops& v_281 [[buffer(2)]], texture2d<float> tintTex [[texture(3)]], texture2d<float> litATex [[texture(4)]], texture2d<float> litBTex [[texture(5)]], texture2d<float> frontTex [[texture(6)]], texture2d<float> flame0Tex [[texture(7)]], texture2d<float> flame1Tex [[texture(8)]], texture2d<float> flame2Tex [[texture(9)]], texture2d<float> glowTex [[texture(10)]], texture2d<float> lightTex [[texture(11)]], sampler tintTexSmplr [[sampler(3)]], sampler litATexSmplr [[sampler(4)]], sampler litBTexSmplr [[sampler(5)]], sampler frontTexSmplr [[sampler(6)]], sampler flame0TexSmplr [[sampler(7)]], sampler flame1TexSmplr [[sampler(8)]], sampler flame2TexSmplr [[sampler(9)]], sampler glowTexSmplr [[sampler(10)]], sampler lightTexSmplr [[sampler(11)]])
{
    fire_scene_out out = {};
    float2 p = (((in.uv - float2(0.5)) / float2(v_292.view.z)) + float2(0.5)) + v_292.view.xy;
    float2 m = float2(-0.760649979114532470703125, -0.056000001728534698486328125) + (p * float2(1.52129995822906494140625, 0.855700016021728515625));
    float2 b = (m - float2(-0.680000007152557373046875, 0.0)) / float2(1.36000001430511474609375, 1.019999980926513671875);
    float inside = ((step(0.0, b.x) * step(b.x, 1.0)) * step(0.0, b.y)) * step(b.y, 1.0);
    float2 param = b;
    float2 f0 = soft(flame0Tex, flame0TexSmplr, param, v_292) * inside;
    float2 param_1 = b;
    float2 f1 = soft(flame1Tex, flame1TexSmplr, param_1, v_292) * inside;
    float2 param_2 = b;
    float2 f2 = soft(flame2Tex, flame2TexSmplr, param_2, v_292) * inside;
    float2 e = float2(0.006000000052154064178466796875, 0.0);
    float hx = flame0Tex.sample(flame0TexSmplr, (b + e)).y - flame0Tex.sample(flame0TexSmplr, (b - e)).y;
    float hy = flame0Tex.sample(flame0TexSmplr, (b + e.yx)).y - flame0Tex.sample(flame0TexSmplr, (b - e.yx)).y;
    float2 q = p + ((float2(hx, hy) * 0.002199999988079071044921875) * inside);
    float3 tint = tintTex.sample(tintTexSmplr, q).xyz;
    tint *= tint;
    float4 a = litATex.sample(litATexSmplr, q);
    a *= a;
    float3 c = litBTex.sample(litBTexSmplr, q).xyz;
    c *= c;
    float3 front = frontTex.sample(frontTexSmplr, p).xyz;
    float t = v_292.now.x;
    float2 param_3 = float2((m.x * 9.0) + (t * 0.100000001490116119384765625), (m.y * 11.0) - (t * 0.1599999964237213134765625));
    float _679 = fbm(param_3);
    float2 param_4 = float2(m.x * 46.0, (m.y * 46.0) + (t * 0.89999997615814208984375));
    float breath = (0.5 + (0.75 * _679)) + (0.3499999940395355224609375 * (vnoise(param_4) - 0.5));
    breath *= (0.86000001430511474609375 + (0.14000000059604644775390625 * sin((t * 0.829999983310699462890625) + (m.x * 6.0))));
    float bed = (0.85000002384185791015625 + (0.1500000059604644775390625 * sin(t * 0.709999978542327880859375))) + (0.100000001490116119384765625 * sin((t * 1.92999994754791259765625) + 1.0));
    float param_5 = 0.0;
    float2 l0 = lamp(param_5, lightTex, lightTexSmplr);
    float param_6 = 1.0;
    float2 l1 = lamp(param_6, lightTex, lightTexSmplr);
    float param_7 = 2.0;
    float2 l2 = lamp(param_7, lightTex, lightTexSmplr);
    float param_8 = 3.0;
    float2 l3 = lamp(param_8, lightTex, lightTexSmplr);
    float fore = (l0.y + (l1.y * 1.2999999523162841796875)) + l2.y;
    float flash = 0.0;
    float spot = 0.0;
    for (int i = 0; i < 12; i++)
    {
        float s_ = v_281.popAt[i].w;
        bool _769 = s_ <= 0.0;
        bool _778;
        if (!_769)
        {
            int param_9 = i;
            _778 = popAge(param_9, v_281) > 0.4000000059604644775390625;
        }
        else
        {
            _778 = _769;
        }
        if (_778)
        {
            break;
        }
        float2 d = m - v_281.popAt[i].xy;
        int param_10 = i;
        float f = s_ * exp((-popAge(param_10, v_281)) * 17.0);
        float r = dot(d, d);
        flash += ((f * 0.0500000007450580596923828125) / (0.0500000007450580596923828125 + r));
        spot += (f * exp((-r) / 0.0010999999940395355224609375));
    }
    float3 fire = float3(1.0, 0.5, 0.185000002384185791015625);
    float lit = 2.0 * ((dot(a, float4(l0.x, l1.x, l2.x, l3.x) * float4(2.0, 1.2999999523162841796875, 2.0, 1.60000002384185791015625)) + (c.x * (((0.2199999988079071044921875 * ((l0.x + l1.x) + l2.x)) + (fore * 2.599999904632568359375)) + (flash * 0.89999997615814208984375)))) + ((a.y * flash) * 0.60000002384185791015625));
    float3 seen = tint * (((fire * lit) * 4.599999904632568359375) + ((((float3(1.0, 0.2199999988079071044921875, 0.0350000001490116119384765625) * c.y) * bed) * 1.5) * v_292.mood.w));
    float heat = c.z * (breath + (spot * 2.5));
    seen += (((float3(1.0, 0.12999999523162841796875, 0.00999999977648258209228515625) * heat) * 2.400000095367431640625) + (((float3(1.0, 0.300000011920928955078125, 0.039999999105930328369140625) * heat) * heat) * 3.599999904632568359375));
    float2 param_11 = f0;
    float3 flames = glowOf(param_11) * (1.0 - front.x);
    float2 param_12 = f1;
    flames += (glowOf(param_12) * (1.0 - front.y));
    float2 param_13 = f2;
    flames += (glowOf(param_13) * (1.0 - front.z));
    float thick = fast::clamp(dot(flames, float3(0.100000001490116119384765625)), 0.0, 0.550000011920928955078125);
    seen = (seen * (1.0 - thick)) + (flames * 0.62000000476837158203125);
    seen += (((glowTex.sample(glowTexSmplr, fast::clamp(b, float2(0.0), float2(1.0))).xyz * 0.008000000379979610443115234375) * smoothstep(-0.25, 0.100000001490116119384765625, b.x)) * smoothstep(-0.25, 0.100000001490116119384765625, 1.0 - b.x));
    float2 v = in.uv - float2(0.5);
    seen *= (1.0 - (0.550000011920928955078125 * dot(v, v)));
    float _all = ((l0.x + l1.x) + l2.x) + fore;
    seen = float3(1.0) - exp(((-seen) * 1.5) / float3(0.62000000476837158203125 + (0.300000011920928955078125 * _all)));
    float3 s = mix(seen * 12.9200000762939453125, (pow(fast::max(seen, float3(9.9999997473787516355514526367188e-06)), float3(0.4166666567325592041015625)) * 1.05499994754791259765625) - float3(0.054999999701976776123046875), step(float3(0.003130800090730190277099609375), seen));
    float2 param_14 = (in.uv * 1931.0) + float2(fract(t) * 7.0);
    s += float3((hash1(param_14) - 0.5) / 255.0);
    out.color = float4(s, 1.0);
    return out;
}

