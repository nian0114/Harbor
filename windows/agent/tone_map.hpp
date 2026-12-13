#pragma once

namespace harbor {
// scRGB 1.0 is 80 nits. Preserve shadows and reserve the top quarter
// of the SDR range for a smooth shoulder with unit slope at the knee.
#define HB_SDR_CURVE \
    float sdrScale(float peak) { \
        if (peak <= 0.75f) return 1.0f; \
        return (1.0f - 0.0625f / (peak - 0.5f)) / peak; \
    }
#define HB_CURVE_TEXT(code) #code
#define HB_EXPAND_CURVE(code) HB_CURVE_TEXT(code)
inline HB_SDR_CURVE
inline constexpr char toneShader[] = HB_EXPAND_CURVE(HB_SDR_CURVE) R"(
Texture2D<float4> capture : register(t0);
float4 vertex(uint id : SV_VertexID) : SV_Position {
    return float4(id == 1 ? 3 : -1, id == 2 ? -3 : 1, 0, 1);
}
float srgb(float c) {
    return c <= 0.0031308f ? 12.92f*c : 1.055f*pow(c,1.0f/2.4f)-0.055f;
}
float4 pixel(float4 position : SV_Position) : SV_Target {
    float3 rgb = max(0.0f, capture.Load(int3(position.xy,0)).rgb);
    rgb *= sdrScale(max(rgb.r,max(rgb.g,rgb.b)));
    return float4(srgb(rgb.r),srgb(rgb.g),srgb(rgb.b),1);
}
)";
#undef HB_SDR_CURVE
#undef HB_CURVE_TEXT
#undef HB_EXPAND_CURVE
}
