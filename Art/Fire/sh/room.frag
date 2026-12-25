#version 300 es
//#common
//#pile
// Draws the fireplace, solid and lit, but keeps apart how much light each part of the fire would throw on
// it. The logs burn slowly, so this is done a strip at a time and now and then; the finished picture is
// relit from it every frame by whatever the flames are doing.
in vec2 uv;
layout(location = 0) out vec4 tint;      // colour of things
layout(location = 1) out vec4 litA;      // lit from the left, middle, right, and high up
layout(location = 2) out vec4 litB;      // lit from the front, from the coals; its own glow
layout(location = 3) out vec4 front;     // whether it stands before the back, middle, front flames

const float GLASS = 0.022, LOGS_AT = -0.03;      // half as wide as the lens, metres; where it is held sharp

float shade(vec3 p, vec3 l, float size) {
    vec3 d = l - p; float far = length(d); d /= far;
    float t = 0.010, lit = 1.0;
    int steps = int(bed.w * 0.45), of = nearTo(p, d, far, 0.17);
    for (int i = 0; i < steps; i++) {
        float h = blocks(p + d * t, of);
        lit = min(lit, 0.5 + 0.5 * h * far / (size * t + 1e-4));
        if (lit < 0.02) return 0.0;
        t += clamp(h, 0.006, 0.22);
        if (t > far - 0.01) break;
    }
    lit = clamp(lit, 0.0, 1.0);
    return lit * lit * (3.0 - 2.0 * lit);
}


float lampOn(vec3 p, vec3 n, vec3 l, float size, float power) {
    vec3 d = l - p; float r2 = dot(d, d), c = dot(n, d) / sqrt(r2);
    // A flame is a wide source: it wraps a little round an edge.
    c = clamp((c + 0.18) / 1.18, 0.0, 1.0);
    if (c <= 0.0) return 0.0;
    return power * c / (r2 + size * size) * shade(p + n * 0.003, l, size);
}

float brokenAt(Spot s, int i) { float k = segR[i].w; return (s.along < 0.0 ? (k == 1.0 || k == 3.0) : k >= 2.0) ? 1.0 : 0.0; }

// The wall's own colour, brick and joint alike.
vec3 brickAt(vec2 w, float fine) {
    vec3 c = textureLod(brickTex, w / vec2(2.4, 1.2), fine).rgb;
    return c * c * 0.5;
}

