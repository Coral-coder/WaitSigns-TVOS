// Made by Art/Fire/metal.py from room.frag. Change that, not this.
#pragma clang diagnostic ignored "-Wmissing-prototypes"

#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct Spot
{
    float u;
    float v;
    float out_;
    float along;
    float half_;
    float under;
    float2 across;
};

struct Pile
{
    float4 segA[6];
    float4 segB[6];
    float4 segU[6];
    float4 segR[6];
    float4 bed;
    float4 view_;
    float4 extra;
};

struct Frame
{
    float4 grid;
    float4 now;
    float4 view;
    float4 mood;
};

struct fire_room_out
{
    float4 tint [[color(0)]];
    float4 litA [[color(1)]];
    float4 litB [[color(2)]];
    float4 front [[color(3)]];
};

struct fire_room_in
{
    float2 uv [[user(locn0)]];
};

static inline __attribute__((always_inline))
Spot spotOn(thread const float3& p, thread const int& i, constant Pile& v_248)
{
    float3 a = v_248.segA[i].xyz;
    float3 b = v_248.segB[i].xyz;
    float3 d = b - a;
    float len = fast::max(length(d), 9.9999997473787516355514526367188e-05);
    d /= float3(len);
    float t = dot(p - a, d);
    float3 o = (p - a) - (d * t);
    float3 side = fast::normalize(cross(float3(0.0, 0.0, 1.0), d));
    float3 top = cross(d, side);
    float y = dot(o, side);
    float z = dot(o, top);
    float c = v_248.segR[i].x;
    float s = v_248.segR[i].y;
    Spot r;
    r.u = mix(v_248.segU[i].x, v_248.segU[i].y, t / len);
    r.across = float2(-((y * c) - (z * s)), (y * s) + (z * c));
    r.v = (precise::atan2(r.across.y, -r.across.x) / 6.283185482025146484375) + 0.5;
    r.out_ = length(float2(y, z));
    r.along = t - (0.5 * len);
    r.half_ = 0.5 * len;
    r.under = (-o.z) / fast::max(length(o), 9.9999997473787516355514526367188e-05);
    return r;
}

static inline __attribute__((always_inline))
float2 skinAt(thread const Spot& s, thread const int& i, constant Pile& v_248)
{
    float _387;
    if (fract(v_248.segU[i].w * 5.30000019073486328125) < 0.5)
    {
        _387 = s.u;
    }
    else
    {
        _387 = -s.u;
    }
    return float2((_387 / 0.959999978542327880859375) + 0.5, s.v + (v_248.segU[i].w * 0.61000001430511474609375));
}

static inline __attribute__((always_inline))
float burntAt(thread const Spot& s, thread const int& i, thread const float& wild, constant Pile& v_248)
{
    float age = v_248.segU[i].z;
    float mid = 0.0500000007450580596923828125 * sin(v_248.segU[i].w * 40.0);
    return fast::clamp(((((age * 1.7999999523162841796875) - 0.0199999995529651641845703125) - (((0.62000000476837158203125 * abs(s.u - mid)) / 0.449999988079071044921875) * (1.14999997615814208984375 - age))) + ((wild - 0.5) * 0.4199999868869781494140625)) + ((0.12999999523162841796875 * s.under) * (1.0 - age)), 0.0, 1.0);
}

static inline __attribute__((always_inline))
float2 faceAt(thread const Spot& s)
{
    float _477;
    if (s.along < 0.0)
    {
        _477 = s.across.x;
    }
    else
    {
        _477 = -s.across.x;
    }
    return (float2(_477 / 0.89880001544952392578125, -s.across.y) / float2(0.23999999463558197021484375)) + float2(0.5);
}

