#version 300 es
//#common
// How much the air is being squeezed at each point, less the swelling of gas as it catches fire.
uniform sampler2D airTex;
uniform sampler2D flameTex;
in vec2 uv;
out vec4 color;

vec2 air(vec2 p) { return texture(airTex, p).xy; }

void main() {
    vec2 px = grid.xy, cell = px * BOX;
    float d = (air(uv + vec2(px.x, 0)).x - air(uv - vec2(px.x, 0)).x) / (2.0 * cell.x)
            + (air(uv + vec2(0, px.y)).y - air(uv - vec2(0, px.y)).y) / (2.0 * cell.y);
    vec2 f = texture(flameTex, uv).xy;
    float burn = f.x * smoothstep(0.15, 0.5, f.y);
    color = vec4(d - 3.2 * burn * mood.x, 0.0, 0.0, 1.0);
}
