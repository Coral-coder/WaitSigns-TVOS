#version 300 es
//#common
//#pops
// The sparks a pop throws: shot out of the wood, caught by the rising air, slowing, wavering and burning
// out. Each is a short streak, as long as the way it went in the last fiftieth of a second.
out vec2 at;
out float hot;

const vec2 SEEN = vec2(1.5213, 0.8557);
const vec2 SEEN_AT = vec2(-0.76065, -0.0560);
const int EACH = 20;     // most sparks from one pop

vec2 path(int i, vec4 r, float age) {
    vec2 out_ = popHow[i].zw * (0.5 + 0.7 * r.y) + vec2(r.x - 0.5, r.w * 0.9) * (0.7 + 0.8 * popAt[i].w);
    float drag = 3.2;
    vec2 p = popAt[i].xy + out_ * (1.0 - exp(-age * drag)) / drag;
    p.y += (0.45 + 0.75 * r.z) * (age - (1.0 - exp(-age * 2.0)) / 2.0);
    p.x += 0.030 * age * sin(age * (8.0 + 9.0 * r.z) + r.w * 6.3) + 0.05 * age * sin(age * 2.6 + r.x * 6.3) + 0.004 * sin(age * 31.0 + r.y * 9.0) * age;
    return p;
}

void main() {
    int i = gl_VertexID / (6 * EACH), n = (gl_VertexID / 6) % EACH, k = gl_VertexID % 6;
    vec2 corner = vec2((k == 1 || k == 2 || k == 4) ? 1.0 : -1.0, (k == 2 || k == 4 || k == 5) ? 1.0 : -1.0);
    float num = popHow[i].x + float(n) * 1.618, age = popAt[i].z, s = popAt[i].w;
    vec4 r = vec4(hash1(vec2(num, 1.0)), hash1(vec2(num, 2.7)), hash1(vec2(num, 5.1)), hash1(vec2(num, 8.9)));
    float life = 0.25 + (0.5 + 1.5 * s) * r.z * r.x + 0.55 * r.y * s;
    float on = step(0.001, s) * step(float(n), float(EACH) * s * 1.02 - 0.2) * step(age, life);
    float q = clamp(age / life, 0.0, 1.0);
    vec2 a = path(i, r, max(age - 0.020, 0.0)), b = path(i, r, age), d = b - a;
    float len = length(d);
    d = len > 1e-5 ? d / len : vec2(0.0, 1.0);
    float big = (0.0011 + 0.0014 * r.w * r.w + 0.0006 * s) * (1.0 - 0.55 * q);
    vec2 m = mix(a, b, 0.5 + 0.5 * corner.y) + d * corner.y * big + vec2(-d.y, d.x) * corner.x * big;
    vec2 p = ((m - SEEN_AT) / SEEN - view.xy - 0.5) * view.z + 0.5;
    at = corner;
    hot = on * (1.0 - q * q) * (0.72 + 0.28 * sin(age * 47.0 + r.x * 20.0));
    gl_Position = vec4(on > 0.5 ? p * 2.0 - 1.0 : vec2(-3.0), 0.0, 1.0);
}
