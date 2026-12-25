#version 300 es
//#common
// How strongly the embers in the logs and the coals glow, small and soft: they are hot enough to shed light of their own.
uniform sampler2D litBTex;
in vec2 uv;
out vec4 color;

const vec2 SEEN = vec2(1.5213, 0.8557);
const vec2 SEEN_AT = vec2(-0.76065, -0.0560);

void main() {
    float sum = 0.0;
    for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) {
        vec2 m = BOX_AT + (uv + (vec2(float(i), float(j)) - 1.5) * 0.25 * grid.xy) * BOX;
        vec2 p = (m - SEEN_AT) / SEEN;
        float g = texture(litBTex, p).b;
        sum += g * g * step(0.0, p.y) * step(p.y, 1.0);
    }
    color = vec4(vec3(sum / 16.0), 0.0);
}
