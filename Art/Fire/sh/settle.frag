#version 300 es
//#common
// Takes the pressure's push off the air's speed.
uniform sampler2D airTex;
uniform sampler2D pressTex;
in vec2 uv;
out vec4 color;

void main() {
    vec2 px = grid.xy, cell = px * BOX;
    vec2 g = vec2(texture(pressTex, uv + vec2(px.x, 0)).x - texture(pressTex, uv - vec2(px.x, 0)).x,
                  texture(pressTex, uv + vec2(0, px.y)).x - texture(pressTex, uv - vec2(0, px.y)).x) / (2.0 * cell);
    vec2 v = texture(airTex, uv).xy - g;
    color = vec4(v, 0.0, 1.0);
}
