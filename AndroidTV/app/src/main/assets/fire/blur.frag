#version 300 es
//#common
// One direction of a wide, soft blur; grid.xy is the step.
uniform sampler2D srcTex;
in vec2 uv;
out vec4 color;

void main() {
    vec4 s = texture(srcTex, uv) * 0.1964;
    s += (texture(srcTex, uv + grid.xy * 1.41) + texture(srcTex, uv - grid.xy * 1.41)) * 0.2969;
    s += (texture(srcTex, uv + grid.xy * 3.29) + texture(srcTex, uv - grid.xy * 3.29)) * 0.0945;
    s += (texture(srcTex, uv + grid.xy * 5.18) + texture(srcTex, uv - grid.xy * 5.18)) * 0.0104;
    color = s;
}
