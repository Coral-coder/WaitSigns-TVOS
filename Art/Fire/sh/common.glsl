// Shared by every pass. Lengths are metres, speeds metres a second, so the fire moves at its real pace.
precision highp float;
precision highp sampler2D;

layout(std140) uniform Frame {
    vec4 grid;     // 1 / air grid, 1 / flame grid
    vec4 now;      // seconds, step, this sheet of flame (0 back, 1 middle, 2 front), a number for this run
    vec4 view;     // slow wander of the picture (x, y), its scale (in push and burn: how tall the flames stand), screen width / height
    vec4 mood;     // vigour (in scene.frag: the dusk in the room before the fire has caught), how bright a fire the eye is used to, how many pops, how hot the coals are
};

// The flames live in a box in front of the bricks, wider and taller than the logs.
const vec2 BOX = vec2(1.36, 1.02);
const vec2 BOX_AT = vec2(-0.68, 0.0);
const vec2 SEEN = vec2(1.5364, 0.8733);     // metres across and up the picture at the fire
const vec2 SEEN_AT = vec2(-0.76819, -0.1167);
// Where you sit, and what you look at: a little down, so that the hearth lies there as a floor.
const vec3 EYE = vec3(0.0, -2.62, 0.70);
const vec3 AIM = vec3(0.0, 0.0, 0.330);
// How far back each sheet of flame stands: behind the logs, among them, and right before them, inside the rack.
const vec3 SHEETS = vec3(0.165, 0.0, -0.187);
// The part of the picture that the flames' light is worked out for.
const vec2 FIELD = vec2(1.60, 0.92);
const vec2 FIELD_AT = vec2(-0.80, -0.08);

float hash1(vec2 p) {
    vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

float vnoise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    return mix(mix(hash1(i), hash1(i + vec2(1, 0)), f.x), mix(hash1(i + vec2(0, 1)), hash1(i + vec2(1, 1)), f.x), f.y);
}

float fbm(vec2 p) {
    float s = 0.0, a = 0.5;
    for (int i = 0; i < 4; i++) { s += a * vnoise(p); p = mat2(1.6, 1.2, -1.2, 1.6) * p + 7.3; a *= 0.5; }
    return s;
}

// Picks this sheet's channel out of a picture that holds all three.
float pick(vec3 c, float sheet) { return sheet < 0.5 ? c.r : (sheet < 1.5 ? c.g : c.b); }

// The light a scrap of burning gas gives off: soot glowing at its own heat, red at the cooling edge,
// orange, then the bright yellow of the thick of it. A trace of blue where fresh gas has yet to soot up.
vec3 glowOf(vec2 f) {
    float t = f.y;
    float soot = smoothstep(0.15, 0.38, t) * smoothstep(0.05, 0.32, f.x);
    vec3 c = mix(vec3(1.0, 0.105, 0.007), vec3(1.0, 0.200, 0.013), smoothstep(0.12, 0.50, t));
    c = mix(c, vec3(1.0, 0.335, 0.030), smoothstep(0.42, 0.95, t));
    c.gb *= mix(0.45, 1.0, soot);   // thin wisps are redder than the thick of it
    c = mix(c, vec3(1.0, 0.44, 0.062), smoothstep(0.66, 1.10, t));
    float power = (0.08 + 6.4 * t * t * t * t) * (0.16 + 0.84 * smoothstep(0.05, 0.95, f.x));
    vec3 blue = vec3(0.03, 0.09, 0.42) * smoothstep(0.03, 0.18, t) * (1.0 - smoothstep(0.18, 0.45, t)) * smoothstep(0.55, 1.0, f.x);
    return c * power * soot + blue * 0.35;
}