void main() {
    // Each time round looks from a slightly different spot in the pixel; together they make clean edges.
    vec2 s = (uv + grid.xy * grid.zw) * 2.0 - 1.0;
    vec3 fwd = normalize(AIM - EYE), right = vec3(1, 0, 0), up = cross(right, fwd);
    vec3 dir = normalize(fwd + right * s.x * 0.290323 + up * s.y * 0.163306);
    // Seen through a lens as wide open as a camera's, held on the logs: what stands before or behind them goes soft. Each look
    // is from another place on the glass.
    float far_ = (LOGS_AT - EYE.y) / dir.y, turn = now.z * 2.39996 + 6.2832 * hash1(gl_FragCoord.xy), wide_ = GLASS * sqrt(now.z / 6.0);
    vec3 eye = EYE + (right * cos(turn) + up * sin(turn)) * wide_;
    dir = normalize(EYE + dir * far_ - eye);
    // The shapes are asked for in one place only: each time they are written out again, the graphics chip's own compiler takes that
    // much longer over it, and on an old Apple TV that is minutes. First along the line of sight until something is there, then
    // once right there, then at four points round it, for the way it faces.
    float t = 1.55; vec3 p = eye + dir * t, n = vec3(0.0), hit = p;
    int of = nearTo(eye, dir, 4.0, 0.08), most = int(bed.w * 2.2), kind = 3, at = 0, turnOf = -1; float reach_ = 0.0;
    for (int i = 0; i < most + 6; i++) {
        vec4 d = vec4(9.0, grateShape(p), bedShape(p), wallShape(p)); int who = 0;
        for (int k = 0; k < 14; k++) { if (segA[k].w <= 0.0) break; if ((of >> k & 1) == 0) continue; float h = logShape(p, k); if (h < d.x) { d.x = h; who = k; } }
        d.x *= 0.72;
        float h = min(min(d.x, d.y), min(d.z, d.w));
        if (turnOf < 0) {
            if (h < 0.00035 * t || t > 3.6 || i >= most) {
                hit = p; at = who; kind = h == d.x ? 0 : (h == d.y ? 1 : (h == d.z ? 2 : 3)); reach_ = 0.00045 * t; turnOf = 0;
            } else {
                // A look that only grazes an edge gets past it before its steps run out.
                t += max(h * 0.92, i * 2 > most ? 0.012 : 0.0);
                p = eye + dir * t;
                continue;
            }
        } else {
            vec3 e = turnOf == 1 ? vec3(1, -1, -1) : (turnOf == 2 ? vec3(-1, -1, 1) : (turnOf == 3 ? vec3(-1, 1, -1) : vec3(1, 1, 1)));
            n += e * (kind == 0 ? d.x : (kind == 1 ? d.y : (kind == 2 ? d.z : d.w)));
            if (turnOf == 4) break;
        }
        turnOf += 1;
        p = hit + reach_ * (turnOf == 1 ? vec3(1, -1, -1) : (turnOf == 2 ? vec3(-1, -1, 1) : (turnOf == 3 ? vec3(-1, 1, -1) : vec3(1, 1, 1))));
    }
    n = normalize(n); p = hit;

    vec3 c = vec3(0.1); float glow = 0.0, open = 1.0;
    if (kind == 0) {
        Spot sp = spotOn(p, at);
        vec2 k = skinAt(sp, at);
        vec3 rel = textureLod(reliefTex, k, view_.x).rgb;
        float b = burntAt(sp, at, rel.b), ch = charOf(b), age = segU[at].z, hot = segR[at].z, num = segU[at].w;
        float rawer = rel.b;
        bool jag, capped; { float brk = segR[at].w; jag = sp.along < 0.0 ? (brk == 1.0 || brk == 3.0) : brk >= 2.0; }
        capped = jag ? abs(sp.along) > sp.half_ - 0.030 && sp.out_ < segA[at].w * 0.90 : cutAt(sp) > -0.009 && sp.out_ < segA[at].w * 0.985 * girthAt(sp.u, sp.v * TAU, num);
        if (capped && !jag) {
            // A sawn face has its own grain, not the bark's.
            vec2 f = clamp(faceAt(sp), 0.002, 0.998);
            vec3 er = textureLod(endTex, vec2(0.5 + f.x * 0.5, f.y), view_.y).rgb;
            float wild = fbm(f * 6.0 + num * 40.0);
            // Burnt, it checks into small blocks like the rest.
            vec2 cell = f * 9.0 + 4.5 * vec2(fbm(f * 4.0), fbm(f * 4.0 + 9.0)); vec2 ce = abs(fract(cell) - 0.5);
            rel = vec3(0.35 + 0.5 * er.r * er.g, min(er.g, 1.0 - 0.95 * smoothstep(0.42, 0.495, max(ce.x, ce.y))) * (0.75 + 0.25 * er.r), wild);
            b = burntAt(sp, at, wild); ch = charOf(b); rawer = wild;
        }
        c = textureLod(barkTex, k, view_.x).rgb; c = c * c * 0.5;
        c *= mix(vec3(0.82, 0.86, 0.88), vec3(1.10, 1.0, 0.92), fract(num * 7.7));
        // Bark near the fire is dried and scorched before it catches.
        c *= mix(1.0, 0.16, smoothstep(-0.050, 0.004, sinceAt(sp.u, sp.under, at, rawer)));
        if (capped && !jag) {
            vec2 f = clamp(faceAt(sp), 0.002, 0.998);
            c = textureLod(endTex, vec2(f.x * 0.5, f.y), view_.y).rgb; c *= c;
            c *= mix(0.55, 1.0, smoothstep(0.30, 0.62, fbm(f * 9.0 + num * 40.0)));
            // The brand: pressed in, burnt black, the wood browned close around it.
            float press = 0.0, near_ = 0.0;
            if (extra.x > 0.5) {
                press = stampAt(f, num);
                for (int i = 0; i < 6; i++) near_ += stampAt(f + 0.013 * vec2(cos(float(i) * 1.047), sin(float(i) * 1.047)), num) / 6.0;
            }
            c = mix(c, c * vec3(0.42, 0.30, 0.22), extra.x * clamp(near_ * 1.2, 0.0, 1.0));
            c = mix(c, vec3(0.009, 0.007, 0.006), extra.x * smoothstep(0.18, 0.55, press));
            // Smoke and heat darken the cut before it burns.
            c *= mix(1.0, 0.25, smoothstep(0.15, 0.75, age));
        }
        float crack = 1.0 - smoothstep(0.30, 0.78, rel.g);
        vec3 black = mix(vec3(0.005), vec3(0.034, 0.029, 0.027), smoothstep(0.45, 0.98, rel.g)) * (0.7 + 0.6 * fract(num * 3.1));
        // White ash gathers on the burnt, upper faces as it goes on.
        float ash = smoothstep(0.30, 0.95, b * 0.8 + (rel.b - 0.5) * 1.3 + 0.28 * n.z) * smoothstep(0.45, 0.9, rel.g);
        black = mix(black, vec3(0.36, 0.345, 0.33) * (0.6 + 0.5 * rel.b), ash * 0.80);
        if (jag && capped) { black *= 0.8; crack = max(crack, 0.55 * rel.b); }
        c = mix(c, black, ch);
        // Heat moves about in the wood: some stretches glow, others have gone dark.
        // It glows where the gas leaves it, and goes on glowing after the flames have gone.
        float since = sinceAt(sp.u, sp.under, at, rawer), vent = ventAt(sp.u, sp.v, at);
        float reach = smoothstep(0.004, 0.045, since) * hot * mix(0.10, 1.0, vent) * (1.0 - 0.45 * smoothstep(0.55, 1.0, since));
        float below = smoothstep(0.10, -0.85, n.z);
        // Only here and there does a stretch of it glow; most of the char is black.
        float live = smoothstep(0.50, 0.72, fbm(vec2(sp.u * 7.0, sp.v * 5.0 - age * 9.0) + num * 23.0) + 0.16 * below);
        float deep = 1.0 - smoothstep(0.18, 0.50, rel.g);
        glow = reach * (deep * live * (0.35 + 0.5 * below) + 0.80 * below * live * smoothstep(0.36, 0.62, rel.b)) * (1.0 - 0.75 * ash);
        glow += reach * smoothstep(0.55, 1.0, age) * 0.30 * smoothstep(0.40, 0.70, 1.0 - rel.b);
        // Where it burnt through, the heart still glows, deep in and unevenly.
        float torn = brokenAt(sp, at) * smoothstep(0.045, 0.004, sp.half_ - abs(sp.along));
        glow = mix(glow, hot * smoothstep(0.42, 0.75, fbm(vec2(sp.along * 90.0, sp.v * 22.0) + num * 9.0) + 0.25 * (1.0 - sp.out_ / segA[at].w)) * (0.35 + 0.65 * crack), torn);
        // Flakes of ash and dead char lie over the embers, so no glow is ever even.
        float flake = fbm(vec2(sp.u * 62.0, sp.v * 27.0) + num * 31.0) * 0.6 + vnoise(vec2(sp.u * 210.0, sp.v * 95.0)) * 0.4;
        glow *= mix(1.0, 0.10 + 1.25 * smoothstep(0.34, 0.66, flake), 0.85 * smoothstep(0.10, 0.35, b));
        open = mix(0.45, 1.0, smoothstep(0.25, 0.75, mix(rel.r, rel.g, ch)));
        // A ridge in the bark can turn towards a flame the log itself stands in front of. It leans back to the way the log
        // faces there, so that flames behind it light its edge and not its front.
        if (!capped) {
            vec3 d = normalize(segB[at].xyz - segA[at].xyz), o = p - segA[at].xyz;
            n = normalize(mix(normalize(o - d * dot(o, d)), n, 0.50));
        }
    } else if (kind == 1) {
        // Old iron: black scale, burnt to rust in places, rubbed bright on its edges, with ash lying on what faces up.
        float rust = fbm(p.xy * 26.0 + p.z * 31.0), grit = vnoise(p.xy * 300.0 + p.z * 210.0);
        c = mix(vec3(0.060, 0.054, 0.052), vec3(0.200, 0.088, 0.040), smoothstep(0.44, 0.70, rust) * 0.85) * (0.60 + 0.8 * grit);
        c = mix(c, vec3(0.30, 0.285, 0.27), smoothstep(0.55, 0.95, n.z) * smoothstep(0.35, 0.65, fbm(p.xy * 55.0)) * 0.55);
        c += vec3(0.110, 0.100, 0.092) * smoothstep(0.50, 0.72, max(abs(n.x * n.z), abs(n.y * n.z)) * 2.0) * grit;
        glow = bed.z * 0.028 * (0.4 + 1.2 * rust) * smoothstep(0.16, 0.08, abs(p.x) - 0.10) * smoothstep(0.02, -0.04, p.z - GRATE);
    } else if (kind == 2) {
        vec3 k = textureLod(coalTex, p.xy * 2.0, view_.w).rgb;
        float h = heap(p.xy), grain = fbm(p.xy * 210.0);
        float grey = clamp(smoothstep(0.42, 0.78, k.b * 0.7 + k.g * 0.45 + 0.12 * n.z) + (1.0 - smoothstep(0.02, 0.10, k.r)), 0.0, 1.0) * mix(0.35, 1.0, keptAt(p.x));
        vec3 cinder = mix(vec3(0.010, 0.009, 0.009), vec3(0.030), k.g);
        vec3 ash = mix(vec3(0.070, 0.065, 0.061), vec3(0.23, 0.220, 0.210), grain * 0.6 + 0.4 * k.b);
        c = mix(cinder, ash, mix(1.0, grey, smoothstep(0.02, 0.25, h)));
        // Bare brick shows where no ash lies, dusted and scorched.
        float on = max(ashOn(p.xy, k), smoothstep(0.03, 0.12, h));
        vec3 paved = brickAt(floorAt(p.xy), view_.z) * mix(1.0, 0.45, smoothstep(0.35, 0.65, fbm(p.xy * vec2(6.0, 9.0))));
        c = mix(mix(paved, ash, 0.10 + 0.18 * k.b), c, on);
        float mott = fbm(p.xy * 75.0 + p.z * 60.0);
        float warm = bed.z * smoothstep(0.10, 0.55, h) * (0.22 + 1.25 * smoothstep(0.30, 0.68, mott));
        // With no log on, ash settles over the embers until the poker sweeps it off.
        float over = extra.y * smoothstep(-0.03, 0.03, extra.w + 0.05 * (mott - 0.5) - p.x);
        c = mix(c, ash * (0.75 + 0.5 * mott), over * smoothstep(0.02, 0.25, h) * 0.96);
        warm *= 1.0 - over * (0.35 + 0.60 * smoothstep(0.66, 0.40, mott));
        glow = warm * (smoothstep(0.30, 0.85, k.g) * (0.55 + 0.45 * k.r) * (1.0 - 0.8 * grey) + 0.85 * smoothstep(0.24, 0.04, k.r) * smoothstep(0.25, 0.7, h) + 0.20 * smoothstep(0.5, -0.2, n.z));
        open = mix(0.35, 1.0, smoothstep(0.0, 0.5, k.r + 1.0 - smoothstep(0.05, 0.3, h)));
    } else {
        vec3 w = wallAt(p);
        vec2 k = w.xy / vec2(2.4, 1.2);
        vec3 rel = textureLod(brickReliefTex, k, view_.z).rgb;
        c = brickAt(w.xy, view_.z);
        // Years of soot: heaviest over the fire and up the back, in drifts.
        float soot = smoothstep(0.80, 0.05, abs(p.x)) * 0.55 + (rel.b - 0.5) * 1.1 + (fbm(w.xy * vec2(9.0, 4.0)) - 0.5) * 1.6 + smoothstep(0.0, 0.7, p.z) * 0.20;
        c = mix(c, vec3(0.010, 0.0075, 0.0065), clamp(soot, 0.0, 1.0) * 0.86);
        open = mix(0.55, 1.0, smoothstep(0.2, 0.7, rel.r));
    }

    // How open to the room it is: crevices stay dark.
    float ao = 0.0, q = 1.0; int by = nearTo(p, n, 0.20, 0.20);
    for (int i = 1; i <= 4; i++) { float h = 0.012 * float(i * i); ao += q * max(h - min(blocks(p + n * h, by), wallShape(p + n * h)) * 1.15, 0.0); q *= 0.45; }
    open *= clamp(1.0 - 9.0 * ao, 0.05, 1.0);

    vec4 a = vec4(0.0); vec2 g = vec2(0.0);
    // Wood gets no light here at all: only what the flames and embers right by it give, moment by moment (scene.frag).
    if (kind != 0) {
        // Left, middle, right and high up; the flames that lick up in front of the logs, and the coals.
        const vec3 LAMP[7] = vec3[7](vec3(-0.26, 0.00, 0.43), vec3(0.01, 0.01, 0.47), vec3(0.27, 0.00, 0.43), vec3(0.0, 0.04, 0.74), vec3(0.03, -0.32, 0.29), vec3(0.0, 0.0, 0.085), vec3(0.0, -0.24, 0.05));
        const vec2 HOW[7] = vec2[7](vec2(0.11, 0.055), vec2(0.13, 0.055), vec2(0.11, 0.055), vec2(0.17, 0.075), vec2(0.14, 0.038), vec2(0.11, 0.020), vec2(0.08, 0.0035));
        for (int i = 0; i < 7; i++) {
            float l = lampOn(p, n, LAMP[i] + vec3(0.0, 0.0, i == 5 ? bed.x : 0.0), HOW[i].x, HOW[i].y);
            if (i < 4) a[i] = l; else if (i == 4) g.x = l; else g.y += l;
        }
        a *= mix(open, 1.0, 0.35); g *= mix(open, 1.0, 0.35);
    }

    // The way it faces goes along too, for the light of each moment's flames.
    tint = vec4(sqrt(c), n.x * 0.5 + 0.5);
    litA = sqrt(clamp(a * 0.5, 0.0, 1.0));
    litB = vec4(sqrt(clamp(g.xy * 0.5, 0.0, 1.0)), sqrt(clamp(glow, 0.0, 1.0)), open);
        front = vec4(smoothstep(SHEETS + 0.006, SHEETS - 0.006, vec3(p.y)), n.z * 0.5 + 0.5);
}
