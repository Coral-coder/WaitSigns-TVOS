// Made by Art/Fire/metal.py from wood.frag. Change that, not this.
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

struct fire_wood_out
{
    float4 color [[color(0)]];
};

struct fire_wood_in
{
    float2 uv [[user(locn0)]];
};

static inline __attribute__((always_inline))
Spot spotOn(thread const float3& p, thread const int& i, constant Pile& v_34)
{
    float3 a = v_34.segA[i].xyz;
    float3 b = v_34.segB[i].xyz;
    float3 d = b - a;
    float len = fast::max(length(d), 9.9999997473787516355514526367188e-05);
    d /= float3(len);
    float t = dot(p - a, d);
    float3 o = (p - a) - (d * t);
    float3 side = fast::normalize(cross(float3(0.0, 0.0, 1.0), d));
    float3 top = cross(d, side);
    float y = dot(o, side);
    float z = dot(o, top);
    float c = v_34.segR[i].x;
    float s = v_34.segR[i].y;
    Spot r;
    r.u = mix(v_34.segU[i].x, v_34.segU[i].y, t / len);
    r.across = float2(-((y * c) - (z * s)), (y * s) + (z * c));
    r.v = (precise::atan2(r.across.y, -r.across.x) / 6.283185482025146484375) + 0.5;
    r.out_ = length(float2(y, z));
    r.along = t - (0.5 * len);
    r.half_ = 0.5 * len;
    r.under = (-o.z) / fast::max(length(o), 9.9999997473787516355514526367188e-05);
    return r;
}

static inline __attribute__((always_inline))
float giveAt(thread const float& y, thread const float& sheet, constant Pile& v_34, thread float2& uv)
{
    float2 m = float2(-0.680000007152557373046875, 0.0) + (uv * float2(1.36000001430511474609375, 1.019999980926513671875));
    float2 s = (((m - float2(-0.760649979114532470703125, -0.056000001728534698486328125)) / float2(1.52129995822906494140625, 0.855700016021728515625)) * 2.0) - float2(1.0);
    float3 fwd = float3(0.0, 0.99886381626129150390625, -0.04765571653842926025390625);
    float3 right = float3(1.0, 0.0, 0.0);
    float3 up = cross(right, fwd);
    float3 dir = (fwd + ((right * s.x) * 0.2903229892253875732421875)) + ((up * s.y) * 0.1633059978485107421875);
    float3 p = float3(0.0, -2.61999988555908203125, 0.5) + (dir * ((y - (-2.61999988555908203125)) / dir.y));
    float sum = 0.0;
    float _367;
    for (int i = 0; i < 6; i++)
    {
        float left = v_34.segA[i].w;
        if (left <= 0.0)
        {
            continue;
        }
        float3 param = p;
        int param_1 = i;
        Spot q = spotOn(param, param_1, v_34);
        float age = v_34.segU[i].z;
        float r = left * (1.0 - (0.25 * age));
        float reach = 0.100000001490116119384765625 + (0.319999992847442626953125 * smoothstep(0.0, 0.1599999964237213134765625, age));
        float along = smoothstep(reach + 0.100000001490116119384765625, reach - 0.100000001490116119384765625, abs(q.u)) * step(abs(q.along), q.half_ + 0.00999999977648258209228515625);
        float strength = (smoothstep(0.0, 0.0500000007450580596923828125, age) * (1.0 - smoothstep(0.550000011920928955078125, 0.9700000286102294921875, age))) * v_34.segR[i].z;
        float d = abs((q.out_ - r) - 0.0040000001899898052215576171875);
        float skin = exp(((-d) * d) / 0.00024199999461416155099868774414062) + (((0.60000002384185791015625 * exp(-pow(fast::max(q.out_ - r, 0.0) / 0.03599999845027923583984375, 2.0))) + (0.1599999964237213134765625 * exp(-pow(fast::max(q.out_ - r, 0.0) / 0.085000000894069671630859375, 2.0)))) * step(r * 0.800000011920928955078125, q.out_));
        if (sheet > 1.5)
        {
            _367 = mix(0.300000011920928955078125, 1.0, smoothstep(-0.5, 0.699999988079071044921875, q.under)) * 1.0499999523162841796875;
        }
        else
        {
            _367 = 0.62000000476837158203125 + (0.37999999523162841796875 * abs(q.under));
        }
        float side = _367;
        sum = fast::max(sum, ((along * strength) * skin) * side);
    }
    float z = p.z - (0.02999999932944774627685546875 + v_34.bed.x);
    sum = fast::max(sum, ((((sheet > 1.5) ? 0.100000001490116119384765625 : 0.3400000035762786865234375) * v_34.bed.z) * exp(((-z) * z) / 0.00028800001018680632114410400390625)) * smoothstep(0.3400000035762786865234375, 0.119999997317790985107421875, abs(p.x)));
    return fast::min(sum, 1.0);
}

fragment fire_wood_out fire_wood(fire_wood_in in [[stage_in]], constant Pile& v_34 [[buffer(1)]])
{
    fire_wood_out out = {};
    float param = 0.16500000655651092529296875;
    float param_1 = 0.0;
    float param_2 = 0.0;
    float param_3 = 1.0;
    float param_4 = -0.185000002384185791015625;
    float param_5 = 2.0;
    out.color = float4(giveAt(param, param_1, v_34, in.uv), giveAt(param_2, param_3, v_34, in.uv), giveAt(param_4, param_5, v_34, in.uv), 1.0);
    return out;
}

