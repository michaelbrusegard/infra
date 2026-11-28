#version 440

// A soft elliptical shade behind the login stack, fading out towards the edges.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 itemSize;
    vec2 centre;
    vec2 reach;
    float inner;
    float outer;
};

void main()
{
    vec2 p = qt_TexCoord0 * itemSize;
    float d = length((p - centre) / reach);
    float a = mix(inner, outer, smoothstep(0.0, 1.0, d));
    fragColor = vec4(0.0, 0.0, 0.0, a) * qt_Opacity;
}
