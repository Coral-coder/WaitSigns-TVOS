#version 300 es
precision highp float;
precision highp sampler2D;
// A picture as it is, at another size.
uniform sampler2D srcTex;
in vec2 uv;
out vec4 color;
void main() { color = texture(srcTex, uv); }
