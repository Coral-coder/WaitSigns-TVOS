#version 300 es
//#common
// Puts the room just drawn in the place of the one that shows. grid.xy is the part of the picture it fills.
uniform sampler2D tintTex;
uniform sampler2D litATex;
uniform sampler2D litBTex;
uniform sampler2D frontTex;
in vec2 uv;
layout(location = 0) out vec4 tint;
layout(location = 1) out vec4 litA;
layout(location = 2) out vec4 litB;
layout(location = 3) out vec4 front;
void main() {
    vec2 p = uv * grid.xy;
    tint = texture(tintTex, p); litA = texture(litATex, p); litB = texture(litBTex, p); front = texture(frontTex, p);
}
