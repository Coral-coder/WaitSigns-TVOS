#version 300 es
precision highp float;
in vec2 at;
in float hot;
out vec4 color;

void main() {
    float a = (1.0 - smoothstep(0.35, 1.0, abs(at.x))) * (1.0 - smoothstep(0.6, 1.0, abs(at.y))) * hot;
    color = vec4(vec3(1.0, 0.36 + 0.46 * hot, 0.08 + 0.40 * hot * hot) * a, a);
}
