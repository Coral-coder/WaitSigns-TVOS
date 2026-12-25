// The fireplace as solid shapes: up to seven logs (each one piece, or two once it has burnt through), the
// iron grate, the bed of coals and ash, and the brick walls. Metres; x across, y away from you, z up.
layout(std140) uniform Pile {
    vec4 segA[14];    // one end of a piece (x, y, z) and its radius left, 0 when there is no such piece
    vec4 segB[14];    // the other end, and the radius the log had when it was new
    vec4 segU[14];    // where the piece lay along its log, from and to; how far burnt 0...1; its own number
    vec4 segR[14];    // how it is turned about its length (cos, sin); how hot; which ends are broken (1, 2, 3)
    vec4 bed;        // height of the coals, of the ash, how hot, how finely to look (steps)
    vec4 view_;      // how fine the pictures of bark, ends, brick and coal should be read (log2 of texels to a pixel)
    vec4 extra;      // whether the logs carry a brand; how deep the embers lie under ash; how far they are raked together; where the poker has swept to
};

uniform sampler2D barkTex;
uniform sampler2D reliefTex;    // bark's depth, burnt wood's depth, patches
uniform sampler2D endTex;       // a sawn end: its colour; then its grain, its splits and the brand
uniform sampler2D brickTex;
uniform sampler2D brickReliefTex;
uniform sampler2D coalTex;      // lumps' height, which lump, ash

const float TAU = 6.2831853;
vec3 pow2(vec3 v) { return v * v; }
const float GRATE = 0.115;

// Where a point is on a piece of log: along it, around it, and how far out from its heart.
// across: toward you, and up, once it has come to rest.
struct Spot { float u, v, out_, along, half_, under; vec2 across; };

// No log is a pipe. This is how one is bowed, in metres off a straight line, `x` along it from -1 to 1; and how thick it is
// there and on that side, beside what it is on the whole: thicker at one end, not quite round, swollen here and hollow there.
vec2 bowAt(float x, float k) {
    float w = k * 47.0;
    return vec2(cos(w), sin(w)) * (0.024 + 0.014 * fract(k * 9.1)) * (0.36 - x * x) + vec2(sin(w * 1.7), cos(w * 1.3)) * 0.007 * sin(x * 5.2 + w);
}
float girthAt(float u, float a, float k) {
    float g = 1.0 + 0.24 * (fract(k * 13.7) < 0.5 ? u : -u) + 0.055 * sin(u * 10.0 + k * 21.0) + 0.030 * sin(u * 19.0 - k * 33.0);
    g += (0.070 + 0.035 * sin(u * 5.0 + k * 12.0)) * sin(a * 2.0 + k * 9.0 + u * 2.5) + 0.045 * sin(a * 3.0 - k * 5.0 + u * 8.0) + 0.022 * sin(a * 5.0 + k * 17.0 - u * 13.0);
    return g;
}

Spot spotOn(vec3 p, int i) {
    vec3 a = segA[i].xyz, b = segB[i].xyz, d = b - a;
    float len = max(length(d), 1e-4); d /= len;
    float t = dot(p - a, d);
    vec3 o = p - a - d * t;
    vec3 side = normalize(cross(vec3(0, 0, 1), d)), top = cross(d, side);
    float y = dot(o, side), z = dot(o, top), c = segR[i].x, s = segR[i].y;
    Spot r;
    r.u = mix(segU[i].x, segU[i].y, t / len);
    r.across = vec2(-(y * c - z * s), y * s + z * c) - bowAt(r.u / 0.44, segU[i].w);
    r.v = atan(r.across.y, -r.across.x) / TAU + 0.5;
    r.out_ = length(r.across);
    r.along = t - 0.5 * len;
    r.half_ = 0.5 * len;
    r.under = -o.z / max(length(o), 1e-4);
    return r;
}

