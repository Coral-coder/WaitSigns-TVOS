#version 300 es
//#common
// A small, soft picture of all the flames together: the bloom around them, and what lights the room.
uniform sampler2D flame0Tex;
uniform sampler2D flame1Tex;
uniform sampler2D flame2Tex;
uniform sampler2D lastTex;
in vec2 uv;
out vec4 color;

void main() {
    vec3 sum = vec3(0.0); float fore = 0.0;
    for (int j = 0; j < 4; j++) for (int i = 0; i < 4; i++) {
        vec2 p = uv + (vec2(float(i), float(j)) - 1.5) * 0.25 * grid.xy;
        sum += glowOf(texture(flame0Tex, p).xy) + glowOf(texture(flame1Tex, p).xy);
        vec3 g = glowOf(texture(flame2Tex, p).xy);
        sum += g; fore += dot(g, vec3(0.45, 0.45, 0.10));
    }
    color = mix(texture(lastTex, uv), vec4(sum, fore) / 16.0, 0.55);   // the fourth number: the front sheet's share
}
