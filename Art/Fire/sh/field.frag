#version 300 es
//#common
// What the light of the flames, or of the embers, does at each point near the logs: which way most of it comes from,
// and how much there is. Every scrap of flame counts, by how bright and how near it is, so the light on the wood moves
// as the flames do. First and second number: across and up; third: how much, from the flames behind; fourth: from those
// in front.
uniform sampler2D srcTex;
in vec2 uv;
out vec4 color;

void main() {
    vec2 p = FIELD_AT + uv * FIELD;
    vec4 sum = vec4(0.0);
    for (int j = 0; j < 12; j++) for (int i = 0; i < 16; i++) {
        vec2 s = vec2((float(i) + 0.5) / 16.0, (float(j) + 0.5) / 12.0);
        vec4 g = textureLod(srcTex, s, 0.0);
        float fore = g.a, back = max(dot(g.rgb, vec3(0.45, 0.45, 0.10)) - fore, 0.0);
        vec2 o = BOX_AT + s * BOX - p; float r2 = dot(o, o) + grid.x * grid.x, w = 1.0 / (r2 * sqrt(r2));
        sum += vec4(o * (back + fore * grid.y), vec2(back, fore) * grid.x) * w;
    }
    color = sum * BOX.x * BOX.y / 192.0;
}