// Each log shows its own side of the bark, and some lie the other way round.
vec2 skinAt(Spot s, int i) { return vec2((fract(segU[i].w * 5.3) < 0.5 ? s.u : -s.u) / 0.96 + 0.5, s.v + segU[i].w * 0.61); }

// Everything about how a log burns follows from one thing: how long ago this very spot caught, as a share of the
// log's life; below zero, it has yet to. Fire takes hold underneath, in the middle, and creeps along and up, ragged.
float sinceAt(float u, float under, int i, float wild) {
    float x = (u - 0.05 * sin(segU[i].w * 40.0)) / 0.45;
    return segU[i].z - (0.002 + (0.006 + 0.15 * x * x + 0.030 * (1.0 - under)) * (0.15 + 1.7 * wild));
}
float burntAt(Spot s, int i, float wild) { return clamp(sinceAt(s.u, s.under, i, wild) * 1.55, 0.0, 1.0); }
// How black it is, how much burning gas it gives off, and how hot its embers are.
float charOf(float b) { return smoothstep(0.002, 0.040, b); }
float gasOf(float since) { return smoothstep(0.0, 0.020, since) * (1.0 - 0.82 * smoothstep(0.26, 0.50, since)) * (1.0 - smoothstep(0.55, 0.82, since)); }
// Gas does not come out evenly but from vents that open, wander and close as the log burns down.
float ventAt(float u, float v, int i) { return smoothstep(0.34, 0.60, fbm(vec2(u * 9.0, v * 4.0 + segU[i].z * 5.0) + segU[i].w * 50.0)); }

// The saw cut the ends at a slant that faces you. How far out from the cut a point is, and where on it.
const vec2 CUT = vec2(0.8988, 0.4384);
float cutAt(Spot s) { return (abs(s.along) - s.half_) * CUT.x + s.across.x * CUT.y; }
vec2 faceAt(Spot s) { return vec2((s.along < 0.0 ? s.across.x : -s.across.x) / CUT.x, -s.across.y) / 0.24 + 0.5; }

// The mark a hot iron leaves on the end of a log, 0...1, where the end is seen at `f`. Logs take turns: three triangles, one
// over two, that touch at their corners round an empty one; or three equal circles, two over one, that touch.
float stampAt(vec2 f, float num) {
    vec2 q = vec2(f.x - 0.5, 0.5 - f.y);
    // An iron never presses quite evenly, and the edges char a little ragged.
    q += 0.010 * (vec2(vnoise(f * 38.0 + num * 90.0), vnoise(f * 38.0 + num * 90.0 + 31.0)) - 0.5);
    float d;
    if (num < 0.5) {
        q.y += 0.018;
        float side = abs(q.x) * 0.8660;
        d = max(max(-q.y, q.y * 0.5 + side) - 0.0925, 0.04625 - max(q.y, side - q.y * 0.5));
    } else {
        d = min(length(vec2(abs(q.x) - 0.092, q.y - 0.0531)), length(vec2(q.x, q.y + 0.1062))) - 0.092;
    }
    return (1.0 - smoothstep(-0.011, 0.009, d)) * clamp(0.60 + 0.65 * vnoise(f * 7.0 + num * 50.0), 0.0, 1.0);
}

