#version 300 es
//#common
//#pops
// Carries the burning gas on the air, lets it burn and cool, and adds what the wood gives off.
uniform sampler2D airTex;
uniform sampler2D flameTex;
uniform sampler2D woodTex;    // where gas leaves the logs, one sheet to a channel
in vec2 uv;
out vec4 color;

void main() {
    float dt = now.y;
    vec2 v = texture(airTex, uv).xy;
    v = texture(airTex, uv - 0.5 * dt * v / BOX).xy;
    vec2 back = uv - dt * v / BOX;
    vec2 px = grid.zw;
    // Carried sharp: step back, step forward again, and take off half the difference (MacCormack).
    vec2 f = texture(flameTex, back).xy;
    vec2 there = back + dt * texture(airTex, back).xy / BOX;
    vec2 fix = f + 0.5 * (texture(flameTex, uv).xy - texture(flameTex, there).xy);
    vec2 a = texture(flameTex, back + px * vec2(-0.5, -0.5)).xy, b = texture(flameTex, back + px * vec2(0.5, -0.5)).xy;
    vec2 c = texture(flameTex, back + px * vec2(-0.5, 0.5)).xy, d = texture(flameTex, back + px * vec2(0.5, 0.5)).xy;
    vec2 plain = 0.25 * (a + b + c + d);
    f = clamp(mix(plain, fix, 0.72), min(min(a, b), min(c, d)), max(max(a, b), max(c, d)));

    float fuel = f.x, heat = f.y;
    // It burns from the outside in, where it meets air; the rich middle lasts longest. With more wood on, the flames stand taller.
    float rate = mix(10.5, 6.0, smoothstep(0.20, 0.95, fuel)) / view.z;
    float used = min(fuel, fuel * rate * dt + 0.22 * dt);
    fuel -= used;
    heat += used * 1.30;
    heat -= (dt * (2.2 * heat + 2.6 * heat * heat * heat * heat) + 0.05 * dt) / view.z;

    // Gas comes off the wood in patches that swell, die down and wander.
    vec2 m = uv * BOX;
    float s = now.z * 31.0 + now.w;
    float patches = fbm(vec2(m.x * 9.0 + s, now.x * 0.65 + m.y * 3.0));
    float jets = vnoise(vec2(m.x * 38.0 - s, now.x * 0.9 + m.y * 9.0)) * 0.6 + vnoise(vec2(m.x * 95.0 + s, now.x * 1.3)) * 0.4;
    // Taken along the way the gas came this step, or a thin line of wood would leave stripes in a fast flame.
    float wood = 0.0;
    for (int i = 0; i < 5; i++) wood += pick(texture(woodTex, mix(uv, back, (float(i) + jets) / 5.0)).rgb, now.z);
    // The whole fire swells and sinks, slowly and never quite together.
    float swell = 0.50 + 0.70 * vnoise(vec2(m.x * 3.0 + s, now.x * 0.23)) * (0.6 + 0.8 * vnoise(vec2(s, now.x * 0.11)));
    float give = wood * 0.50 * swell * (0.12 + 0.88 * smoothstep(0.30, 0.54, patches)) * (0.55 + 0.65 * jets) * mood.x;
    float blend = 1.0 - exp(-dt * 20.0 * give);
    // Some of it comes off thin and hot, some thick and still warming.
    fuel = mix(fuel, 0.75 + 0.55 * jets, blend);
    heat = mix(heat, 0.74 - 0.34 * jets, blend);

    // Who lives in the embers gives off a little of his own, and is nothing else: a small flame before the coals.
    float his = smoothstep(0.05, 0.40, imp[0].z) * step(1.5, now.z);
    if (his > 0.01) {
        // Fed all through, wide below and drawn to a point, or the draught along the hearth would carry him off from round his eyes.
        vec2 d = BOX_AT + m - imp[0].xy; d.x += 0.006 * sin(now.x * 3.1) * d.y / 0.03;
        float y = d.y / (0.052 * imp[0].z * (1.0 + 0.35 * imp[0].w)), wide = 0.035 * mix(0.75, 1.0, imp[0].z) * sqrt(max(1.0 - y, 0.0)) * smoothstep(-0.10, 0.22, y);
        float k = smoothstep(0.004, -0.007, abs(d.x) - wide) * min(1.0, dt * 40.0) * his;
        fuel = mix(fuel, 0.58, k); heat = mix(heat, mix(0.53, 0.66, smoothstep(0.35, 0.95, y)), k);
        // The draught pulls a thin stream off his tip that would stand up from him like a beam as far as the lintel. It goes out right
        // above him: all of it once the logs have burnt down, and among their flames only what is as thin as that.
        float beside = max(texture(flameTex, back - vec2(0.030, 0.0) / BOX).y, texture(flameTex, back + vec2(0.030, 0.0) / BOX).y);
        float thin = smoothstep(0.85, 0.55, beside / max(heat, 0.001));
        heat *= exp(-dt * 120.0 * his * smoothstep(0.16, 0.10, abs(d.x)) * max(thin * smoothstep(0.12, 0.20, d.y), smoothstep(0.10, 0.16, d.y) * (1.0 - smoothstep(0.68, 0.82, view.z))));
    }

    // A pop lets out a puff of its own.
    // As many times round as there are pops, never a fixed 12: written out twelve times over, the compiler for the first Apple TV 4K's
    // chip takes minutes over this one loop, and nothing of the fire shows until it is done.
    for (int i = 0; i < int(mood.z); i++) {
        float s_ = popAt[i].w;
        if (s_ <= 0.0 || popAge(i) > 0.1) break;
        if (popAge(i) > 0.09 || abs(popHow[i].y - now.z) > 0.5) continue;
        vec2 d = BOX_AT + m - popAt[i].xy - popHow[i].zw * popAge(i) * 0.5; float r = 0.006 + 0.016 * s_;
        float k = exp(-dot(d, d) / (r * r)) * min(1.0, dt * 40.0) * smoothstep(0.10, 0.45, s_);
        fuel = mix(fuel, 1.1, k); heat = mix(heat, 0.85, k);
    }

    vec2 rim = smoothstep(vec2(0.0), vec2(0.05), uv) * smoothstep(vec2(0.0), vec2(0.05), 1.0 - uv);
    // Nothing else burns this low; round him it may.
    float by_ = (BOX_AT.x + m.x - imp[0].x) / 0.040;
    rim.y = max(rim.y, his * exp(-by_ * by_) * smoothstep(0.0, 0.006, m.y) * step(uv.y, 0.5));
    color = vec4(max(vec2(fuel, heat) * rim.x * rim.y, 0.0), 0.0, 1.0);
}
