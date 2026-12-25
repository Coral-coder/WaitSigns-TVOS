#version 300 es
//#common
// One round of finding the pressure that keeps the air from piling up. Run many times a step.
uniform sampler2D pressTex;
uniform sampler2D swellTex;
in vec2 uv;
out vec4 color;

void main() {
    vec2 px = grid.xy, cell = px * BOX;
    vec2 xs = vec2(px.x, 0), ys = vec2(0, px.y);
    float l = texture(pressTex, uv - xs).x;
    float r = texture(pressTex, uv + xs).x;
    float b = texture(pressTex, uv - ys).x;
    float t = uv.y > 1.0 - px.y ? 0.0 : texture(pressTex, uv + ys).x;
    float d = texture(swellTex, uv).x;
    vec2 k = 1.0 / (cell * cell);
    color = vec4(((l + r) * k.x + (b + t) * k.y - d) / (2.0 * (k.x + k.y)), 0.0, 0.0, 1.0);
}
