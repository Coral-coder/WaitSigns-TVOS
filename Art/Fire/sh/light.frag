#version 300 es
//#common
// How strongly the fire lights the room from the left, the middle, the right and up high (four pixels), and
// in the second number, how strongly the flames in front of the logs do. The room follows a moment behind, as an eye or a camera would see it.
uniform sampler2D glowTex;
uniform sampler2D lastTex;
in vec2 uv;
out vec4 color;

void main() {
    float n = floor(uv.x * 4.0);
    vec4 r = n < 0.5 ? vec4(0.14, 0.40, 0.12, 0.62) : (n < 1.5 ? vec4(0.38, 0.64, 0.12, 0.66) : (n < 2.5 ? vec4(0.62, 0.88, 0.12, 0.62) : vec4(0.22, 0.78, 0.58, 0.96)));
    vec4 s = vec4(0.0);
    for (int j = 0; j < 8; j++) for (int i = 0; i < 8; i++) {
        s += texture(glowTex, vec2(mix(r.x, r.y, (float(i) + 0.5) / 8.0), mix(r.z, r.w, (float(j) + 0.5) / 8.0)));
    }
    vec2 want = vec2(dot(s.rgb, vec3(0.45, 0.45, 0.10)) - s.a, s.a) / 64.0;
    vec2 had = texture(lastTex, uv).xy;
    color = vec4(mix(had, want, 1.0 - exp(-now.y * 30.0)), 0.0, 1.0);
}
