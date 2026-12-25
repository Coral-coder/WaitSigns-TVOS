// Made by Art/Fire/metal.py from spark.frag. Change that, not this.
#include <metal_stdlib>
#include <simd/simd.h>

using namespace metal;

struct fire_spark_out
{
    float4 color [[color(0)]];
};

struct fire_spark_in
{
    float2 at [[user(locn0)]];
    float hot [[user(locn1)]];
};

fragment fire_spark_out fire_spark(fire_spark_in in [[stage_in]])
{
    fire_spark_out out = {};
    float a = ((1.0 - smoothstep(0.3499999940395355224609375, 1.0, abs(in.at.x))) * (1.0 - smoothstep(0.60000002384185791015625, 1.0, abs(in.at.y)))) * in.hot;
    out.color = float4(float3(1.0, 0.36000001430511474609375 + (0.4600000083446502685546875 * in.hot), 0.07999999821186065673828125 + ((0.4000000059604644775390625 * in.hot) * in.hot)) * a, a);
    return out;
}