static inline __attribute__((always_inline))
float cutAt(thread const Spot& s)
{
    return ((abs(s.along) - s.half_) * 0.89880001544952392578125) + (s.across.x * 0.4384000003337860107421875);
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
float logShape(thread const float3& p, thread const int& i, constant Pile& v_248, texture2d<float> reliefTex, sampler reliefTexSmplr, texture2d<float> endTex, sampler endTexSmplr)
{
    float r0 = v_248.segB[i].w;
    float left = v_248.segA[i].w;
    if (left <= 0.0)
    {
        return 9.0;
    }
    float3 mid = (v_248.segA[i].xyz + v_248.segB[i].xyz) * 0.5;
    float3 param = p;
    int param_1 = i;
    Spot s = spotOn(param, param_1, v_248);
    float rough = fast::max(s.out_ - (r0 * 1.14999997615814208984375), (abs(s.along) - s.half_) - 0.0500000007450580596923828125);
    if (rough > 0.0500000007450580596923828125)
    {
        return rough;
    }
    Spot param_2 = s;
    int param_3 = i;
    float3 rel = reliefTex.sample(reliefTexSmplr, skinAt(param_2, param_3, v_248), level(v_248.view_.x)).xyz;
    Spot param_4 = s;
    int param_5 = i;
    float param_6 = rel.z;
    float b = burntAt(param_4, param_5, param_6, v_248);
    float ch = smoothstep(0.02999999932944774627685546875, 0.14000000059604644775390625, b);
    float a = s.v * 6.283185482025146484375;
    float k = v_248.segU[i].w;
    float r = r0 * (((((1.0 + (0.04500000178813934326171875 * sin((a * 2.0) + (k * 9.0)))) + (0.02999999932944774627685546875 * sin(((a * 3.0) - (k * 5.0)) + (s.u * 6.0)))) - ((0.1599999964237213134765625 * b) * smoothstep(0.4199999868869781494140625, 0.62000000476837158203125, rel.z))) + (0.039999999105930328369140625 * sin((s.u * 9.0) + (k * 21.0)))) + (0.02199999988079071044921875 * sin(((s.u * 23.0) + a) + (k * 3.0))));
    float2 kn = float2((s.u - (0.2199999988079071044921875 * sin(k * 33.0))) / 0.0500000007450580596923828125, ((sin((a - (k * 17.0)) * 0.5) * 2.0) * r0) / 0.04500000178813934326171875);
    float kd = dot(kn, kn);
    r += ((r0 * ((0.1599999964237213134765625 * exp(-kd)) - (0.100000001490116119384765625 * exp((-kd) * 6.0)))) * (1.0 - b));
    r *= (mix(1.0, left / r0, 1.0) * (1.0 - (0.3400000035762786865234375 * smoothstep(0.20000000298023223876953125, 1.0, b))));
    r += mix(0.01750000007450580596923828125 * (rel.x - 0.579999983310699462890625), (0.012500000186264514923095703125 * (rel.y - 0.7799999713897705078125)) * (1.0 + (0.800000011920928955078125 * b)), ch);
    float broken = v_248.segR[i].w;
    bool _734;
    if (s.along < 0.0)
    {
        _734 = (broken == 1.0) || (broken == 3.0);
    }
    else
    {
        _734 = broken >= 2.0;
    }
    bool jag = _734;
    float cap;
    if (jag)
    {
        cap = ((((abs(s.along) - s.half_) - ((rel.z - 0.62000000476837158203125) * 0.17000000178813934326171875)) - ((rel.y - 0.60000002384185791015625) * 0.02999999932944774627685546875)) - (0.02199999988079071044921875 * sin((a * 2.0) + (k * 7.0)))) + 0.0199999995529651641845703125;
    }
    else
    {
        Spot param_7 = s;
        float2 f = faceAt(param_7);
        float3 e = endTex.sample(endTexSmplr, float2(0.5 + (fast::clamp(f.x, 0.00200000009499490261077880859375, 0.99800002574920654296875) * 0.5), fast::clamp(f.y, 0.00200000009499490261077880859375, 0.99800002574920654296875)), level(v_248.view_.y)).xyz;
        Spot param_8 = s;
        Spot param_9 = s;
        int param_10 = i;
        float param_11 = 0.5;
        Spot param_12 = s;
        int param_13 = i;
        float param_14 = 0.5;
        Spot param_15 = s;
        int param_16 = i;
        float param_17 = 0.5;
        float2 param_18 = (f * 7.0) + float2(k * 40.0);
        float _854 = fbm(param_18);
        cap = (((cutAt(param_8) + (0.001599999959580600261688232421875 * (1.0 - e.y))) + (((0.00319999991916120052337646484375 * v_248.extra.x) * smoothstep(0.1500000059604644775390625, 0.699999988079071044921875, e.z)) * (1.0 - burntAt(param_9, param_10, param_11, v_248)))) + (0.0199999995529651641845703125 * smoothstep(0.300000011920928955078125, 1.0, burntAt(param_12, param_13, param_14, v_248)))) + ((0.00999999977648258209228515625 * burntAt(param_15, param_16, param_17, v_248)) * (_854 - 0.449999988079071044921875));
    }
    float w = 0.006000000052154064178466796875 + (0.01600000075995922088623046875 * b);
    float2 q = float2(s.out_ - r, cap) + float2(w);
    return (fast::min(fast::max(q.x, q.y), 0.0) + length(fast::max(q, float2(0.0)))) - w;
}

static inline __attribute__((always_inline))
float logsShape(thread const float3& p, constant Pile& v_248, texture2d<float> reliefTex, sampler reliefTexSmplr, texture2d<float> endTex, sampler endTexSmplr)
{
    float d = 9.0;
    for (int i = 0; i < 6; i++)
    {
        float3 param = p;
        int param_1 = i;
        d = fast::min(d, logShape(param, param_1, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr));
    }
    return d;
}

static inline __attribute__((always_inline))
float stick(thread const float3& p, thread const float3& a, thread const float3& b, thread const float& r)
{
    float3 d = b - a;
    return length((p - a) - (d * fast::clamp(dot(p - a, d) / dot(d, d), 0.0, 1.0))) - r;
}

static inline __attribute__((always_inline))
float grateShape(thread const float3& p)
{
    bool _916 = p.z > 0.23999999463558197021484375;
    bool _925;
    if (!_916)
    {
        _925 = abs(p.x) > 0.560000002384185791015625;
    }
    else
    {
        _925 = _916;
    }
    if (_925)
    {
        return fast::max(p.z - 0.180000007152557373046875, abs(p.x) - 0.5);
    }
    float n = fast::clamp(floor((p.x / 0.133300006389617919921875) + 0.5), -3.0, 3.0);
    float3 q = float3(p.x - (n * 0.133300006389617919921875), p.yz);
    float3 param = q;
    float3 param_1 = float3(0.0, -0.189999997615814208984375, 0.101000003516674041748046875);
    float3 param_2 = float3(0.0, 0.24500000476837158203125, 0.101000003516674041748046875);
    float param_3 = 0.010499999858438968658447265625;
    float3 param_4 = q;
    float3 param_5 = float3(0.0, -0.1920000016689300537109375, 0.10300000011920928955078125);
    float3 param_6 = float3(0.0, -0.208000004291534423828125, 0.166999995708465576171875);
    float param_7 = 0.010499999858438968658447265625;
    float d = fast::min(stick(param, param_1, param_2, param_3), stick(param_4, param_5, param_6, param_7));
    float3 param_8 = q;
    float3 param_9 = float3(0.0, 0.24500000476837158203125, 0.101000003516674041748046875);
    float3 param_10 = float3(0.0, 0.2619999945163726806640625, 0.17499999701976776123046875);
    float param_11 = 0.010499999858438968658447265625;
    d = fast::min(d, stick(param_8, param_9, param_10, param_11));
    float3 r = float3(abs(p.x), p.yz);
    float y = (p.y < 0.02500000037252902984619140625) ? (-0.12999999523162841796875) : 0.180000007152557373046875;
    float3 param_12 = r;
    float3 param_13 = float3(0.0, y, 0.079000003635883331298828125);
    float3 param_14 = float3(0.4699999988079071044921875, y, 0.079000003635883331298828125);
    float param_15 = 0.011500000022351741790771484375;
    d = fast::min(d, stick(param_12, param_13, param_14, param_15));
    float3 param_16 = r;
    float3 param_17 = float3(0.4199999868869781494140625, y, 0.079000003635883331298828125);
    float3 param_18 = float3(0.435000002384185791015625, y, -0.00999999977648258209228515625);
    float param_19 = 0.011500000022351741790771484375;
    d = fast::min(d, stick(param_16, param_17, param_18, param_19));
    float2 param_20 = (p.xy * 140.0) + float2(p.z * 90.0);
    return d - (0.00120000005699694156646728515625 * vnoise(param_20));
}

static inline __attribute__((always_inline))
float heap(thread const float2& p)
{
    float2 q = float2(p.x / 0.300000011920928955078125, (p.y - 0.0199999995529651641845703125) / 0.13500000536441802978515625);
    return exp(-dot(q, q));
}

static inline __attribute__((always_inline))
float bedHeight(thread const float2& p, constant Pile& v_248, texture2d<float> coalTex, sampler coalTexSmplr)
{
    float3 c = coalTex.sample(coalTexSmplr, (p * 2.0), level(v_248.view_.w)).xyz;
    float2 param = p;
    float h = heap(param);
    float wide = exp(-dot(p * float2(1.89999997615814208984375, 3.2000000476837158203125), p * float2(1.89999997615814208984375, 3.2000000476837158203125)));
    float lumps = c.x * (((0.026000000536441802978515625 * smoothstep(0.0199999995529651641845703125, 0.3499999940395355224609375, h)) * fast::min(1.0, v_248.bed.x * 16.0)) + (0.008000000379979610443115234375 * wide));
    return ((((v_248.bed.x * h) * 1.0) + ((v_248.bed.y * wide) * (0.64999997615814208984375 + (0.699999988079071044921875 * c.z)))) + lumps) + (0.0040000001899898052215576171875 * c.z);
}

static inline __attribute__((always_inline))
float bedShape(thread const float3& p, constant Pile& v_248, texture2d<float> coalTex, sampler coalTexSmplr)
{
    if (p.z > 0.14000000059604644775390625)
    {
        return p.z - 0.119999997317790985107421875;
    }
    float2 param = p.xy;
    return (p.z - bedHeight(param, v_248, coalTex, coalTexSmplr)) * 0.550000011920928955078125;
}

static inline __attribute__((always_inline))
float3 wallAt(thread const float3& p)
{
    float3 r = float3(p.x + 1.2000000476837158203125, p.z + 0.0500000007450580596923828125, 0.36000001430511474609375 - p.y);
    float2 q = float2(abs(p.x) - 0.60000002384185791015625, p.y - 0.36000001430511474609375);
    float s = -((q.x * 0.885389983654022216796875) + (q.y * 0.4648300111293792724609375));
    if (s < r.z)
    {
        r = float3(dot(q, float2(0.4648300111293792724609375, -0.885389983654022216796875)) + ((p.x > 0.0) ? 1.83000004291534423828125 : 0.3300000131130218505859375), p.z + 0.0500000007450580596923828125, s);
    }
    return r;
}

static inline __attribute__((always_inline))
float wallShape(thread const float3& p, constant Pile& v_248, texture2d<float> brickReliefTex, sampler brickReliefTexSmplr)
{
    float3 param = p;
    float3 w = wallAt(param);
    if (w.z > 0.02999999932944774627685546875)
    {
        return w.z - 0.01200000010430812835693359375;
    }
    return (w.z - (0.010499999858438968658447265625 * brickReliefTex.sample(brickReliefTexSmplr, (w.xy / float2(2.400000095367431640625, 1.2000000476837158203125)), level(v_248.view_.z)).x)) * 0.800000011920928955078125;
}

static inline __attribute__((always_inline))
float shape(thread const float3& p, constant Pile& v_248, texture2d<float> reliefTex, sampler reliefTexSmplr, texture2d<float> endTex, sampler endTexSmplr, texture2d<float> coalTex, sampler coalTexSmplr, texture2d<float> brickReliefTex, sampler brickReliefTexSmplr)
{
    float3 param = p;
    float3 param_1 = p;
    float3 param_2 = p;
    float3 param_3 = p;
    return fast::min(fast::min(logsShape(param, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr) * 0.7200000286102294921875, grateShape(param_1)), fast::min(bedShape(param_2, v_248, coalTex, coalTexSmplr), wallShape(param_3, v_248, brickReliefTex, brickReliefTexSmplr)));
}

static inline __attribute__((always_inline))
float brokenAt(thread const Spot& s, thread const int& i, constant Pile& v_248)
{
    float k = v_248.segR[i].w;
    bool _1438;
    if (s.along < 0.0)
    {
        _1438 = (k == 1.0) || (k == 3.0);
    }
    else
    {
        _1438 = k >= 2.0;
    }
    return float(_1438);
}

static inline __attribute__((always_inline))
float blocks(thread const float3& p, constant Pile& v_248, texture2d<float> reliefTex, sampler reliefTexSmplr, texture2d<float> endTex, sampler endTexSmplr, texture2d<float> coalTex, sampler coalTexSmplr)
{
    float3 param = p;
    float3 param_1 = p;
    float3 param_2 = p;
    return fast::min(fast::min(logsShape(param, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr) * 0.800000011920928955078125, grateShape(param_1)), bedShape(param_2, v_248, coalTex, coalTexSmplr));
}

static inline __attribute__((always_inline))
float shade(thread const float3& p, thread const float3& l, thread const float& size, constant Pile& v_248, texture2d<float> reliefTex, sampler reliefTexSmplr, texture2d<float> endTex, sampler endTexSmplr, texture2d<float> coalTex, sampler coalTexSmplr)
{
    float3 d = l - p;
    float far = length(d);
    d /= float3(far);
    float t = 0.00999999977648258209228515625;
    float lit = 1.0;
    int steps = int(v_248.bed.w * 0.449999988079071044921875);
    for (int i = 0; i < steps; i++)
    {
        float3 param = p + (d * t);
        float h = blocks(param, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr);
        lit = fast::min(lit, 0.5 + (((0.5 * h) * far) / ((size * t) + 9.9999997473787516355514526367188e-05)));
        if (lit < 0.0199999995529651641845703125)
        {
            return 0.0;
        }
        t += fast::clamp(h, 0.006000000052154064178466796875, 0.0900000035762786865234375);
        if (t > (far - 0.00999999977648258209228515625))
        {
            break;
        }
    }
    lit = fast::clamp(lit, 0.0, 1.0);
    return (lit * lit) * (3.0 - (2.0 * lit));
}

static inline __attribute__((always_inline))
float lampOn(thread const float3& p, thread const float3& n, thread const float3& l, thread const float& size, thread const float& power, constant Pile& v_248, texture2d<float> reliefTex, sampler reliefTexSmplr, texture2d<float> endTex, sampler endTexSmplr, texture2d<float> coalTex, sampler coalTexSmplr)
{
    float3 d = l - p;
    float r2 = dot(d, d);
    float c = dot(n, d) / sqrt(r2);
    c = fast::clamp((c + 0.180000007152557373046875) / 1.17999994754791259765625, 0.0, 1.0);
    if (c <= 0.0)
    {
        return 0.0;
    }
    float3 param = p + (n * 0.0030000000260770320892333984375);
    float3 param_1 = l;
    float param_2 = size;
    return ((power * c) / (r2 + (size * size))) * shade(param, param_1, param_2, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr);
}

fragment fire_room_out fire_room(fire_room_in in [[stage_in]], constant Frame& _1459 [[buffer(0)]], constant Pile& v_248 [[buffer(1)]], texture2d<float> barkTex [[texture(3)]], texture2d<float> reliefTex [[texture(4)]], texture2d<float> endTex [[texture(5)]], texture2d<float> brickTex [[texture(6)]], texture2d<float> brickReliefTex [[texture(7)]], texture2d<float> coalTex [[texture(8)]], sampler barkTexSmplr [[sampler(3)]], sampler reliefTexSmplr [[sampler(4)]], sampler endTexSmplr [[sampler(5)]], sampler brickTexSmplr [[sampler(6)]], sampler brickReliefTexSmplr [[sampler(7)]], sampler coalTexSmplr [[sampler(8)]])
{
    fire_room_out out = {};
    float2 s = ((in.uv + (_1459.grid.xy * _1459.grid.zw)) * 2.0) - float2(1.0);
    float3 fwd = float3(0.0, 0.99886381626129150390625, -0.04765571653842926025390625);
    float3 right = float3(1.0, 0.0, 0.0);
    float3 up = cross(right, fwd);
    float3 dir = fast::normalize((fwd + ((right * s.x) * 0.2903229892253875732421875)) + ((up * s.y) * 0.1633059978485107421875));
    float t = 1.5499999523162841796875;
    float3 p = float3(0.0, -2.61999988555908203125, 0.5) + (dir * t);
    for (int i = 0; i < int(v_248.bed.w * 2.2000000476837158203125); i++)
    {
        p = float3(0.0, -2.61999988555908203125, 0.5) + (dir * t);
        float3 param = p;
        float h = shape(param, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr, brickReliefTex, brickReliefTexSmplr);
        if ((h < (0.000349999987520277500152587890625 * t)) || (t > 3.599999904632568359375))
        {
            break;
        }
        t += (h * 0.920000016689300537109375);
    }
    float3 param_1 = p;
    float dl = logsShape(param_1, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr) * 0.7200000286102294921875;
    float3 param_2 = p;
    float dg = grateShape(param_2);
    float3 param_3 = p;
    float db = bedShape(param_3, v_248, coalTex, coalTexSmplr);
    float3 param_4 = p;
    float dw = wallShape(param_4, v_248, brickReliefTex, brickReliefTexSmplr);
    float near = fast::min(fast::min(dl, dg), fast::min(db, dw));
    float2 e = float2(0.0004499999922700226306915283203125, -0.0004499999922700226306915283203125) * t;
    float3 param_5 = p + e.xyy;
    float3 param_6 = p + e.yyx;
    float3 param_7 = p + e.yxy;
    float3 param_8 = p + e.xxx;
    float3 n = fast::normalize((((e.xyy * shape(param_5, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr, brickReliefTex, brickReliefTexSmplr)) + (e.yyx * shape(param_6, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr, brickReliefTex, brickReliefTexSmplr))) + (e.yxy * shape(param_7, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr, brickReliefTex, brickReliefTexSmplr))) + (e.xxx * shape(param_8, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr, brickReliefTex, brickReliefTexSmplr)));
    float3 c = float3(0.100000001490116119384765625);
    float glow = 0.0;
    float open = 1.0;
    if (near == dl)
    {
        int at = 0;
        float best = 9.0;
        for (int i_1 = 0; i_1 < 6; i_1++)
        {
            float3 param_9 = p;
            int param_10 = i_1;
            float d = logShape(param_9, param_10, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr);
            if (d < best)
            {
                best = d;
                at = i_1;
            }
        }
        float3 param_11 = p;
        int param_12 = at;
        Spot sp = spotOn(param_11, param_12, v_248);
        Spot param_13 = sp;
        int param_14 = at;
        float2 k = skinAt(param_13, param_14, v_248);
        float3 rel = reliefTex.sample(reliefTexSmplr, k, level(v_248.view_.x)).xyz;
        Spot param_15 = sp;
        int param_16 = at;
        float param_17 = rel.z;
        float b = burntAt(param_15, param_16, param_17, v_248);
        float ch = smoothstep(0.02999999932944774627685546875, 0.14000000059604644775390625, b);
        float age = v_248.segU[at].z;
        float hot = v_248.segR[at].z;
        float num = v_248.segU[at].w;
        float brk = v_248.segR[at].w;
        bool _1704;
        if (sp.along < 0.0)
        {
            _1704 = (brk == 1.0) || (brk == 3.0);
        }
        else
        {
            _1704 = brk >= 2.0;
        }
        bool jag = _1704;
        bool _1718;
        if (jag)
        {
            bool _1727 = abs(sp.along) > (sp.half_ - 0.02999999932944774627685546875);
            bool _1738;
            if (_1727)
            {
                _1738 = sp.out_ < (v_248.segA[at].w * 0.89999997615814208984375);
            }
            else
            {
                _1738 = _1727;
            }
            _1718 = _1738;
        }
        else
        {
            Spot param_18 = sp;
            bool _1744 = cutAt(param_18) > (-0.0089999996125698089599609375);
            bool _1755;
            if (_1744)
            {
                _1755 = sp.out_ < (v_248.segA[at].w * 0.98500001430511474609375);
            }
            else
            {
                _1755 = _1744;
            }
            _1718 = _1755;
        }
        bool capped = _1718;
        if (capped && (!jag))
        {
            Spot param_19 = sp;
            float2 f = fast::clamp(faceAt(param_19), float2(0.00200000009499490261077880859375), float2(0.99800002574920654296875));
            float3 er = endTex.sample(endTexSmplr, float2(0.5 + (f.x * 0.5), f.y), level(v_248.view_.y)).xyz;
            float2 param_20 = (f * 6.0) + float2(num * 40.0);
            float _1791 = fbm(param_20);
            float wild = _1791;
            float2 param_21 = f * 5.0;
            float _1800 = fbm(param_21);
            float2 param_22 = (f * 5.0) + float2(9.0);
            float _1806 = fbm(param_22);
            float2 cell = (f * 11.0) + (float2(_1800, _1806) * 1.5);
            float2 ce = abs(fract(cell) - float2(0.5));
            rel = float3(0.3499999940395355224609375 + ((0.5 * er.x) * er.y), fast::min(er.y, 1.0 - (0.949999988079071044921875 * smoothstep(0.4199999868869781494140625, 0.49500000476837158203125, fast::max(ce.x, ce.y)))) * (0.75 + (0.25 * er.x)), wild);
            Spot param_23 = sp;
            int param_24 = at;
            float param_25 = wild;
            b = burntAt(param_23, param_24, param_25, v_248);
            ch = smoothstep(0.02999999932944774627685546875, 0.14000000059604644775390625, b);
        }
        c = barkTex.sample(barkTexSmplr, k, level(v_248.view_.x)).xyz;
        c = (c * c) * 0.5;
        c *= mix(float3(0.819999992847442626953125, 0.86000001430511474609375, 0.87999999523162841796875), float3(1.10000002384185791015625, 1.0, 0.920000016689300537109375), float3(fract(num * 7.69999980926513671875)));
        c *= mix(1.0, 0.4199999868869781494140625, smoothstep(0.0, 0.0500000007450580596923828125, b));
        if (capped && (!jag))
        {
            Spot param_26 = sp;
            float2 f_1 = fast::clamp(faceAt(param_26), float2(0.00200000009499490261077880859375), float2(0.99800002574920654296875));
            c = endTex.sample(endTexSmplr, float2(f_1.x * 0.5, f_1.y), level(v_248.view_.y)).xyz;
            c *= c;
            float2 param_27 = (f_1 * 9.0) + float2(num * 40.0);
            float _1918 = fbm(param_27);
            c *= mix(0.550000011920928955078125, 1.0, smoothstep(0.300000011920928955078125, 0.62000000476837158203125, _1918));
            float press = endTex.sample(endTexSmplr, float2(0.5 + (f_1.x * 0.5), f_1.y), level(v_248.view_.y)).z;
            float near_ = 0.0;
            for (int i_2 = 0; i_2 < 6; i_2++)
            {
                near_ += (endTex.sample(endTexSmplr, float2(0.5 + ((f_1.x + (0.010999999940395355224609375 * cos(float(i_2) * 1.04700005054473876953125))) * 0.5), f_1.y + (0.010999999940395355224609375 * sin(float(i_2) * 1.04700005054473876953125))), level(v_248.view_.y)).z / 6.0);
            }
            c = mix(c, c * float3(0.4199999868869781494140625, 0.300000011920928955078125, 0.2199999988079071044921875), float3(v_248.extra.x * fast::clamp(near_ * 1.2000000476837158203125, 0.0, 1.0)));
            c = mix(c, float3(0.0089999996125698089599609375, 0.007000000216066837310791015625, 0.006000000052154064178466796875), float3(v_248.extra.x * smoothstep(0.180000007152557373046875, 0.550000011920928955078125, press)));
            c *= mix(1.0, 0.25, smoothstep(0.1500000059604644775390625, 0.75, age));
        }
        float crack = 1.0 - smoothstep(0.300000011920928955078125, 0.7799999713897705078125, rel.y);
        float3 black = mix(float3(0.004999999888241291046142578125), float3(0.034000001847743988037109375, 0.02899999916553497314453125, 0.02700000070035457611083984375), float3(smoothstep(0.449999988079071044921875, 0.980000019073486328125, rel.y))) * (0.699999988079071044921875 + (0.60000002384185791015625 * fract(num * 3.099999904632568359375)));
        float ash = smoothstep(0.300000011920928955078125, 0.949999988079071044921875, ((b * 0.800000011920928955078125) + ((rel.z - 0.5) * 1.2999999523162841796875)) + (0.2800000011920928955078125 * n.z)) * smoothstep(0.449999988079071044921875, 0.89999997615814208984375, rel.y);
        black = mix(black, float3(0.36000001430511474609375, 0.3449999988079071044921875, 0.3300000131130218505859375) * (0.60000002384185791015625 + (0.5 * rel.z)), float3(ash * 0.800000011920928955078125));
        if (jag && capped)
        {
            black *= 0.800000011920928955078125;
            crack = fast::max(crack, 0.550000011920928955078125 * rel.z);
        }
        c = mix(c, black, float3(ch));
        float2 param_28 = float2(sp.u * 8.0, sp.v * 5.0) + float2(num * 50.0);
        float _2092 = fbm(param_28);
        float patchy = smoothstep(0.36000001430511474609375, 0.7200000286102294921875, (_2092 + (0.20000000298023223876953125 * smoothstep(0.3499999940395355224609375, -0.75, n.z))) + (0.100000001490116119384765625 * (0.60000002384185791015625 - age)));
        float reach = (smoothstep(0.07999999821186065673828125, 0.3400000035762786865234375, b) * hot) * patchy;
        float below = smoothstep(0.3499999940395355224609375, -0.75, n.z);
        glow = (reach * ((crack * (0.2199999988079071044921875 + (0.800000011920928955078125 * below))) + ((0.85000002384185791015625 * below) * smoothstep(0.37999999523162841796875, 0.660000026226043701171875, rel.z)))) * (1.0 - (0.75 * ash));
        glow += (((reach * smoothstep(0.550000011920928955078125, 1.0, age)) * 0.300000011920928955078125) * smoothstep(0.4000000059604644775390625, 0.699999988079071044921875, 1.0 - rel.z));
        Spot param_29 = sp;
        int param_30 = at;
        float torn = brokenAt(param_29, param_30, v_248) * smoothstep(0.04500000178813934326171875, 0.0040000001899898052215576171875, sp.half_ - abs(sp.along));
        float2 param_31 = float2(sp.along * 90.0, sp.v * 22.0) + float2(num * 9.0);
        float _2179 = fbm(param_31);
        glow = mix(glow, (hot * smoothstep(0.4199999868869781494140625, 0.75, _2179 + (0.25 * (1.0 - (sp.out_ / v_248.segA[at].w))))) * (0.3499999940395355224609375 + (0.64999997615814208984375 * crack)), torn);
        float2 param_32 = float2(sp.u * 62.0, sp.v * 27.0) + float2(num * 31.0);
        float _2213 = fbm(param_32);
        float2 param_33 = float2(sp.u * 210.0, sp.v * 95.0);
        float flake = (_2213 * 0.60000002384185791015625) + (vnoise(param_33) * 0.4000000059604644775390625);
        glow *= mix(1.0, 0.100000001490116119384765625 + (1.25 * smoothstep(0.3400000035762786865234375, 0.660000026226043701171875, flake)), 0.85000002384185791015625 * smoothstep(0.100000001490116119384765625, 0.3499999940395355224609375, b));
        open = mix(0.449999988079071044921875, 1.0, smoothstep(0.25, 0.75, mix(rel.x, rel.y, ch)));
    }
    else
    {
        if (near == dg)
        {
            float2 param_34 = (p.xy * 26.0) + float2(p.z * 31.0);
            float _2264 = fbm(param_34);
            float rust = _2264;
            c = mix(float3(0.0199999995529651641845703125, 0.01899999938905239105224609375, 0.01899999938905239105224609375), float3(0.07500000298023223876953125, 0.0379999987781047821044921875, 0.02199999988079071044921875), float3(smoothstep(0.5, 0.75, rust)));
            glow = (((v_248.bed.z * 0.0280000008642673492431640625) * (0.4000000059604644775390625 + (1.2000000476837158203125 * rust))) * smoothstep(0.1599999964237213134765625, 0.07999999821186065673828125, abs(p.x) - 0.100000001490116119384765625)) * smoothstep(0.0199999995529651641845703125, -0.039999999105930328369140625, p.z - 0.115000002086162567138671875);
        }
        else
        {
            if (near == db)
            {
                float3 k_1 = coalTex.sample(coalTexSmplr, (p.xy * 2.0), level(v_248.view_.w)).xyz;
                float2 param_35 = p.xy;
                float h_1 = heap(param_35);
                float2 param_36 = p.xy * 210.0;
                float _2320 = fbm(param_36);
                float grain = _2320;
                float grey = fast::clamp(smoothstep(0.4199999868869781494140625, 0.7799999713897705078125, ((k_1.z * 0.699999988079071044921875) + (k_1.y * 0.449999988079071044921875)) + (0.119999997317790985107421875 * n.z)) + (1.0 - smoothstep(0.0199999995529651641845703125, 0.100000001490116119384765625, k_1.x)), 0.0, 1.0);
                float3 cinder = mix(float3(0.00999999977648258209228515625, 0.0089999996125698089599609375, 0.0089999996125698089599609375), float3(0.02999999932944774627685546875), float3(k_1.y));
                float3 ash_1 = mix(float3(0.115000002086162567138671875, 0.108000002801418304443359375, 0.10300000011920928955078125), float3(0.36000001430511474609375, 0.347999989986419677734375, 0.3350000083446502685546875), float3((grain * 0.60000002384185791015625) + (0.4000000059604644775390625 * k_1.z)));
                c = mix(cinder, ash_1, float3(mix(1.0, grey, smoothstep(0.0199999995529651641845703125, 0.25, h_1))));
                float2 param_37 = (p.xy * 75.0) + float2(p.z * 60.0);
                float _2381 = fbm(param_37);
                float mott = _2381;
                float warm = (v_248.bed.z * smoothstep(0.100000001490116119384765625, 0.550000011920928955078125, h_1)) * (0.2199999988079071044921875 + (1.25 * smoothstep(0.300000011920928955078125, 0.680000007152557373046875, mott)));
                glow = warm * ((((smoothstep(0.300000011920928955078125, 0.85000002384185791015625, k_1.y) * (0.550000011920928955078125 + (0.449999988079071044921875 * k_1.x))) * (1.0 - (0.800000011920928955078125 * grey))) + ((0.85000002384185791015625 * smoothstep(0.23999999463558197021484375, 0.039999999105930328369140625, k_1.x)) * smoothstep(0.25, 0.699999988079071044921875, h_1))) + (0.20000000298023223876953125 * smoothstep(0.5, -0.20000000298023223876953125, n.z)));
                open = mix(0.3499999940395355224609375, 1.0, smoothstep(0.0, 0.5, (k_1.x + 1.0) - smoothstep(0.0500000007450580596923828125, 0.300000011920928955078125, h_1)));
            }
            else
            {
                float3 param_38 = p;
                float3 w = wallAt(param_38);
                float2 k_2 = w.xy / float2(2.400000095367431640625, 1.2000000476837158203125);
                c = brickTex.sample(brickTexSmplr, k_2, level(v_248.view_.z)).xyz;
                c = (c * c) * 0.5;
                float3 rel_1 = brickReliefTex.sample(brickReliefTexSmplr, k_2, level(v_248.view_.z)).xyz;
                float soot = (((smoothstep(0.949999988079071044921875, 0.0, abs(p.x)) * 1.0499999523162841796875) + ((rel_1.z - 0.5) * 1.2999999523162841796875)) + (smoothstep(0.0, 0.699999988079071044921875, p.z) * 0.2199999988079071044921875)) - 0.0500000007450580596923828125;
                c *= 0.62000000476837158203125;
                c = mix(c, float3(0.01200000010430812835693359375, 0.00999999977648258209228515625, 0.009499999694526195526123046875), float3(fast::clamp(soot, 0.0, 1.0) * 0.939999997615814208984375));
                open = mix(0.550000011920928955078125, 1.0, smoothstep(0.20000000298023223876953125, 0.699999988079071044921875, rel_1.x));
            }
        }
    }
    float ao = 0.0;
    float q = 1.0;
    for (int i_3 = 1; i_3 <= 4; i_3++)
    {
        float h_2 = 0.01200000010430812835693359375 * float(i_3 * i_3);
        float3 param_39 = p + (n * h_2);
        ao += (q * fast::max(h_2 - (shape(param_39, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr, brickReliefTex, brickReliefTexSmplr) * 1.14999997615814208984375), 0.0));
        q *= 0.449999988079071044921875;
    }
    open *= fast::clamp(1.0 - (9.0 * ao), 0.0500000007450580596923828125, 1.0);
    float3 g = float3(0.0);
    float3 param_40 = p;
    float3 param_41 = n;
    float3 param_42 = float3(-0.2599999904632568359375, 0.0, 0.430000007152557373046875);
    float param_43 = 0.10999999940395355224609375;
    float param_44 = 0.054999999701976776123046875;
    float4 a;
    a.x = lampOn(param_40, param_41, param_42, param_43, param_44, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr);
    float3 param_45 = p;
    float3 param_46 = n;
    float3 param_47 = float3(0.00999999977648258209228515625, 0.00999999977648258209228515625, 0.4699999988079071044921875);
    float param_48 = 0.12999999523162841796875;
    float param_49 = 0.054999999701976776123046875;
    a.y = lampOn(param_45, param_46, param_47, param_48, param_49, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr);
    float3 param_50 = p;
    float3 param_51 = n;
    float3 param_52 = float3(0.2700000107288360595703125, 0.0, 0.430000007152557373046875);
    float param_53 = 0.10999999940395355224609375;
    float param_54 = 0.054999999701976776123046875;
    a.z = lampOn(param_50, param_51, param_52, param_53, param_54, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr);
    float3 param_55 = p;
    float3 param_56 = n;
    float3 param_57 = float3(0.0, 0.039999999105930328369140625, 0.7400000095367431640625);
    float param_58 = 0.17000000178813934326171875;
    float param_59 = 0.07500000298023223876953125;
    a.w = lampOn(param_55, param_56, param_57, param_58, param_59, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr);
    float3 param_60 = p;
    float3 param_61 = n;
    float3 param_62 = float3(-0.17000000178813934326171875, -0.300000011920928955078125, 0.2700000107288360595703125);
    float param_63 = 0.100000001490116119384765625;
    float param_64 = 0.01400000043213367462158203125;
    float3 param_65 = p;
    float3 param_66 = n;
    float3 param_67 = float3(0.0500000007450580596923828125, -0.319999992847442626953125, 0.310000002384185791015625);
    float param_68 = 0.100000001490116119384765625;
    float param_69 = 0.01600000075995922088623046875;
    float3 param_70 = p;
    float3 param_71 = n;
    float3 param_72 = float3(0.23999999463558197021484375, -0.300000011920928955078125, 0.2599999904632568359375);
    float param_73 = 0.100000001490116119384765625;
    float param_74 = 0.010999999940395355224609375;
    g.x = (lampOn(param_60, param_61, param_62, param_63, param_64, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr) + lampOn(param_65, param_66, param_67, param_68, param_69, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr)) + lampOn(param_70, param_71, param_72, param_73, param_74, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr);
    float3 param_75 = p;
    float3 param_76 = n;
    float3 param_77 = float3(-0.1500000059604644775390625, 0.0, 0.085000000894069671630859375 + v_248.bed.x);
    float param_78 = 0.070000000298023223876953125;
    float param_79 = 0.00999999977648258209228515625;
    float3 param_80 = p;
    float3 param_81 = n;
    float3 param_82 = float3(0.1500000059604644775390625, 0.0, 0.085000000894069671630859375 + v_248.bed.x);
    float param_83 = 0.070000000298023223876953125;
    float param_84 = 0.00999999977648258209228515625;
    float3 param_85 = p;
    float3 param_86 = n;
    float3 param_87 = float3(0.0, -0.23999999463558197021484375, 0.0500000007450580596923828125);
    float param_88 = 0.07999999821186065673828125;
    float param_89 = 0.00999999977648258209228515625;
    g.y = (lampOn(param_75, param_76, param_77, param_78, param_79, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr) + lampOn(param_80, param_81, param_82, param_83, param_84, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr)) + (0.3499999940395355224609375 * lampOn(param_85, param_86, param_87, param_88, param_89, v_248, reliefTex, reliefTexSmplr, endTex, endTexSmplr, coalTex, coalTexSmplr));
    float3 m = p - float3(0.0, 0.0500000007450580596923828125, 0.4000000059604644775390625);
    float round_ = ((0.02999999932944774627685546875 / (0.100000001490116119384765625 + dot(m, m))) * open) * (0.64999997615814208984375 + (0.3499999940395355224609375 * dot(n, float3(0.0, -0.6401844024658203125, 0.76822125911712646484375))));
    a += (float4(0.550000011920928955078125, 0.64999997615814208984375, 0.550000011920928955078125, 0.60000002384185791015625) * round_);
    float3 _2686 = g;
    float2 _2688 = _2686.xy + (float2(0.4199999868869781494140625, 0.1599999964237213134765625) * round_);
    g.x = _2688.x;
    g.y = _2688.y;
    a *= mix(open, 1.0, 0.3499999940395355224609375);
    float3 _2699 = g;
    float2 _2701 = _2699.xy * mix(open, 1.0, 0.3499999940395355224609375);
    g.x = _2701.x;
    g.y = _2701.y;
    out.tint = float4(sqrt(c), 1.0);
    out.litA = sqrt(fast::clamp(a * 0.5, float4(0.0), float4(1.0)));
    out.litB = float4(sqrt(fast::clamp(g.xy * 0.5, float2(0.0), float2(1.0))), sqrt(fast::clamp(glow, 0.0, 1.0)), 1.0);
    float3 plane = float3(0.16500000655651092529296875, 0.0, -0.185000002384185791015625);
    out.front = float4(smoothstep(plane + float3(0.01200000010430812835693359375), plane - float3(0.01200000010430812835693359375), float3(p.y)), 1.0);
    return out;
}

