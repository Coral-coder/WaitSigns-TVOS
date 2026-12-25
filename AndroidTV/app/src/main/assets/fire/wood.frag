#version 300 es
//#common
//#pile
// Where burning gas leaves the wood and the coals, for each of the three sheets of flame.
in vec2 uv;
out vec4 color;

const vec3 EYE = vec3(0.0, -2.62, 0.50);
const vec2 SEEN = vec2(1.5213, 0.8557);
const vec2 SEEN_AT = vec2(-0.76065, -0.0560);

float giveAt(float y, float sheet) {
    vec2 m = BOX_AT + uv * BOX;
    vec2 s = ((m - SEEN_AT) / SEEN) * 2.0 - 1.0;
    vec3 fwd = normalize(vec3(0.0, 0.0, 0.375) - EYE), right = vec3(1, 0, 0), up = cross(right, fwd);
    vec3 dir = fwd + right * s.x * 0.290323 + up * s.y * 0.163306;
    vec3 p = EYE + dir * ((y - EYE.y) / dir.y);
    float sum = 0.0;
    for (int i = 0; i < 6; i++) {
        float left = segA[i].w;
        if (left <= 0.0) continue;
        Spot q = spotOn(p, i);
        float age = segU[i].z;
        float r = left * (1.0 - 0.25 * age);
        // Fire takes hold in the middle of a log and spreads; near the end only stubs are left to burn.
        float reach = 0.10 + 0.32 * smoothstep(0.0, 0.16, age);
        float along = smoothstep(reach + 0.10, reach - 0.10, abs(q.u)) * step(abs(q.along), q.half_ + 0.01);
        float strength = smoothstep(0.0, 0.05, age) * (1.0 - smoothstep(0.55, 0.97, age)) * segR[i].z;
        float d = abs(q.out_ - r - 0.004);
        // A log not quite on this sheet still feeds it a little, from its nearest side.
        float skin = exp(-d * d / (2.0 * 0.011 * 0.011)) + (0.60 * exp(-pow(max(q.out_ - r, 0.0) / 0.036, 2.0)) + 0.16 * exp(-pow(max(q.out_ - r, 0.0) / 0.085, 2.0))) * step(r * 0.8, q.out_);
        float side = sheet > 1.5 ? mix(0.30, 1.0, smoothstep(-0.5, 0.7, q.under)) * 1.05 : 0.62 + 0.38 * abs(q.under);
        sum = max(sum, along * strength * skin * side);
    }
    float z = p.z - (0.030 + bed.x);
    sum = max(sum, (sheet > 1.5 ? 0.10 : 0.34) * bed.z * exp(-z * z / (2.0 * 0.012 * 0.012)) * smoothstep(0.34, 0.12, abs(p.x)));
    return min(sum, 1.0);
}

void main() { color = vec4(giveAt(0.165, 0.0), giveAt(0.0, 1.0), giveAt(-0.185, 2.0), 1.0); }
