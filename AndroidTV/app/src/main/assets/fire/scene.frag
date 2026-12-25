#version 300 es
//#common
//#pops
// The finished picture, drawn at the screen's own resolution: the room lit by this moment's fire, then the
// flames, each sheet behind the logs that stand in front of it.
uniform sampler2D tintTex;    // what colour everything is
uniform sampler2D litATex;    // how the fire lights it from the left, middle, right and up high
uniform sampler2D litBTex;    // from the flames in front; from the coals; and where it glows itself
uniform sampler2D frontTex;   // what stands in front of each sheet of flame
uniform sampler2D flame0Tex;
uniform sampler2D flame1Tex;
uniform sampler2D flame2Tex;
uniform sampler2D glowTex;
uniform sampler2D lightTex;
in vec2 uv;
out vec4 color;

const vec2 SEEN = vec2(1.5213, 0.8557);     // metres across and up the picture at the fire
const vec2 SEEN_AT = vec2(-0.76065, -0.0560);

// Smooth between the simulation's points, so an edge stays a clean curve at any size.
vec2 soft(sampler2D t, vec2 p) {
    vec2 s = p / grid.zw - 0.5, i = floor(s), f = s - i;
    vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
    vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f);
    vec2 w12 = w1 + w2, o = w2 / w12;
    vec2 p0 = (i - 0.5) * grid.zw, p3 = (i + 2.5) * grid.zw, p12 = (i + 0.5 + o) * grid.zw;
    vec2 r = texture(t, vec2(p12.x, p0.y)).xy * w12.x * w0.y + texture(t, vec2(p0.x, p12.y)).xy * w0.x * w12.y
           + texture(t, p12).xy * w12.x * w12.y + texture(t, vec2(p3.x, p12.y)).xy * w3.x * w12.y
           + texture(t, vec2(p12.x, p3.y)).xy * w12.x * w3.y;
    float k = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
    return max(r / k, 0.0);
}

vec2 lamp(float n) { return texture(lightTex, vec2((n + 0.5) / 4.0, 0.5)).xy; }

void main() {
    vec2 p = (uv - 0.5) / view.z + 0.5 + view.xy;
    vec2 m = SEEN_AT + p * SEEN;
    vec2 b = (m - BOX_AT) / BOX;
    float inside = step(0.0, b.x) * step(b.x, 1.0) * step(0.0, b.y) * step(b.y, 1.0);

    vec2 f0 = soft(flame0Tex, b) * inside, f1 = soft(flame1Tex, b) * inside, f2 = soft(flame2Tex, b) * inside;

    // Hot air bends what is seen through it.
    vec2 e = vec2(0.006, 0.0);
    float hx = texture(flame0Tex, b + e.xy).y - texture(flame0Tex, b - e.xy).y;
    float hy = texture(flame0Tex, b + e.yx).y - texture(flame0Tex, b - e.yx).y;
    vec2 q = p + vec2(hx, hy) * 0.0022 * inside;

    vec3 tint = texture(tintTex, q).rgb; tint *= tint;
    vec4 a = texture(litATex, q); a *= a;
    vec3 c = texture(litBTex, q).rgb; c *= c;
    vec3 front = texture(frontTex, p).rgb;

    // Embers breathe: slow waves of heat across them, quicker flickers down in the cracks.
    float t = now.x;
    float breath = 0.50 + 0.75 * fbm(vec2(m.x * 9.0 + t * 0.10, m.y * 11.0 - t * 0.16)) + 0.35 * (vnoise(vec2(m.x * 46.0, m.y * 46.0 + t * 0.9)) - 0.5);
    breath *= 0.86 + 0.14 * sin(t * 0.83 + m.x * 6.0);
    float bed = 0.85 + 0.15 * sin(t * 0.71) + 0.10 * sin(t * 1.93 + 1.0);

    vec2 l0 = lamp(0.0), l1 = lamp(1.0), l2 = lamp(2.0), l3 = lamp(3.0);
    float fore = l0.y + l1.y * 1.3 + l2.y;
    // The flash of each pop, on what is around it.
    float flash = 0.0, spot = 0.0;
    for (int i = 0; i < 12; i++) {
        float s_ = popAt[i].w;
        if (s_ <= 0.0 || popAge(i) > 0.4) break;
        vec2 d = m - popAt[i].xy; float f = s_ * exp(-popAge(i) * 17.0), r = dot(d, d);
        flash += f * 0.05 / (0.05 + r); spot += f * exp(-r / 0.0011);
    }
    vec3 fire = vec3(1.0, 0.50, 0.185);
    float lit = 2.0 * (dot(a, vec4(l0.x, l1.x, l2.x, l3.x) * vec4(2.0, 1.3, 2.0, 1.6)) + c.r * (0.22 * (l0.x + l1.x + l2.x) + fore * 2.6 + flash * 0.9) + a.y * flash * 0.6);
    vec3 seen = tint * (fire * lit * 4.6 + vec3(1.0, 0.22, 0.035) * c.g * bed * 1.5 * mood.w);
    float heat = c.b * (breath + spot * 2.5);
    seen += vec3(1.0, 0.13, 0.010) * heat * 2.4 + vec3(1.0, 0.30, 0.040) * heat * heat * 3.6;

    vec3 flames = glowOf(f0) * (1.0 - front.r);
    flames += glowOf(f1) * (1.0 - front.g);
    flames += glowOf(f2) * (1.0 - front.b);
    // Thick flame hides a little of what is behind it.
    float thick = clamp(dot(flames, vec3(0.10)), 0.0, 0.55);
    seen = seen * (1.0 - thick) + flames * 0.62;
    seen += texture(glowTex, clamp(b, 0.0, 1.0)).rgb * 0.008 * smoothstep(-0.25, 0.1, b.x) * smoothstep(-0.25, 0.1, 1.0 - b.x);

    vec2 v = uv - 0.5;
    seen *= 1.0 - 0.55 * dot(v, v);
    // Bright light rolls off the way film does, going from orange to yellow to near white.
    // The eye settles to a big fire and opens up to a small one.
    float all = l0.x + l1.x + l2.x + fore;
    seen = 1.0 - exp(-seen * 1.5 / (0.62 + 0.30 * all));
    vec3 s = mix(seen * 12.92, 1.055 * pow(max(seen, 1e-5), vec3(1.0 / 2.4)) - 0.055, step(0.0031308, seen));
    s += (hash1(uv * 1931.0 + fract(t) * 7.0) - 0.5) / 255.0;
    color = vec4(s, 1.0);
}