float logShape(vec3 p, int i) {
    float r0 = segB[i].w, left = segA[i].w;
    if (left <= 0.0) return 9.0;
    // Most points are nowhere near it, and that is quick to tell.
    vec3 d_ = segB[i].xyz - segA[i].xyz; float len_ = max(length(d_), 1e-4); d_ /= len_;
    float t_ = dot(p - segA[i].xyz, d_), far = max(length(p - segA[i].xyz - d_ * t_) - r0 * 1.62, abs(t_ - 0.5 * len_) - 0.5 * len_ - 0.05);
    if (far > 0.05) return far;
    Spot s = spotOn(p, i);
    float rough = max(s.out_ - r0 * 1.42, abs(s.along) - s.half_ - 0.05);
    if (rough > 0.05) return rough;
    vec3 rel = textureLod(reliefTex, skinAt(s, i), view_.x).rgb;
    float b = burntAt(s, i, rel.b);
    float ch = charOf(b);
    float a = s.v * TAU, k = segU[i].w;
    float r = r0 * (girthAt(s.u, a, k) - 0.16 * b * smoothstep(0.42, 0.62, rel.b) + 0.022 * sin(s.u * 23.0 + a + k * 3.0));
    vec2 kn = vec2((s.u - 0.22 * sin(k * 33.0)) / 0.050, sin((a - k * 17.0) * 0.5) * 2.0 * r0 / 0.045);
    float kd = dot(kn, kn);
    r += r0 * (0.16 * exp(-kd) - 0.10 * exp(-kd * 6.0)) * (1.0 - b);
    // Where a branch was sawn off, a stub is left, with the bark swollen round it.
    vec2 st = vec2((s.u - 0.27 * cos(k * 61.0)) / 0.034, sin((a - k * 29.0 - 0.6) * 0.5) * 2.0 * r0 / 0.034);
    float sd = dot(st, st);
    r += r0 * (0.34 * exp(-sd * sd * 0.5) + 0.10 * exp(-sd * 0.25)) * (1.0 - 0.6 * b);
    r *= mix(1.0, left / r0, 1.0) * (1.0 - 0.34 * smoothstep(0.20, 1.0, b));
    r += mix(0.0175 * (rel.r - 0.58), 0.0125 * (rel.g - 0.78) * (1.0 + 0.8 * b), ch);
    float broken = segR[i].w, cap;
    bool jag = s.along < 0.0 ? (broken == 1.0 || broken == 3.0) : broken >= 2.0;
    if (jag) {
        cap = abs(s.along) - s.half_ - (rel.b - 0.62) * 0.17 - (rel.g - 0.6) * 0.03 - 0.022 * sin(a * 2.0 + k * 7.0) + 0.02;
    } else {
        vec2 f = faceAt(s);
        vec3 e = textureLod(endTex, vec2(0.5 + clamp(f.x, 0.002, 0.998) * 0.5, clamp(f.y, 0.002, 0.998)), view_.y).rgb;
        cap = cutAt(s) + 0.0016 * (1.0 - e.g) + 0.0009 * (extra.x > 0.5 ? smoothstep(0.15, 0.7, stampAt(f, k)) : 0.0) * (1.0 - burntAt(s, i, 0.5)) + 0.02 * smoothstep(0.3, 1.0, burntAt(s, i, 0.5)) + 0.010 * burntAt(s, i, 0.5) * (fbm(f * 7.0 + k * 40.0) - 0.45);
    }
    // Edges worn round, more so once burnt.
    float w = 0.006 + 0.016 * b;
    vec2 q = vec2(s.out_ - r, cap) + w;
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - w;
}

// A forged bar, square: how far off its middle line a point is one way and the other.
float square(float a, float b, float h) { vec2 q = abs(vec2(a, b)) - h + 0.0022; return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - 0.0022; }
float line(vec2 p, vec2 a, vec2 b) { vec2 d = b - a; return length(p - a - d * clamp(dot(p - a, d) / dot(d, d), 0.0, 1.0)); }
float blend(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }

