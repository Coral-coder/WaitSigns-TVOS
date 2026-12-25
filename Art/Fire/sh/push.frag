#version 300 es
//#common
//#pops
// Moves the air along with itself, then adds what drives it: hot gas rising, the drag of the still room,
// and the fine turbulence that a grid this size would lose.
uniform sampler2D airTex;     // speed
uniform sampler2D flameTex;   // fuel, heat
in vec2 uv;
out vec4 color;

// Three sizes of eddy, each rising at its own speed and turning over as it goes.
float eddies(vec2 m, float s) {
    vec2 a = mat2(0.86, 0.51, -0.51, 0.86) * vec2(m.x, m.y - now.x * 0.70) * 11.0;
    vec2 b = mat2(0.42, -0.91, 0.91, 0.42) * vec2(m.x, m.y - now.x * 1.15) * 24.0;
    vec2 c = mat2(0.97, -0.26, 0.26, 0.97) * vec2(m.x, m.y - now.x * 1.60) * 52.0;
    return vnoise(a + vec2(s, now.x * 1.1)) + 0.30 * vnoise(b + vec2(now.x * 1.9, s)) + 0.07 * vnoise(c + vec2(s, -now.x * 2.7));
}

void main() {
    float dt = now.y;
    vec2 v0 = texture(airTex, uv).xy;
    vec2 mid = uv - 0.5 * dt * v0 / BOX;
    vec2 back = uv - dt * texture(airTex, mid).xy / BOX;
    vec2 v = texture(airTex, back).xy;

    vec2 px = grid.xy;
    float vL = texture(airTex, uv - vec2(px.x, 0)).y, vR = texture(airTex, uv + vec2(px.x, 0)).y;
    float uB = texture(airTex, uv - vec2(0, px.y)).x, uT = texture(airTex, uv + vec2(0, px.y)).x;
    vec2 cell = px * BOX;
    float w = (vR - vL) / (2.0 * cell.x) - (uT - uB) / (2.0 * cell.y);

    float heat = max(texture(flameTex, uv).y, 0.0);
    // Hot gas is three to four times lighter than the room's air.
    v.y += dt * 18.0 * mix(0.35, 1.0, view.z) * mood.x * heat;

    // Swirls keep their edge (vorticity confinement), more so in the flame itself.
    float wl = abs(texture(airTex, uv - vec2(2.0 * px.x, 0)).y - v0.y), wr = abs(texture(airTex, uv + vec2(2.0 * px.x, 0)).y - v0.y);
    float wb = abs(texture(airTex, uv - vec2(0, 2.0 * px.y)).x - v0.x), wt = abs(texture(airTex, uv + vec2(0, 2.0 * px.y)).x - v0.x);
    vec2 n = vec2(wr - wl, wt - wb);
    n /= length(n) + 0.02;
    v += dt * 0.32 * vec2(n.y, -n.x) * w * cell.x * (3.0 + 14.0 * heat);

    // Turbulence, rising with the gas: eddies of a few centimetres that live a fraction of a second.
    vec2 m = uv * BOX;
    float s = now.z * 17.0 + now.w;
    float e = 0.004;
    float c0 = eddies(m, s), cx = eddies(m + vec2(e, 0), s), cy = eddies(m + vec2(0, e), s);
    vec2 stir = vec2(cy - c0, c0 - cx) / e;
    v += dt * stir * (0.05 + 0.80 * smoothstep(0.05, 0.6, heat));

    // The chimney draws: air over the logs is pulled steadily up, faster the higher it gets.
    float off = (m.x + BOX_AT.x) / 0.52, column = exp(-off * off) * smoothstep(0.06, 0.30, m.y);
    v.y += dt * 1.6 * max(column * (0.7 + 0.8 * uv.y) - v.y, 0.0);

    // A draught that wanders, so the whole fire leans and recovers.
    float lean = (vnoise(vec2(now.x * 0.35, s)) - 0.5) + 0.6 * (vnoise(vec2(now.x * 0.9, s + 9.0)) - 0.5);
    v.x += dt * lean * 2.6 * smoothstep(0.1, 0.8, uv.y);

    // Air outside the flame slows quickly; big slow rolls would look like water.
    v *= exp(-dt * mix(2.6, 0.75, smoothstep(0.0, 0.35, heat)));

    // A pop shoves the air away from where the wood burst.
    // As many times round as there are pops, never a fixed 12: written out twelve times over, the compiler for the first Apple TV 4K's
    // chip takes minutes over this one loop, and nothing of the fire shows until it is done.
    for (int i = 0; i < int(mood.z); i++) {
        float s_ = popAt[i].w;
        if (s_ <= 0.0 || popAge(i) > 0.1) break;
        if (popAge(i) > 0.05 || abs(popHow[i].y - now.z) > 0.5) continue;
        vec2 d = BOX_AT + m - popAt[i].xy; float r = 0.016 + 0.030 * s_, q = dot(d, d) / (r * r);
        v += (d / r * 0.55 + popHow[i].zw * 0.9) * exp(-q) * s_ * min(1.0, dt * 34.0) * 2.4;
    }

    vec2 rim = smoothstep(vec2(0.0), vec2(0.04), uv) * smoothstep(vec2(0.0), vec2(0.04), 1.0 - uv);
    v.x *= rim.x;
    v = clamp(v, vec2(-3.5), vec2(3.5));
    color = vec4(v, 0.0, 1.0);
}
