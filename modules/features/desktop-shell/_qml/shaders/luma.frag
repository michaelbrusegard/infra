#version 440

// Turns white-on-black line art into white with alpha.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
};

layout(binding = 1) uniform sampler2D source;

void main()
{
    float l = texture(source, qt_TexCoord0).r;
    fragColor = vec4(vec3(l), l) * qt_Opacity;
}
