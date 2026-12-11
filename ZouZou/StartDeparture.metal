#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

[[ stitchable ]] half4 startDeparture(
    float2 position, SwiftUI::Layer photo, float2 size, float2 origin,
    float gather, float travel, float radius, float farthest, float halfPixel,
    float4 profile, half4 violet, half4 blue, half4 cyan, half4 rose, half4 background
) {
    // Keep the terminal frame clear until the host removes the overlay.
    if (travel >= 1.0 || any(position < 0.0) || any(position > size)) return half4(0.0);

    float2 delta = position - origin;
    float distance = length(delta);
    float gap = distance - radius; // positive = old side, ahead of the same circular front
    float tailWidth = profile.x;
    float crestWidth = profile.y;
    float cover = smoothstep(-7.0, 0.0, gap);
    if (gap <= -tailWidth) return half4(0.0);

    float2 direction = delta / max(distance, 0.001);
    float opening = smoothstep(0.0, 22.0, radius);
    half4 old = half4(0.0);
    if (cover > 0.0) {
        // Inverse radial mapping: read farther out to draw the photo inward. Use a longer
        // falloff than the web reference so the upper map moves even with Start near the bottom.
        // d * exp(-d / falloff) peaks at d = falloff; normalize there and cap the peak.
        float falloff = max(1.0, 0.70 * farthest);
        float unit = distance / falloff;
        float peak = min(65.0, 0.114 * falloff);
        // The clock keeps gather loaded during the sweep; only the approaching rim relaxes it.
        float compression = 1.0 - opening * (1.0 - smoothstep(-7.0, 38.0, gap));
        float pull = saturate(gather) * compression * peak * unit * exp(1.0 - unit);

        // The image bends just ahead of the colored crest. No additional texture reads.
        float push = smoothstep(-5.0, 3.0, gap) * (1.0 - smoothstep(3.0, 26.0, gap));
        float rebound = smoothstep(12.0, 25.0, gap) * (1.0 - smoothstep(25.0, 43.0, gap));
        float2 offset = direction * (pull + opening * profile.z * (0.35 * rebound - push));

        float2 low = min(float2(halfPixel), size * 0.5);
        float2 high = size - low;
        // Ease into the edge instead of stretching its last row of texels, then clamp to pixel centers.
        float2 room = select(position - low, high - position, offset >= 0.0);
        offset *= smoothstep(float2(0.0), max(float2(1.0), 1.25 * abs(offset)), room);
        old = photo.sample(clamp(position + offset, low, high));
        old = half4(old.rgb + (half(1.0) - old.a) * background.rgb, 1.0h) * half(cover);
    }

    float crestFront = 0.42 * crestWidth;
    if (opening <= 0.0 || gap >= crestFront) return old;

    // Rounded colored crest and a shorter-lived translucent wake on the new side.
    // The color can straddle the edge; snapshot alpha never becomes translucent ahead of it.
    float crest = smoothstep(-0.58 * crestWidth, -1.0, gap) * (1.0 - smoothstep(1.0, crestFront, gap));
    float tail = smoothstep(-tailWidth, -4.0, gap) * (1.0 - smoothstep(-4.0, 2.0, gap));
    half alpha = half(opening * (profile.w * crest + 0.24 * tail * (1.0 - crest)));
    // sin(angle from straight up) = direction.x; use a wider palette range on the visible upper arc.
    float across = smoothstep(-tailWidth, crestFront, gap);
    float hue = 0.51 + 1.30 * direction.x + 0.28 * (across - 0.8);
    half3 color = mix(violet.rgb, blue.rgb, half(smoothstep(0.0, 0.22, hue)));
    color = mix(color, cyan.rgb, half(smoothstep(0.22, 0.5, hue)));
    // Curve through violet so the cyan-to-rose transition doesn't wash to gray.
    half towardRose = half(smoothstep(0.54, 0.83, hue));
    color = mix(mix(color, violet.rgb, towardRose), mix(violet.rgb, rose.rgb, towardRose), towardRose);
    return half4(color * alpha, alpha) + old * (half(1.0) - alpha);
}
