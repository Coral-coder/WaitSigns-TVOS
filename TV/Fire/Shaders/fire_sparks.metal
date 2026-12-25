// Made by Art/Fire/metal.py from spark.vert. Change that, not this.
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

struct fire_sparks_out
{
    float2 at [[user(locn0)]];
    float hot [[user(locn1)]];
    float4 gl_Position [[position]];
};

static inline __attribute__((always_inline))
float hash1(thread const float2& p)
{
    float3 q = fract(p.xyx * float3(0.103100001811981201171875, 0.10300000011920928955078125, 0.097300000488758087158203125));
    q += float3(dot(q, q.yzx + float3(33.3300018310546875)));
    return fract((q.x + q.y) * q.z);
}

static inline __attribute__((always_inline))
float2 path(thread const int& i, thread const float4& r, thread const float& age, constant Pops& v_66)
{
    float2 out_ = (v_66.popHow[i].zw * (0.5 + (0.699999988079071044921875 * r.y))) + (float2(r.x - 0.5, r.w * 0.89999997615814208984375) * (0.699999988079071044921875 + (0.800000011920928955078125 * v_66.popAt[i].w)));
    float drag = 3.2000000476837158203125;
    float2 p = v_66.popAt[i].xy + ((out_ * (1.0 - exp((-age) * drag))) / float2(drag));
    p.y += ((0.449999988079071044921875 + (0.75 * r.z)) * (age - ((1.0 - exp((-age) * 2.0)) / 2.0)));
    p.x += ((((0.02999999932944774627685546875 * age) * sin((age * (8.0 + (9.0 * r.z))) + (r.w * 6.30000019073486328125))) + ((0.0500000007450580596923828125 * age) * sin((age * 2.599999904632568359375) + (r.x * 6.30000019073486328125)))) + ((0.0040000001899898052215576171875 * sin((age * 31.0) + (r.y * 9.0))) * age));
    return p;
}

vertex fire_sparks_out fire_sparks(constant Frame& _410 [[buffer(0)]], constant Pops& v_66 [[buffer(2)]], uint gl_VertexIndex [[vertex_id]])
{
    fire_sparks_out out = {};
    int i = int(gl_VertexIndex) / 120;
    int n = (int(gl_VertexIndex) / 6) % 20;
    int k = int(gl_VertexIndex) % 6;
    float2 corner = float2((((k == 1) || (k == 2)) || (k == 4)) ? 1.0 : (-1.0), (((k == 2) || (k == 4)) || (k == 5)) ? 1.0 : (-1.0));
    float num = v_66.popHow[i].x + (float(n) * 1.618000030517578125);
    float age = v_66.popAt[i].z;
    float s = v_66.popAt[i].w;
    float2 param = float2(num, 1.0);
    float2 param_1 = float2(num, 2.7000000476837158203125);
    float2 param_2 = float2(num, 5.099999904632568359375);
    float2 param_3 = float2(num, 8.8999996185302734375);
    float4 r = float4(hash1(param), hash1(param_1), hash1(param_2), hash1(param_3));
    float life = (0.25 + (((0.5 + (1.5 * s)) * r.z) * r.x)) + ((0.550000011920928955078125 * r.y) * s);
    float on = (step(0.001000000047497451305389404296875, s) * step(float(n), ((20.0 * s) * 1.019999980926513671875) - 0.20000000298023223876953125)) * step(age, life);
    float q = fast::clamp(age / life, 0.0, 1.0);
    int param_4 = i;
    float4 param_5 = r;
    float param_6 = fast::max(age - 0.0199999995529651641845703125, 0.0);
    float2 a = path(param_4, param_5, param_6, v_66);
    int param_7 = i;
    float4 param_8 = r;
    float param_9 = age;
    float2 b = path(param_7, param_8, param_9, v_66);
    float2 d = b - a;
    float len = length(d);
    float2 _342;
    if (len > 9.9999997473787516355514526367188e-06)
    {
        _342 = d / float2(len);
    }
    else
    {
        _342 = float2(0.0, 1.0);
    }
    d = _342;
    float big = ((0.0010999999940395355224609375 + ((0.0013999999500811100006103515625 * r.w) * r.w)) + (0.000600000028498470783233642578125 * s)) * (1.0 - (0.550000011920928955078125 * q));
    float2 m = (mix(a, b, float2(0.5 + (0.5 * corner.y))) + ((d * corner.y) * big)) + ((float2(-d.y, d.x) * corner.x) * big);
    float2 p = (((((m - float2(-0.760649979114532470703125, -0.056000001728534698486328125)) / float2(1.52129995822906494140625, 0.855700016021728515625)) - _410.view.xy) - float2(0.5)) * _410.view.z) + float2(0.5);
    out.at = corner;
    out.hot = (on * (1.0 - (q * q))) * (0.7200000286102294921875 + (0.2800000011920928955078125 * sin((age * 47.0) + (r.x * 20.0))));
    float2 _452;
    if (on > 0.5)
    {
        _452 = (p * 2.0) - float2(1.0);
    }
    else
    {
        _452 = float2(-3.0);
    }
    out.gl_Position = float4(_452, 0.0, 1.0);
    return out;
}

