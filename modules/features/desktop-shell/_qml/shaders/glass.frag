#version 440

// Black glass: a rounded slab that stays dark in the middle and bends and
// catches the backdrop along its rim.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 itemSize;
    vec2 glassSize;
    vec2 sourceSize;
    vec2 sourceOffset;
    float pad;
    float radius;
    float bezel;
    float thickness;
    float frost;
    float darkness;
    float shine;
    float shadow;
    vec4 rimColor;
};

layout(binding = 1) uniform sampler2D source;

float box(vec2 q, vec2 h, float r)
{
    vec2 d = abs(q) - h + r;
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - r;
}

vec3 backdrop(vec2 p, float lod)
{
    vec2 uv = clamp((p + sourceOffset) / sourceSize, vec2(0.0005), vec2(0.9995));
    return textureLod(source, uv, lod).rgb;
}

vec3 frosted(vec2 p, float lod)
{
    float s = exp2(lod);
    vec3 c = backdrop(p, lod) * 0.36;
    c += backdrop(p + vec2(s, 0.0), lod) * 0.16;
    c += backdrop(p - vec2(s, 0.0), lod) * 0.16;
    c += backdrop(p + vec2(0.0, s), lod) * 0.16;
    c += backdrop(p - vec2(0.0, s), lod) * 0.16;
    return c;
}

void main()
{
    vec2 p = qt_TexCoord0 * itemSize;
    vec2 h = glassSize * 0.5;
    vec2 q = p - vec2(pad) - h;
    float r = min(radius, min(h.x, h.y));

    float d = box(q, h, r);
    float cover = clamp(0.5 - d, 0.0, 1.0);

    vec2 g = vec2(box(q + vec2(0.5, 0.0), h, r) - box(q - vec2(0.5, 0.0), h, r),
                  box(q + vec2(0.0, 0.5), h, r) - box(q - vec2(0.0, 0.5), h, r));
    vec2 n = dot(g, g) > 1e-8 ? normalize(g) : vec2(0.0);

    float depth = clamp(-d / max(bezel, 0.001), 0.0, 1.0);
    float curve = 1.0 - sqrt(1.0 - (1.0 - depth) * (1.0 - depth));
    vec2 bend = -n * curve * thickness;

    vec3 c;
    c.r = frosted(p + bend * 1.10, frost).r;
    c.g = frosted(p + bend, frost).g;
    c.b = frosted(p + bend * 0.90, frost).b;

    float body = mix(darkness * 0.45, darkness, smoothstep(0.0, 1.0, depth));
    c = mix(c, vec3(0.0), body);

    vec2 light = normalize(vec2(-0.5, -0.86));
    float glint = pow(abs(dot(n, light)), 3.0);
    float edge = pow(1.0 - depth, 8.0);
    c += rimColor.rgb * rimColor.a * shine * edge * (0.3 + 0.7 * glint);

    float s = box(q - vec2(0.0, 4.0), h, r);
    float fall = shadow * (1.0 - smoothstep(-6.0, pad, s)) * (1.0 - cover);

    fragColor = vec4(c * cover, cover + fall) * qt_Opacity;
}