// The rack: seven bars forged by hand, no two bent quite alike, welded on two long ones that stand on four feet.
float grateShape(vec3 p) {
    if (p.z > 0.26 || abs(p.x) > 0.56) return max(p.z - 0.20, abs(p.x) - 0.52);
    float n = clamp(floor(p.x / 0.1333 + 0.5), -3.0, 3.0), k = hash1(vec2(n, 3.0)) - 0.5, j = hash1(vec2(n, 8.0)) - 0.5;
    // Along the hearth and up: level under the logs, then bent up at both ends, and drawn out thinner to the tip.
    float top = 0.066 + 0.016 * k, tall = p.z - GRATE + 0.012;
    vec2 q = vec2(p.y, tall);
    float bent = blend(line(q, vec2(-0.196, 0.0), vec2(0.246, 0.0)), line(q, vec2(-0.200, 0.004), vec2(-0.222 - 0.012 * j, top)), 0.030);
    bent = min(bent, line(q, vec2(0.246, 0.0), vec2(0.268, 0.070)));
    float thin = 0.0092 - 0.0036 * smoothstep(0.030, 0.075, tall);
    float d = square(p.x - n * 0.1333 - 0.010 * j * smoothstep(0.0, 0.07, tall) - 0.004 * k, bent, thin);
    // The two long ones, and the feet, splayed.
    float x = abs(p.x), y = p.y < 0.025 ? p.y + 0.13 : p.y - 0.18;
    float long_ = max(square(y, p.z - GRATE + 0.030, 0.0100), x - 0.462 - 0.006 * k);
    vec2 f = vec2(x, p.z);
    float foot = min(line(f, vec2(0.405, GRATE - 0.030), vec2(0.428, 0.014)), line(f, vec2(0.428, 0.014), vec2(0.462, 0.008)));
    long_ = blend(long_, square(y, foot, 0.0096), 0.010);
    d = blend(d, long_, 0.008);
    // Hammer marks, and scale from years of heat.
    return d - 0.0022 * vnoise(vec2(p.x + p.z * 0.7, p.y + p.z) * 74.0) - 0.0009 * vnoise(p.xy * 260.0 + p.z * 190.0) + 0.0012;
}

float heap(vec2 p) {
    // Raked together, it stands higher and closer.
    vec2 q = vec2(p.x / mix(0.30, 0.135, extra.z), (p.y - 0.02) / mix(0.135, 0.095, extra.z));
    return exp(-dot(q, q)) * mix(1.0, 1.7, extra.z);
}

// The floor is brick too, laid flat; ash lies on it only round about the coals, thinning out in drifts.
vec2 floorAt(vec2 p) { return vec2(p.x + 0.07, (p.y + 1.0) * 0.62); }
// How much of the ash is still there: the poker sweeps it away, and it takes an hour or more to gather again.
float keptAt(float x) { return smoothstep(0.0, 0.005, bed.y) * mix(1.0, 0.10, smoothstep(-0.02, 0.02, x - extra.w)); }
float ashOn(vec2 p, vec3 c) {
    vec2 q = p * vec2(2.9, 5.6) - vec2(0.0, 0.10);
    return smoothstep(0.16, 0.60, exp(-dot(q, q)) + 0.55 * (c.b - 0.5) + 0.35 * (c.g - 0.5) * (1.0 - c.b)) * keptAt(p.x);
}
float bedHeight(vec2 p) {
    vec3 c = textureLod(coalTex, p * 2.0, view_.w).rgb;
    float h = heap(p), on = ashOn(p, c);
    float lumps = c.r * (0.026 * smoothstep(0.02, 0.35, h) * min(1.0, bed.x * 16.0) + 0.007 * on);
    return bed.x * h + bed.y * on * (0.65 + 0.7 * c.b) + lumps + 0.0085 * (1.0 - 0.8 * on) * textureLod(brickReliefTex, floorAt(p) / vec2(2.4, 1.2), view_.z).r;
}

float bedShape(vec3 p) {
    if (p.z > 0.14) return p.z - 0.12;
    return (p.z - bedHeight(p.xy)) * 0.55;
}

