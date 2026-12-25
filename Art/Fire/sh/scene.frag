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
uniform sampler2D fieldTex;     // which way the flames' light comes, and how much
uniform sampler2D emberTex;     // the same for the embers'
in vec2 uv;
out vec4 color;

const float FAR = 0.88, NEAR = 2.1, EMBER = 1.2;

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

// The fire iron, as a round bar from `a` to `b`: how near the line of sight passes, how far along it, how deep.
vec4 bar(vec3 dir, vec3 a, vec3 b, float ra, float rb, out vec3 n) {
    vec3 d = b - a; float len = length(d); d /= len;
    vec3 w = a - EYE; float c = dot(dir, d);
    float t = clamp((c * dot(w, dir) - dot(w, d)) / max(1.0 - c * c, 0.001), 0.0, len), far = dot(a + d * t - EYE, dir);
    vec3 off = EYE + dir * far - a - d * t; float r = mix(ra, rb, t / len), k = length(off) / r;
    n = off / r - dir * sqrt(max(1.0 - k * k, 0.0));
    return vec4(k, t, far, r);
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

    vec4 t4 = texture(tintTex, q); vec3 tint = t4.rgb * t4.rgb;
    vec4 a = texture(litATex, q); a *= a;
    vec4 c4 = texture(litBTex, q); vec3 c = c4.rgb * c4.rgb;
    vec4 front = texture(frontTex, p);
    vec3 n = vec3(t4.a, 0.0, front.a) * 2.0 - 1.0; n.y = -sqrt(max(1.0 - n.x * n.x - n.z * n.z, 0.0));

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
    float lit = 2.0 * (dot(a, vec4(l0.x, l1.x, l2.x, l3.x) * vec4(2.0, 1.3, 2.0, 1.6)) + c.r * (0.12 * (l0.x + l1.x + l2.x) + fore * 1.7 + flash * 0.9) + a.y * flash * 0.6);
    // The flames right by it: their light rakes across the wood from wherever they stand at this moment.
    vec2 fp = clamp((m - FIELD_AT) / FIELD, 0.0, 1.0);
    vec4 f = texture(fieldTex, fp), k = texture(emberTex, fp);
    float side = mix(-1.0, 1.0, front.g);
    float near = max(dot(f.xy, n.xz) + side * n.y * f.z, 0.0) + 0.025 * f.z + f.w * max(-n.y, 0.0) * (1.0 - front.b);
    float coalsNear = max(dot(k.xy, n.xz) - n.y * k.z * 0.6, 0.0) + 0.03 * k.z;
    near *= mix(0.35, 1.0, c4.a); coalsNear *= mix(0.35, 1.0, c4.a);
    vec3 seen = tint * (fire * (lit * FAR + near * NEAR) + vec3(1.0, 0.20, 0.028) * (c.g * bed * 1.5 * mood.w + coalsNear * breath * EMBER));
    // Before the fire has caught there is a little dusk from the room, over your left shoulder.
    seen += tint * vec3(1.0, 0.93, 0.86) * (mood.x * (0.25 + 0.9 * max(dot(n, vec3(-0.4511, -0.7018, 0.5514)), 0.0)) * c4.a);
    // Embers glow by their heat: dull red, then orange, then nearly yellow.
    float heat = c.b * (breath + spot * 2.5);
    seen += vec3(1.0, 0.055 + 0.30 * heat, 0.003 + 0.050 * heat * heat) * (heat * 1.5 + heat * heat * 4.0);

    // The poker, black iron, lit by the fire it is held to.
    if (poker[0].w > 0.5) {
        vec3 fwd = normalize(AIM - EYE), right = vec3(1, 0, 0), up = cross(right, fwd);
        vec2 s = p * 2.0 - 1.0;
        vec3 dir = normalize(fwd + right * s.x * 0.290323 + up * s.y * 0.163306), n1, n2;
        vec3 tip = poker[0].xyz, hand = poker[1].xyz, along = normalize(hand - tip), side = normalize(cross(along, vec3(0, 0, 1)));
        // A straight shaft that thins to a point, and the hook beside it.
        vec4 k1 = bar(dir, tip, hand, 0.0022, 0.0022, n1), k2 = bar(dir, tip + along * 0.055, tip + along * 0.030 + side * 0.040 + vec3(0, 0, 0.012), 0.0060, 0.0025, n2);
        float r1 = mix(0.0022, 0.0068, smoothstep(0.0, 0.060, k1.y)); k1.x *= 0.0022 / r1;
        bool hook = k2.x < k1.x && k2.x < 1.0;
        vec4 b_ = hook ? k2 : k1; vec3 nn = hook ? n2 : n1;
        if (!hook) { vec3 ax = tip + along * k1.y, off = EYE + dir * k1.z - ax; nn = off / r1 - dir * sqrt(max(1.0 - k1.x * k1.x, 0.0)); }
        float edge = max(fwidth(b_.x), 0.02), there = 1.0 - smoothstep(1.0 - edge, 1.0 + edge * 0.3, b_.x);
        if (there > 0.0) {
            vec3 at_ = EYE + dir * b_.z; float dy = at_.y + 0.05;
            nn = normalize(nn + 0.10 * (vec3(vnoise(at_.xz * 420.0), vnoise(at_.zy * 420.0), vnoise(at_.yx * 420.0)) - 0.5));
            // Towards the fire: up and in, from wherever the hand is.
            vec3 to = normalize(vec3(0.0, 0.02, 0.36) - at_), low = normalize(vec3(0.0, 0.0, 0.06) - at_);
            float all_ = l0.x + l1.x + l2.x + fore, fall = 1.0 / (1.0 + dy * dy * 5.0);
            float d1 = max(dot(nn, to) * 0.8 + 0.2, 0.0), shine = pow(max(dot(reflect(dir, nn), to), 0.0), 12.0);
            vec3 iron = vec3(0.040, 0.037, 0.035) * (0.7 + 0.6 * vnoise(vec2(b_.y * 160.0, nn.z * 3.0)));
            vec3 lit_ = fire * all_ * fall * (iron * d1 * 5.0 + 0.55 * shine + 0.16 * pow(1.0 - max(-dot(nn, dir), 0.0), 3.0) * max(dot(nn, to), 0.0)) + fire * iron * (f.z + f.w) * 0.6;
            lit_ += vec3(1.0, 0.20, 0.028) * mood.w * bed * fall * (iron * max(dot(nn, low), 0.0) * 1.6 + 0.03 * pow(max(dot(reflect(dir, nn), low), 0.0), 10.0));
            seen = mix(seen, lit_, there);
            front.rgb = mix(front.rgb, step(vec3(at_.y), SHEETS), there);
        }
    }

    // Who lives in the embers: a little lump of coal with a tuft of flame, and eyes. He is drawn, not modelled, and sits
    // at the front of the bed, sunk in among coals much like himself, so that you have to look for him.
    if (imp[0].z > 0.01) {
        float big = 0.0190, up_ = imp[0].z;
        vec2 h = (m - imp[0].xy) / big; h.y += (1.0 - up_) * 2.1;
        h.x += 0.05 * sin(t * 2.3) * h.y + imp[1].w * 0.10 * sin(t * 21.0);
        float low = (m.y - imp[0].y) / big, seenBy = smoothstep(-0.62, -0.36, low + 0.55 * (vnoise(m * 95.0) - 0.5));
        if (abs(h.x) < 2.0 && h.y > -1.6 && h.y < 2.9 && seenBy > 0.0) {
            float soft_ = 0.06, a_ = atan(h.y, h.x);
            // The flame on his head: three tongues, lower when he is cold or frightened.
            float hair = 0.0, tall = mix(0.95, 0.30, smoothstep(0.0, -1.0, imp[0].w)) * (1.0 + 0.35 * max(imp[0].w, 0.0));
            for (int i = 0; i < 3; i++) {
                float k = float(i) - 1.0, y = (h.y - 0.62) / (tall * (1.0 - 0.30 * abs(k)));
                float x = h.x - k * 0.42 - 0.22 * sin(t * 5.0 + k * 2.0 + h.y * 2.4) * clamp(y, 0.0, 1.1);
                hair = max(hair, (1.0 - smoothstep(0.0, soft_ * 2.0, abs(x) - 0.27 * (1.0 - y))) * smoothstep(1.02, 0.80, y) * step(-0.4, y));
            }
            vec3 lick = mix(vec3(1.0, 0.12, 0.008), vec3(1.0, 0.36, 0.035), smoothstep(1.6, 0.5, h.y)) * 1.0;
            // A lumpy body, and the glow in its cracks.
            float r = 0.92 + 0.07 * sin(a_ * 5.0 + 1.0) + 0.05 * sin(a_ * 9.0), body = 1.0 - smoothstep(r - soft_, r, length(h * vec2(0.92, 1.04)));
            vec3 coal = vec3(0.012, 0.008, 0.007) * (0.7 + 0.6 * max(h.y, 0.0)) + vec3(0.9, 0.12, 0.012) * 0.22 * smoothstep(0.60, 0.95, length(h)) * smoothstep(0.1, -0.7, h.y);
            coal += vec3(1.0, 0.14, 0.010) * 0.40 * smoothstep(0.10, 0.02, abs(vnoise(h * 2.6 + 7.0) - 0.5)) * smoothstep(0.35, 0.75, length(h));
            // Eyes: tall and amber, dark in the middle, with a spark in each.
            vec3 eyes = vec3(0.0); float eye = 0.0;
            float wide_ = 1.0 + 0.22 * max(imp[0].w, 0.0), open_ = max(imp[1].z, 0.05);
            for (int i = 0; i < 2; i++) {
                vec2 q = h - vec2((float(i) - 0.5) * 0.76, 0.12) - imp[1].xy * 0.06;
                vec2 o = q / vec2(0.27 * wide_, 0.37 * wide_ * open_);
                float in_ = 1.0 - smoothstep(0.86, 1.0, length(o));
                vec2 g = q - imp[1].xy * vec2(0.11, 0.13);
                float dark = 1.0 - smoothstep(0.115, 0.150, length(g * vec2(1.0, 0.80))), spark = 1.0 - smoothstep(0.03, 0.06, length(g - vec2(-0.05, 0.09)));
                eyes = mix(eyes, mix(mix(vec3(1.0, 0.27, 0.015), vec3(1.0, 0.44, 0.045), smoothstep(-0.8, 0.8, o.y)) * 0.70, vec3(0.012, 0.006, 0.004), dark) + vec3(1.6, 1.4, 1.0) * spark, in_);
                eye = max(eye, in_);
            }
            // A mouth: a smile, or a small round one when he is startled.
            vec2 q = h - vec2(imp[1].x * 0.05, -0.42); float gape = max(imp[0].w, 0.0);
            float smile = 1.0 - smoothstep(0.02, 0.07, abs(q.y - (0.55 * mix(1.0, -0.6, smoothstep(0.0, -1.0, imp[0].w))) * q.x * q.x + 0.05) + max(abs(q.x) - 0.26, 0.0)), round_ = 1.0 - smoothstep(0.09, 0.13, length(q));
            float mouth = mix(smile, round_, smoothstep(0.3, 0.7, gape));
            coal += vec3(1.0, 0.12, 0.010) * 0.5 * smoothstep(0.15, -0.6, low);
            vec3 him = mix(coal, vec3(1.0, 0.20, 0.015) * 0.8, mouth); him = mix(him, eyes, eye);
            seen = mix(seen, lick * (0.55 + 0.25 * sin(t * 9.0 + h.x * 5.0)), hair * (1.0 - body) * seenBy);
            seen = mix(seen, him, body * seenBy);
        }
    }

    vec3 flames = glowOf(f0) * (1.0 - front.r);
    flames += glowOf(f1) * (1.0 - front.g);
    flames += glowOf(f2) * (1.0 - front.b);
    // Thick flame hides a little of what is behind it.
    float thick = clamp(dot(flames, vec3(0.10)), 0.0, 0.55);
    seen = seen * (1.0 - thick) + flames * 2.0;
    seen += texture(glowTex, clamp(b, 0.0, 1.0)).rgb * 0.008 * smoothstep(-0.25, 0.1, b.x) * smoothstep(-0.25, 0.1, 1.0 - b.x);

    vec2 v = uv - 0.5;
    seen *= 1.0 - 0.55 * dot(v, v);
    // Bright light rolls off the way film does, going from orange to yellow to near white.
    // The eye settles, slowly, to a big fire and opens up to a small one.
    seen = 1.0 - exp(-seen * 0.84 / (0.36 + 0.60 * min(mood.y * 2.0, 1.0) + 0.42 * mood.y));
    vec3 s = mix(seen * 12.92, 1.055 * pow(max(seen, 1e-5), vec3(1.0 / 2.4)) - 0.055, step(0.0031308, seen));
    s += (hash1(uv * 1931.0 + fract(t) * 7.0) - 0.5) / 255.0;
    color = vec4(s, 1.0);
}
