// Made by Art/Fire/metal.py from push.frag. Change that, not this.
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

struct fire_push_out
{
    float4 color [[color(0)]];
};

struct fire_push_in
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
float eddies(thread const float2& m, thread const float& s, constant Frame& v_146)
{
    float2 a = (float2x2(float2(0.86000001430511474609375, 0.5099999904632568359375), float2(-0.5099999904632568359375, 0.86000001430511474609375)) * float2(m.x, m.y - (v_146.now.x * 0.699999988079071044921875))) * 11.0;
    float2 b = (float2x2(float2(0.4199999868869781494140625, -0.910000026226043701171875), float2(0.910000026226043701171875, 0.4199999868869781494140625)) * float2(m.x, m.y - (v_146.now.x * 1.14999997615814208984375))) * 24.0;
    float2 c = (float2x2(float2(0.9700000286102294921875, -0.2599999904632568359375), float2(0.2599999904632568359375, 0.9700000286102294921875)) * float2(m.x, m.y - (v_146.now.x * 1.60000002384185791015625))) * 52.0;
    float2 param = a + float2(s, v_146.now.x * 1.10000002384185791015625);
    float2 param_1 = b + float2(v_146.now.x * 1.89999997615814208984375, s);
    float2 param_2 = c + float2(s, (-v_146.now.x) * 2.7000000476837158203125);
    return (vnoise(param) + (0.300000011920928955078125 * vnoise(param_1))) + (0.070000000298023223876953125 * vnoise(param_2));
}

static inline __attribute__((always_inline))
float popAge(thread const int& i, constant Pops& v_124)
{
    return v_124.popAt[i].z;
}

fragment fire_push_out fire_push(fire_push_in in [[stage_in]], constant Frame& v_146 [[buffer(0)]], constant Pops& v_124 [[buffer(2)]], texture2d<float> airTex [[texture(3)]], texture2d<float> flameTex [[texture(4)]], sampler airTexSmplr [[sampler(3)]], sampler flameTexSmplr [[sampler(4)]])
{
    fire_push_out out = {};
    float dt = v_146.now.y;
    float2 v0 = airTex.sample(airTexSmplr, in.uv).xy;
    float2 mid = in.uv - ((v0 * (0.5 * dt)) / float2(1.36000001430511474609375, 1.019999980926513671875));
    float2 back = in.uv - ((airTex.sample(airTexSmplr, mid).xy * dt) / float2(1.36000001430511474609375, 1.019999980926513671875));
    float2 v = airTex.sample(airTexSmplr, back).xy;
    float2 px = v_146.grid.xy;
    float vL = airTex.sample(airTexSmplr, (in.uv - float2(px.x, 0.0))).y;
    float vR = airTex.sample(airTexSmplr, (in.uv + float2(px.x, 0.0))).y;
    float uB = airTex.sample(airTexSmplr, (in.uv - float2(0.0, px.y))).x;
    float uT = airTex.sample(airTexSmplr, (in.uv + float2(0.0, px.y))).x;
    float2 cell = px * float2(1.36000001430511474609375, 1.019999980926513671875);
    float w = ((vR - vL) / (2.0 * cell.x)) - ((uT - uB) / (2.0 * cell.y));
    float heat = fast::max(flameTex.sample(flameTexSmplr, in.uv).y, 0.0);
    v.y += (((dt * 25.0) * v_146.mood.x) * heat);
    float wl = abs(airTex.sample(airTexSmplr, (in.uv - float2(2.0 * px.x, 0.0))).y - v0.y);
    float wr = abs(airTex.sample(airTexSmplr, (in.uv + float2(2.0 * px.x, 0.0))).y - v0.y);
    float wb = abs(airTex.sample(airTexSmplr, (in.uv - float2(0.0, 2.0 * px.y))).x - v0.x);
    float wt = abs(airTex.sample(airTexSmplr, (in.uv + float2(0.0, 2.0 * px.y))).x - v0.x);
    float2 n = float2(wr - wl, wt - wb);
    n /= float2(length(n) + 0.0199999995529651641845703125);
    v += ((((float2(n.y, -n.x) * (dt * 0.319999992847442626953125)) * w) * cell.x) * (3.0 + (14.0 * heat)));
    float2 m = in.uv * float2(1.36000001430511474609375, 1.019999980926513671875);
    float s = (v_146.now.z * 17.0) + v_146.now.w;
    float e = 0.0040000001899898052215576171875;
    float2 param = m;
    float param_1 = s;
    float c0 = eddies(param, param_1, v_146);
    float2 param_2 = m + float2(e, 0.0);
    float param_3 = s;
    float cx = eddies(param_2, param_3, v_146);
    float2 param_4 = m + float2(0.0, e);
    float param_5 = s;
    float cy = eddies(param_4, param_5, v_146);
    float2 stir = float2(cy - c0, c0 - cx) / float2(e);
    v += ((stir * dt) * (0.0500000007450580596923828125 + (0.800000011920928955078125 * smoothstep(0.0500000007450580596923828125, 0.60000002384185791015625, heat))));
    float column = exp(-pow((m.x + (-0.680000007152557373046875)) / 0.519999980926513671875, 2.0)) * smoothstep(0.0599999986588954925537109375, 0.300000011920928955078125, m.y);
    v.y += ((dt * 1.60000002384185791015625) * fast::max((column * (0.699999988079071044921875 + (0.800000011920928955078125 * in.uv.y))) - v.y, 0.0));
    float2 param_6 = float2(v_146.now.x * 0.3499999940395355224609375, s);
    float2 param_7 = float2(v_146.now.x * 0.89999997615814208984375, s + 9.0);
    float lean = (vnoise(param_6) - 0.5) + (0.60000002384185791015625 * (vnoise(param_7) - 0.5));
    v.x += (((dt * lean) * 2.599999904632568359375) * smoothstep(0.100000001490116119384765625, 0.800000011920928955078125, in.uv.y));
    v *= exp((-dt) * mix(2.599999904632568359375, 0.75, smoothstep(0.0, 0.3499999940395355224609375, heat)));
    for (int i = 0; i < 12; i++)
    {
        float s_ = v_124.popAt[i].w;
        bool _609 = s_ <= 0.0;
        bool _617;
        if (!_609)
        {
            int param_8 = i;
            _617 = popAge(param_8, v_124) > 0.100000001490116119384765625;
        }
        else
        {
            _617 = _609;
        }
        if (_617)
        {
            break;
        }
        int param_9 = i;
        bool _624 = popAge(param_9, v_124) > 0.0500000007450580596923828125;
        bool _636;
        if (!_624)
        {
            _636 = abs(v_124.popHow[i].y - v_146.now.z) > 0.5;
        }
        else
        {
            _636 = _624;
        }
        if (_636)
        {
            continue;
        }
        float2 d = (float2(-0.680000007152557373046875, 0.0) + m) - v_124.popAt[i].xy;
        float r = 0.01600000075995922088623046875 + (0.02999999932944774627685546875 * s_);
        float q = dot(d, d) / (r * r);
        v += (((((((d / float2(r)) * 0.550000011920928955078125) + (v_124.popHow[i].zw * 0.89999997615814208984375)) * exp(-q)) * s_) * fast::min(1.0, dt * 34.0)) * 2.400000095367431640625);
    }
    float2 rim = smoothstep(float2(0.0), float2(0.039999999105930328369140625), in.uv) * smoothstep(float2(0.0), float2(0.039999999105930328369140625), float2(1.0) - in.uv);
    v.x *= rim.x;
    v = fast::clamp(v, float2(-3.5), float2(3.5));
    out.color = float4(v, 0.0, 1.0);
    return out;
}