// Bricks: x and z on the wall in metres, and how far in front of it p is.
const vec2 BACK = vec2(0.5055, 0.54);           // where the wall at the back meets them
const vec2 SPLAY = vec2(0.46483, -0.88539);     // the side walls run out and toward you
vec3 wallAt(vec3 p) {
    vec3 r = vec3(p.x + 1.2, p.z + 0.05, BACK.y - p.y);
    vec2 q = vec2(abs(p.x), p.y) - BACK;
    float s = -(q.x * -SPLAY.y + q.y * SPLAY.x);
    if (s < r.z) r = vec3(dot(q, SPLAY) + (p.x > 0.0 ? 1.83 : 0.33), p.z + 0.05, s);
    // Old bricks: worn, chipped edges.
    if (r.z < 0.022) r.xy += 0.0115 * (textureLod(brickReliefTex, r.xy * vec2(3.1, 5.3) + 0.37, view_.z + 1.0).gb - 0.5);
    return r;
}

float wallShape(vec3 p) {
    vec3 w = wallAt(p);
    if (w.z > 0.022) return w.z - 0.012;
    return (w.z - 0.0085 * textureLod(brickReliefTex, w.xy / vec2(2.4, 1.2), view_.z).r - 0.0030 * textureLod(brickReliefTex, w.xy * 2.3, view_.z).b) * 0.8;
}

float logsShape(vec3 p) {
    float d = 9.0;
    for (int i = 0; i < 14; i++) { if (segA[i].w <= 0.0) break; d = min(d, logShape(p, i)); }
    return d;
}

// Which pieces of log a line from `o`, `len` long, comes near to, one bit to each: `more` metres beyond how thick the thickest is.
// Along a line most of the pile is out of the way, and needn't be asked at every step.
int nearTo(vec3 o, vec3 dir, float len, float more) {
    int near_ = 0;
    for (int i = 0; i < 14; i++) {
        if (segA[i].w <= 0.0) break;
        vec3 a = segA[i].xyz, d = segB[i].xyz - a; float long_ = max(length(d), 1e-4); d /= long_;
        vec3 w = a - o; float c = dot(dir, d), s = clamp((c * dot(w, dir) - dot(w, d)) / max(1.0 - c * c, 0.02), 0.0, long_);
        float t = clamp(dot(a + d * s - o, dir), 0.0, len);
        s = clamp(dot(o + dir * t - a, d), 0.0, long_);
        if (length(o + dir * t - a - d * s) < segB[i].w * 1.62 + more) near_ |= 1 << i;
    }
    return near_;
}

float shape(vec3 p) { return min(min(logsShape(p) * 0.72, grateShape(p)), min(bedShape(p), wallShape(p))); }

// A log as a shadow sees it: its girth and length and how thin it has burnt, without its bark.
float logPlain(vec3 p, int i) {
    float left = segA[i].w;
    if (left <= 0.0) return 9.0;
    vec3 d = segB[i].xyz - segA[i].xyz; float len = max(length(d), 1e-4); d /= len;
    float t = dot(p - segA[i].xyz, d), u = mix(segU[i].x, segU[i].y, clamp(t / len, 0.0, 1.0)), age = segU[i].z;
    float b = clamp(sinceAt(u, 0.3, i, 0.5) * 1.55, 0.0, 1.0);
    vec3 side = normalize(cross(vec3(0, 0, 1), d)), top = cross(d, side); vec2 bow = bowAt(u / 0.44, segU[i].w);
    float c = segR[i].x, s = segR[i].y;
    // The other way about from spotOn: from the log's own sides back to the room's.
    vec3 mid = segA[i].xyz + d * t + side * (-bow.x * c + bow.y * s) + top * (bow.x * s + bow.y * c);
    vec2 q = vec2(length(p - mid) - left * 0.90 * girthAt(u, 0.0, segU[i].w) * (1.0 - 0.34 * smoothstep(0.20, 1.0, b)), abs(t - 0.5 * len) - 0.5 * len + 0.004);
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0));
}

// What throws shadows and hides light: everything but the walls, which only catch it.
float blocks(vec3 p, int of) {
    float d = min(grateShape(p), bedShape(p));
    for (int i = 0; i < 14; i++) { if (segA[i].w <= 0.0) break; if ((of >> i & 1) != 0) d = min(d, logPlain(p, i)); }
    return d;
}
