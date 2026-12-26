#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// MARK: - Helpers (sRGB <-> Linear & SDF)

static inline float glClamp01(float x) {
    return clamp(x, 0.0f, 1.0f);
}

static inline float3 glClamp01(float3 x) {
    return clamp(x, float3(0.0f), float3(1.0f));
}

// engine.ts: The reference darkens linear colour; on sRGB values the same factor is k^(1/2.2).
static inline float glassDim(float k) {
    return pow(glClamp01(k), 1.0f / 2.2f);
}

static inline float3 glassDim3(float3 k) {
    return pow(glClamp01(k), float3(1.0f / 2.2f));
}

static inline float srgbChannelToLinear(float c) {
    float v = glClamp01(c);
    return v <= 0.04045f ? (v / 12.92f) : pow((v + 0.055f) / 1.055f, 2.4f);
}

static inline float3 srgbToLinear3(float3 c) {
    return float3(srgbChannelToLinear(c.x), srgbChannelToLinear(c.y), srgbChannelToLinear(c.z));
}

static inline float glassRoundRect(float2 p, float2 b, float r) {
    float2 q = abs(p) - b + r;
    return length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - r;
}

static inline float glassHeight(float2 p, float2 halfSize, float radius, float bevel) {
    float d = glassRoundRect(p, halfSize, radius);
    float t = pow(glClamp01(-d / bevel), 1.0f / 1.4f);
    return sqrt(max(0.0f, 1.0f - (1.0f - t) * (1.0f - t)));
}

// MARK: - Part 1: Stitchable Liquid Glass Capsule Shader (1:1 port of engine.ts material="tinted")
//
// Parameters (packed cleanly to stay well under Metal argument limits):
// - canvasAndUnit: (canvasWidthPt, canvasHeightPt, unitPtPerDesign, devicePxInDesign)
// - bodyFrame:     (centerXDesign, centerYDesign, halfWidthDesign, halfHeightDesign)
// - optics:        (radiusDesign, bevelDesign, pressAmount, opacity)
// - shadowParams:  (shadowAmount, shadowSoftDesign, shadowOffsetDesign, edgeClear)
// - colorSRGB:     (r, g, b) in sRGB 0..1 (#0a6cff -> 10/255, 108/255, 1.0)
// - surfaceSRGB:   (r, g, b) in sRGB 0..1 (underlying sheet background)
// - glowParams:    (glowXDesign, glowYDesign, glowRadiusDesign, glowAmount)
// - lightParams:   (lightXDesign, lightYDesign, lightRadiusDesign, lightStrength)
[[ stitchable ]] half4 liquidGlassCapsule(
    float2 position,
    half4 currentColor,
    float4 canvasAndUnit,
    float4 bodyFrame,
    float4 optics,
    float4 shadowParams,
    float3 colorSRGB,
    float3 surfaceSRGB,
    float4 glowParams,
    float4 lightParams
) {
    float2 canvasSizePt = canvasAndUnit.xy;
    float unitPt = max(canvasAndUnit.z, 1e-4f);
    float uDevicePx = max(canvasAndUnit.w, 1e-4f);

    float2 uCenter = bodyFrame.xy;
    float2 uHalf = max(bodyFrame.zw, float2(0.5f));
    float uRadius = optics.x;
    float bevel = max(optics.y, 2.0f);
    float uOpacity = glClamp01(optics.w);

    float shadowAmount = shadowParams.x;
    float shadowSoft = shadowParams.y;
    float shadowOffset = shadowParams.z;
    float uEdgeClear = shadowParams.w;

    // Local coordinates in DESIGN_HEIGHT = 120 units (origin at capsule center, +y downward).
    float2 local = position / unitPt - uCenter;
    float dist = glassRoundRect(local, uHalf, uRadius);

    float ny = local.y / uHalf.y;
    float nx = local.x / uHalf.x;
    float ly = local.y;

    // Drop shadow: tight + ambient, kept near the glass, faded before the canvas edge.
    float vFade = smoothstep(-0.1f, 0.9f, ny) * 0.92f + 0.08f;
    float outside = smoothstep(-4.0f, 14.0f, dist);
    float nearSh = 1.0f - smoothstep(-6.0f, shadowSoft, glassRoundRect(local - float2(0.0f, shadowOffset), uHalf, uRadius));
    float farSh = 1.0f - smoothstep(-10.0f, shadowSoft * 1.5f, glassRoundRect(local - float2(0.0f, shadowOffset * 1.6f), uHalf, uRadius));

    float borderPt = min(min(position.x, position.y), min(canvasSizePt.x - position.x, canvasSizePt.y - position.y));
    // engine.ts fades over 14 device px near canvas border; convert 14 device px -> points via uDevicePx * unitPt.
    float pxPt = uDevicePx * unitPt;
    float sh = clamp((nearSh + farSh) * shadowAmount * vFade * outside, 0.0f, 0.85f) * smoothstep(0.0f, 14.0f * pxPt, borderPt);
    float shadowAlpha = 1.0f - glassDim(1.0f - sh);

    float aa = max(uDevicePx, 1e-4f);
    float mask = 1.0f - smoothstep(-aa, aa, dist);
    if (mask <= 0.0f) {
        float a = shadowAlpha * uOpacity;
        return half4(0.0h, 0.0h, 0.0h, half(a));
    }

    // Glow (press & pulse center luminance lift).
    float glowAt = 0.0f;
    if (glowParams.w > 0.0f) {
        float2 gd = (local - glowParams.xy) / max(glowParams.z, 1.0f);
        glowAt = glowParams.w * exp(-dot(gd, gd));
    }

    // Surface normal from the bevel height field (engine.ts verbatim).
    float e = 1.25f;
    float h = glassHeight(local, uHalf, uRadius, bevel);
    float hx1 = glassHeight(local + float2(e, 0.0f), uHalf, uRadius, bevel);
    float hy1 = glassHeight(local + float2(0.0f, e), uHalf, uRadius, bevel);
    float2 grad = float2(hx1 - h, hy1 - h) / e;
    float3 normal = normalize(float3(-grad * 42.0f, 1.0f));
    float depth = glClamp01(1.0f - h);

    float uEdgeBand = 0.35f;
    float edge = 1.0f - smoothstep(0.0f, bevel * uEdgeBand, -dist);
    float dx1 = glassRoundRect(local + float2(e, 0.0f), uHalf, uRadius);
    float dy1 = glassRoundRect(local + float2(0.0f, e), uHalf, uRadius);
    float2 dir = normalize(float2(dx1 - dist, dy1 - dist) + 1e-6f);

    // Tinted glass: its own colour in the middle, thinning towards the rim.
    float3 glass = mix(surfaceSRGB, colorSRGB, 1.0f - edge * uEdgeClear);

    // Top reflection (uTopRefl = 0.3, uTopBase = 0.02).
    float top = (1.0f - smoothstep(-0.05f, 0.75f, ny)) * (1.0f - nx * 0.12f) * 0.3f * 0.6f + 0.02f;
    glass *= glassDim3(1.0f - float3(1.0f, 1.0f, 0.72f) * top);

    // Inner shading (uInner = 0.1): just inside the rim, a wide band on the left, a deep ring.
    float up = glClamp01(-dir.y);
    float right = glClamp01(dir.x);
    float left = glClamp01(-dir.x);
    float down = glClamp01(dir.y);
    float inner = 0.1f;
    float innerBand = smoothstep(bevel * -0.19f, bevel * -0.024f, dist);
    glass *= glassDim(1.0f - innerBand * (up + left * 0.6f + right * 0.3f + down * 0.15f) * inner * 2.2f);
    float deepBand = smoothstep(bevel * -0.73f, bevel * -0.13f, dist);
    glass *= glassDim(1.0f - deepBand * left * inner * 2.0f);
    float ringU = (dist + bevel * 0.45f) / (bevel * 0.26f);
    float ring = exp(-ringU * ringU);
    glass *= glassDim(1.0f - ring * (right * 0.9f + up * 0.5f + left * 0.4f + down * 0.3f) * inner * 1.5f);

    // Rim light + Fresnel (uRim = 0.55, uFresnel = 0.02, MIRROR.bounce = 0.6).
    float fresnel = pow(glClamp01(1.0f - normal.z), 6.0f);
    float rimW = max(uDevicePx * 1.1f, 1.0f);
    float rimLine = 1.0f - smoothstep(0.0f, rimW * 1.6f, abs(dist + rimW * 1.8f));
    float fall = exp(-(ly / 30.0f) * (ly / 30.0f));
    float rimDir = right * right * fall * 0.9f + down * down * 0.2f + left * left * 0.55f;
    float3 rimCol = float3(1.0f);
    rimCol = mix(rimCol, float3(0.6f), left * 0.85f);
    glass += rimCol * (rimLine * rimDir * 0.55f + fresnel * right * 0.02f);

    // Glow: luminance L becomes L^(1 / (1 + glowHere)) while preserving chromaticity.
    if (glowAt > 0.0f) {
        float glassL = max(dot(glass, float3(0.2126f, 0.7152f, 0.0722f)), 1e-4f);
        glass *= pow(glassL, 1.0f / (1.0f + glowAt)) / glassL;
    }

    // Pointer light (LIGHT): soft white light pool where press landed.
    if (lightParams.w > 0.0f) {
        float white = lightParams.w * max(1.0f - length(local - lightParams.xy) / max(lightParams.z, 1e-3f), 0.0f);
        if (white > 0.0f) {
            glass = mix(glass, float3(1.0f), min(white, 1.0f));
        }
    }

    // Caustic: warm light gathering inside the bottom edge (uCaustic = 0.08).
    glass += float3(1.0f, 0.92f, 0.86f) * smoothstep(0.72f, 0.98f, depth) * down * 0.08f;

    float3 clampedSRGB = glClamp01(glass);
    // SwiftUI stitchable colorEffect operates in display sRGB; output premultiplied sRGB directly so #0a6cff stays exact.
    float outAlpha = (shadowAlpha * (1.0f - mask) + mask) * uOpacity;
    float3 outPremul = (clampedSRGB * mask) * uOpacity;
    return half4(half3(outPremul), half(outAlpha));
}

// Radial inward suction lens for the live Start button during gather / snap / letGo / releasing,
// combining `sweepGatherFragment`'s exact radial exponential field (`near`) with `glass-sweep.ts`'s
// `sinking` pull (`sink`) so the full-width capsule, its liquid bevel, and its label are visibly
// drawn inward into the button's center in lockstep with the global screen.
// - centerLocal: button center in the padded container's local point coordinates
// - gatherParams: (gather, spanPt, reachPt, sinkMix)
[[ stitchable ]] float2 liquidGlassButtonGather(
    float2 position,
    float2 centerLocal,
    float4 gatherParams
) {
    float gather = gatherParams.x;
    if (gather <= 0.0005f) {
        return position;
    }
    float span = max(gatherParams.y, 120.0f);
    float reach = max(gatherParams.z, span);
    float sink = glClamp01(gatherParams.w);

    float2 d = position - centerLocal;
    float dist = length(d);
    float within = 1.0f - smoothstep(0.6f * reach, reach, dist);
    float near = exp(-dist / max(0.45f * span, 1.0f));
    float pullFactor = mix(near, 1.0f, sink);
    float2 move = d * (gather * 0.16f * pullFactor) * within;
    return position + move;
}

// MARK: - Part 2: Full-Screen MTKView Shaders (1:1 port of glass-gather.ts & glass-wave-renderer.ts)

struct SweepVertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex SweepVertexOut sweepQuadVertex(uint vid [[vertex_id]]) {
    // Fullscreen triangle covering [-1, 1]^2 without diagonal seam.
    float2 pos = float2((vid == 1) ? 3.0f : -1.0f, (vid == 2) ? 3.0f : -1.0f);
    SweepVertexOut out;
    out.position = float4(pos, 0.0f, 1.0f);
    // Metal texture coordinates have (0, 0) at top-left, while NDC +y is up.
    out.uv = float2(pos.x * 0.5f + 0.5f, 0.5f - pos.y * 0.5f);
    return out;
}

struct SweepCopyUniforms {
    float lod;
};

fragment float4 sweepCopyFragment(
    SweepVertexOut in [[stage_in]],
    texture2d<float, access::sample> tex [[texture(0)]],
    constant SweepCopyUniforms &u [[buffer(0)]]
) {
    constexpr sampler samp(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    return tex.sample(samp, in.uv, level(u.lod));
}

struct SweepBlurUniforms {
    float2 stepUV;
    float sigma;
};

fragment float4 sweepBlurFragment(
    SweepVertexOut in [[stage_in]],
    texture2d<float, access::sample> tex [[texture(0)]],
    constant SweepBlurUniforms &u [[buffer(0)]]
) {
    constexpr sampler samp(coord::normalized, address::clamp_to_edge, filter::linear);
    float r = min(48.0f, ceil(u.sigma * 3.0f));
    float4 acc = float4(0.0f);
    float wsum = 0.0f;
    float invTwoSigma2 = 0.5f / max(u.sigma * u.sigma, 1e-4f);
    for (float i = -r; i <= r; i += 1.0f) {
        float w = exp(-i * i * invTwoSigma2);
        acc += tex.sample(samp, clamp(in.uv + u.stepUV * i, float2(0.0f), float2(1.0f))) * w;
        wsum += w;
    }
    return acc / max(wsum, 1e-5f);
}

// 1:1 port of glass-gather.ts FRAGMENT for waiting / snap / releasing phases.
struct SweepGatherUniforms {
    float2 resPt;
    float2 originPt;
    float dpr;
    float span;
    float reach;
    float scale;
    float gather;
    float haze;
    float pull;      // 0.16
    float falloff;   // 0.45
    float hazePx;    // 16.0
    float pad0;
};

static inline float4 samplePageMip(
    texture2d<float, access::sample> pageTex,
    float2 pPt,
    float2 resPt,
    float lod
) {
    constexpr sampler samp(coord::normalized, address::clamp_to_edge, filter::linear, mip_filter::linear);
    float2 uv = clamp(pPt / max(resPt, float2(1.0f)), float2(0.0005f), float2(0.9995f));
    return pageTex.sample(samp, uv, level(max(0.0f, lod)));
}

static inline float4 sampleGatherSpiral(
    texture2d<float, access::sample> pageTex,
    float2 pPt,
    float2 resPt,
    float rPt,
    float dpr
) {
    if (rPt < 0.4f) {
        return samplePageMip(pageTex, pPt, resPt, 0.0f);
    }
    float lod = max(0.0f, log2(max(rPt * dpr / 5.0f, 1.0f)));
    float4 acc = samplePageMip(pageTex, pPt, resPt, lod);
    for (int i = 1; i < 16; i++) {
        float fi = float(i);
        float a = fi * 2.39996f;
        float2 offset = float2(cos(a), sin(a)) * sqrt(fi / 16.0f) * rPt;
        acc += samplePageMip(pageTex, pPt + offset, resPt, lod);
    }
    return acc / 16.0f;
}

fragment float4 sweepGatherFragment(
    SweepVertexOut in [[stage_in]],
    texture2d<float, access::sample> uPage [[texture(0)]],
    constant SweepGatherUniforms &u [[buffer(0)]]
) {
    float2 px = in.uv * u.resPt;
    float2 d = px - u.originPt;
    float dist = length(d);
    float within = 1.0f - smoothstep(0.6f * u.reach, u.reach, dist);

    float near = exp(-dist / max(u.falloff * u.span, 1.0f));
    float2 move = d * u.gather * u.pull * near * within;
    float2 room = select(px, u.resPt - px, move >= 0.0f);
    move *= smoothstep(float2(0.0f), max(float2(1.0f), 1.25f * abs(move)), room);
    float blur = u.haze * u.hazePx * u.scale * near * near
        * smoothstep(48.0f, 48.0f + 0.22f * u.span, dist) * within;

    float2 sp = px + move;
    float4 col = sampleGatherSpiral(uPage, sp, u.resPt, blur, u.dpr);
    return float4(col.rgb, 1.0f);
}

// 1:1 port of glass-wave-renderer.ts MAIN_FRAG (+ 240ms letGo gather relaxation on content).
constant float kCoverZone = 60.0f;
constant float kWavePi = 3.14159265f;
constant int kWaveLumps = 7;

struct SweepWaveUniforms {
    float2 size;       // scaled wave viewport (vw, vh)
    float2 px;         // backing drawable size in pixels
    // uF[0..19] packed into 5 float4s:
    // f0: (ox, oy, spine, radius)
    // f1: (squash, time, energy, swell)
    // f2: (width, height, gravity, glow)
    // f3: (clearRadius, rim, tilt, ringFlag)
    // f4: (hold, launchedFlag, hairClearRadius, chromaGravity)
    float4 f0;
    float4 f1;
    float4 f2;
    float4 f3;
    float4 f4;

    int contentFlag;
    int revealedFlag;
    int lensFlag;
    int sameFlag;
    int roundFlag;
    int palCount;
    float floorOwn;
    float releaseDist;

    float amplitude;
    float lensWidth;
    float blur;
    float blurAhead;
    float blurBehind;
    float nearBlur;
    float lead;

    float tail;
    float strength;
    float rimWidth;
    float rimSoftness;
    float corner;
    float uneven;
    float pulse;
    float hairW;

    float hairO;
    float hairWhite;
    float light;
    // 240ms letGo gather relaxation on content ahead of the wave:
    float letGoGather;
    float letGoHaze;
    float2 letGoOrigin; // in `size` coordinates
    float letGoSpan;
    float letGoReach;

    float4 aheadLab;
    float4 behindLab;
    float4 palLab[9];
    float4 lumps[7];
    // (nearScale, farScale, falloffPt, buttonCornerPt): 聚拢引力近端/远端缩放、过渡距离与按钮圆角
    float4 pullProfile;
    // (centerX, centerY, halfW, halfH): 作为黑洞区域的按钮矩形
    float4 buttonRect;
};

struct WaveField {
    float d;
    float2 n;
    float2 q;
    float2 raw;
    float g;
};

static inline float waveHeldAt(float2 p, float2 origin, float hold) {
    if (hold <= 0.0f) return 1.0f;
    return smoothstep(hold * 0.9f, hold * 1.8f, length(p - origin));
}

static inline WaveField waveFieldAt(float2 p, constant SweepWaveUniforms &u) {
    float2 origin = u.f0.xy;
    float spine = u.f0.z;
    float radius = u.f0.w;
    float squash = u.f1.x;
    float time = u.f1.y;
    float swell = u.f1.w;
    float tilt = u.f3.z;
    float ringFlag = u.f3.w;

    float2 raw = p - origin;
    float cs = cos(tilt), sn = sin(tilt);
    float2 q = float2(cs * raw.x + sn * raw.y, -sn * raw.x + cs * raw.y);
    float mx = q.x * squash;
    float2 v = float2(max(abs(mx) - spine, 0.0f), q.y);
    float l = max(length(v), 1e-3f);
    float sx = q.x < 0.0f ? -1.0f : (q.x > 0.0f ? 1.0f : 0.0f);
    float2 grad = float2(v.x * sx * squash, v.y) / l;
    float g = max(length(grad), 1e-3f);
    float bend;
    if (ringFlag > 0.5f) {
        float a = atan2(q.y, q.x);
        bend = 0.62f * sin(2.0f * a + time * 1.1f) + 0.38f * sin(3.0f * a - time * 1.5f + 1.7f);
    } else {
        float s = mx * 0.0058f;
        bend = 0.62f * sin(s + time * 1.1f) + 0.38f * sin(s * 2.1f - time * 1.5f + 1.7f);
    }
    float2 n = grad / g;
    WaveField o;
    o.d = (l - radius) / g + swell * bend;
    o.n = float2(cs * n.x - sn * n.y, sn * n.x + cs * n.y);
    o.q = q;
    o.raw = raw;
    o.g = g;
    return o;
}

static inline float3 waveSide(
    texture2d<float, access::sample> a,
    texture2d<float, access::sample> b,
    texture2d<float, access::sample> c,
    float2 s,
    float2 size,
    float tn,
    float tf
) {
    constexpr sampler samp(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = clamp(s, float2(0.5f), size - 0.5f) / size;
    float3 col = a.sample(samp, uv).rgb;
    if (tn > 0.002f) col = mix(col, b.sample(samp, uv).rgb, tn);
    if (tf > 0.002f) col = mix(col, c.sample(samp, uv).rgb, tf);
    return col;
}

// 5-sample 连续棱镜光谱权重（总和精确为 1.0，平底色不偏色，还原 DistortionWavesKit 吸入棱镜色散）。
constant int kWaveSpectrumSamples = 5;
constant float3 kWaveSpectrum[kWaveSpectrumSamples] = {
    float3(0.571f, 0.000f, 0.000f),
    float3(0.343f, 0.206f, 0.000f),
    float3(0.086f, 0.588f, 0.086f),
    float3(0.000f, 0.206f, 0.343f),
    float3(0.000f, 0.000f, 0.571f),
};

static inline float3 waveSideSpectrum(
    texture2d<float, access::sample> a,
    texture2d<float, access::sample> b,
    texture2d<float, access::sample> c,
    float2 s,
    float2 size,
    float tn,
    float tf,
    float2 split
) {
    if (dot(split, split) < 0.0625f) {
        return waveSide(a, b, c, s, size, tn, tf);
    }
    float3 col = float3(0.0f);
    for (int i = 0; i < kWaveSpectrumSamples; i++) {
        float along = float(i) / float(kWaveSpectrumSamples - 1) * 2.0f - 1.0f;
        col += waveSide(a, b, c, s + split * along, size, tn, tf) * kWaveSpectrum[i];
    }
    return col;
}

static inline float3 waveSampleSides(
    texture2d<float, access::sample> c0,
    texture2d<float, access::sample> c1,
    texture2d<float, access::sample> c2,
    texture2d<float, access::sample> r0,
    texture2d<float, access::sample> r1,
    texture2d<float, access::sample> r2,
    float2 s,
    float2 sContent,
    float2 size,
    float tn,
    float tf,
    float tnContent,
    float tfContent,
    float2 contentSplit,
    int sameFlag,
    bool showRevealed,
    float cover
) {
    float3 col = float3(0.0f);
    if (sameFlag == 1) {
        col = waveSideSpectrum(c0, c1, c2, sContent, size, tnContent, tfContent, contentSplit);
    } else {
        if (showRevealed) {
            col = waveSide(r0, r1, r2, s, size, tn, tf);
        }
        if (cover > 0.0f) {
            col = mix(col, waveSideSpectrum(c0, c1, c2, sContent, size, tnContent, tfContent, contentSplit), cover);
        }
    }
    return col;
}

static inline float continuousRectSDF(float2 p, float2 halfSize, float radius) {
    float a = min(radius * 1.528665f, min(halfSize.x, halfSize.y));
    float2 q = abs(p) - (halfSize - a);
    if (q.x <= 0.0f || q.y <= 0.0f) {
        return max(abs(p.x) - halfSize.x, abs(p.y) - halfSize.y);
    }
    const float n = 3.26f;
    float2 u = q / max(a, 1e-4f);
    float norm = pow(pow(u.x, n) + pow(u.y, n), 1.0f / n);
    float2 gg = pow(u / max(norm, 1e-4f), float2(n - 1.0f));
    return (norm - 1.0f) * a / max(length(gg), 1e-3f);
}

static inline float waveEdgeSDF(float2 p, float2 halfSize, float radius, int roundFlag) {
    if (roundFlag == 0 && radius > 0.0f) {
        return continuousRectSDF(p, halfSize, radius);
    }
    float r = min(radius, min(halfSize.x, halfSize.y));
    float2 q = abs(p) - (halfSize - r);
    return length(max(q, 0.0f)) + min(max(q.x, q.y), 0.0f) - r;
}

static inline float2 wavePerimeterAt(float2 p, float2 halfSize, float r) {
    float ex = max(halfSize.x - r, 0.0f);
    float ey = max(halfSize.y - r, 0.0f);
    float arc = 0.5f * kWavePi * r;
    float P = 4.0f * (ex + ey + arc);
    float ax = abs(p.x), ay = abs(p.y);
    if (r > 0.0f && ax > ex && ay > ey) {
        float2 v = p - float2((p.x < 0.0f ? -1.0f : 1.0f) * ex, (p.y < 0.0f ? -1.0f : 1.0f) * ey);
        float a, base;
        if (p.x >= 0.0f && p.y < 0.0f) { a = atan2(v.x, -v.y); base = ex; }
        else if (p.x >= 0.0f) { a = atan2(v.y, v.x); base = ex + arc + 2.0f * ey; }
        else if (p.y >= 0.0f) { a = atan2(-v.x, v.y); base = 3.0f * ex + 2.0f * arc + 2.0f * ey; }
        else { a = atan2(-v.y, -v.x); base = 3.0f * ex + 3.0f * arc + 4.0f * ey; }
        return float2(base + r * clamp(a, 0.0f, 0.5f * kWavePi), max(P, 1.0f));
    }
    bool sideHit = ax > ex ? true : (ay > ey ? false : (halfSize.x - ax) < (halfSize.y - ay));
    if (sideHit) {
        return float2(p.x >= 0.0f ? ex + arc + (p.y + ey) : 3.0f * ex + 3.0f * arc + 2.0f * ey + (ey - p.y), max(P, 1.0f));
    }
    return float2(p.y < 0.0f ? (p.x >= 0.0f ? p.x : P + p.x) : ex + 2.0f * arc + 2.0f * ey + (ex - p.x), max(P, 1.0f));
}

static inline float waveRimThickness(float s, float P, constant SweepWaveUniforms &u) {
    float t = 0.08f;
    for (int i = 0; i < kWaveLumps; i++) {
        float3 lump = u.lumps[i].xyz;
        float ds = s - lump.x;
        ds -= P * floor(ds / P + 0.5f);
        float k = ds / max(lump.y, 1e-3f);
        t += lump.z * exp(-k * k);
    }
    return t / 1.0498f;
}

static inline float waveDither(float2 fragCoord) {
    return fract(52.9829189f * fract(dot(fragCoord, float2(0.06711056f, 0.00583715f)))) - 0.5f;
}

static inline float3 wavePaletteAt(float uVal, constant SweepWaveUniforms &u) {
    int count = max(u.palCount, 1);
    float x = fract(uVal) * float(count);
    int i = min(int(x), count - 1);
    int j = (i + 1 == count) ? 0 : (i + 1);
    float m = fract(x);
    m = m * m * (3.0f - 2.0f * m);
    return mix(u.palLab[i].xyz, u.palLab[j].xyz, m);
}

static inline float3 oklabToSRGB(float3 c) {
    float l = c.x + 0.3963377774f * c.y + 0.2158037573f * c.z;
    float m = c.x - 0.1055613458f * c.y - 0.0638541728f * c.z;
    float s = c.x - 0.0894841775f * c.y - 1.2914855480f * c.z;
    l = l * l * l;
    m = m * m * m;
    s = s * s * s;
    float3 lin = clamp(float3(
        +4.0767416621f * l - 3.3077115913f * m + 0.2309699292f * s,
        -1.2684380046f * l + 2.6097574011f * m - 0.3413193965f * s,
        -0.0041960863f * l - 0.7034186147f * m + 1.7076147010f * s
    ), 0.0f, 1.0f);
    return mix(12.92f * lin, 1.055f * pow(max(lin, float3(0.0f)), float3(1.0f / 2.4f)) - 0.055f, step(float3(0.0031308f), lin));
}

fragment float4 sweepWaveMainFragment(
    SweepVertexOut in [[stage_in]],
    texture2d<float, access::sample> uC0 [[texture(0)]],
    texture2d<float, access::sample> uC1 [[texture(1)]],
    texture2d<float, access::sample> uC2 [[texture(2)]],
    texture2d<float, access::sample> uR0 [[texture(3)]],
    texture2d<float, access::sample> uR1 [[texture(4)]],
    texture2d<float, access::sample> uR2 [[texture(5)]],
    constant SweepWaveUniforms &u [[buffer(0)]]
) {
    // Metal fragment position.xy is already top-left origin in pixels!
    float2 fragPx = in.position.xy;
    float2 p = fragPx * (u.size.x / max(u.px.x, 1.0f));

    WaveField w = waveFieldAt(p, u);
    float energy = u.f1.z;
    float gravity = u.f2.z;
    float chromaGravity = u.f4.w;
    float held = waveHeldAt(p, u.f0.xy, u.f4.x);

    // 黑洞区域是整颗按钮的圆角矩形：吸力形变与吸入色散共用同一份到按钮边界的距离，按钮本身保持清晰静止。
    float holeDist = 0.0f;
    float2 holeOutward = float2(0.0f);
    if (u.lensFlag == 1 || gravity > 0.0005f || chromaGravity > 0.0005f || u.letGoHaze > 0.0005f) {
        float2 buttonQ = p - u.buttonRect.xy;
        float2 buttonHalf = max(u.buttonRect.zw, float2(1.0f));
        float buttonCorner = clamp(u.pullProfile.w, 1.0f, min(buttonHalf.x, buttonHalf.y));
        float2 innerHalf = max(buttonHalf - buttonCorner, float2(0.0f));
        float2 nearest = clamp(buttonQ, -innerHalf, innerHalf);
        float2 outwardVec = buttonQ - nearest;
        float outwardLen = length(outwardVec);
        if (outwardLen > buttonCorner) {
            holeDist = outwardLen - buttonCorner;
            holeOutward = outwardVec / outwardLen;
        }
    }

    // ─── The two screens, through the swell (waveLens) ───
    float2 s = p;
    if (u.lensFlag == 1) {
        float uw = w.d / max(u.lensWidth * (w.d > 0.0f ? 0.85f : 1.5f), 1e-3f);
        float lift = exp(-uw * uw);
        float2 swollen = w.n * energy * u.amplitude * lift * held;
        // 入口处收弱、远端增强：径向比例从 0 平滑过渡到 1，避免近端被猛地抽走、远端几乎不动。
        float radial = 1.0f - exp(-holeDist / max(u.pullProfile.z, 1.0f));
        float pullScale = mix(u.pullProfile.x, u.pullProfile.y, radial);
        s = p - swollen + holeOutward * gravity * pullScale * held;
    }

    // Progressive blur (waveBlurMask).
    float bu = w.d / max(w.d > 0.0f ? u.blurAhead : u.blurBehind, 1e-3f);
    float blurRadius = energy * u.blur * exp(-bu * bu) * held;
    float tn = glClamp01(blurRadius / max(u.nearBlur, 1e-3f));
    tn = tn * tn * (3.0f - 2.0f * tn);
    float tf = glClamp01((blurRadius - u.nearBlur) / max(u.blur - u.nearBlur, 1e-3f));
    tf = tf * tf * (3.0f - 2.0f * tf);

    // 吸入阶段 5-sample 连续棱镜色散（仅由 gravity 驱动，起波后随 gravity 在 0.22s 内平滑消退，
    // 不带波面 swollen 色散，保持起波干净；不叠加高强度高斯模糊，让五层光谱边缘保持清晰锐利）。
    float2 sContent = s;
    float tnContent = tn;
    float tfContent = tf;
    float gatherBlur = 0.0f;
    float2 gatherSplit = float2(0.0f);
    if (chromaGravity > 0.0005f && holeDist > 0.0f) {
        float edgeRamp = smoothstep(0.0f, 12.0f, holeDist);
        float r = max(length(w.raw), 1.0f);
        float aberration = mix(0.78f, 0.58f, u.light);
        // 负号指向按钮中心：暖红/琥珀落于朝向按钮的内侧，冷蓝/紫落于远离按钮的外侧。
        gatherSplit = -holeOutward * (chromaGravity * exp(-r / 240.0f) * edgeRamp * held * aberration);
    }
    if (u.letGoGather > 0.0005f) {
        float2 dLet = s - u.letGoOrigin;
        float distLet = length(dLet);
        float withinLet = 1.0f - smoothstep(0.6f * u.letGoReach, u.letGoReach, distLet);
        float nearLet = exp(-distLet / max(0.45f * u.letGoSpan, 1.0f));
        float2 moveLet = dLet * u.letGoGather * 0.16f * nearLet * withinLet;
        float2 roomLet = select(s, u.size - s, moveLet >= 0.0f);
        moveLet *= smoothstep(float2(0.0f), max(float2(1.0f), 1.25f * abs(moveLet)), roomLet);
        sContent += moveLet;
        float scaleLet = clamp(u.letGoSpan / 600.0f, 0.25f, 1.0f);
        gatherBlur = u.letGoHaze * 16.0f * scaleLet * nearLet * nearLet
            * smoothstep(48.0f, 48.0f + 0.22f * u.letGoSpan, distLet) * withinLet;
    }
    if (gatherBlur > 0.0005f) {
        float effRadius = max(blurRadius, gatherBlur);
        float gtn = glClamp01(effRadius / max(u.nearBlur, 1e-3f));
        tnContent = max(tnContent, gtn * gtn * (3.0f - 2.0f * gtn));
        float farRange = max(max(u.blur, u.nearBlur + 0.001f) - u.nearBlur, 1e-3f);
        float gtf = glClamp01((effRadius - u.nearBlur) / farRange);
        tfContent = max(tfContent, gtf * gtf * (3.0f - 2.0f * gtf));
    }

    float cover = 1.0f;
    if (u.contentFlag == 1 && u.f4.y > 0.5f) {
        cover = smoothstep(-kCoverZone, kCoverZone, w.d);
    }
    if (u.contentFlag == 0) {
        cover = 0.0f;
    }

    // Over live navigation: keep oldScreen opaque ahead of the wavefront and transition smoothly
    // to transparent uRelease points behind the front so the live interactive map shows underneath!
    float own = u.floorOwn;
    if (own < 1.0f) {
        float moved = smoothstep(0.03f, 0.4f, length(s - p));
        own = max(own, max(moved, smoothstep(0.0f, 0.6f, max(blurRadius, gatherBlur))));
        float kept = u.releaseDist > 0.0f ? smoothstep(-u.releaseDist - 40.0f, -u.releaseDist, w.d) : 1.0f;
        if (u.contentFlag == 1) {
            own = max(own, max(cover, kept));
        }
    }

    float3 col = float3(0.0f);
    if (own > 0.0f) {
        bool showRevealed = (u.revealedFlag == 1) && (w.d <= kCoverZone + 6.0f) && (cover < 1.0f);
        col = waveSampleSides(
            uC0, uC1, uC2, uR0, uR1, uR2,
            s, sContent, u.size, tn, tf, tnContent, tfContent,
            gatherSplit,
            u.sameFlag, showRevealed, cover
        );
    }

    // ─── The colour (waveBand) ───
    float d = w.d;
    float time = u.f1.y;
    float glow = u.f2.w;
    float rim = u.f3.y;
    float2 c = p - u.size * 0.5f;
    float inset = max(-waveEdgeSDF(c, u.size * 0.5f, u.corner, u.roundFlag), 0.0f);
    bool nearEdge = (rim > 0.0f) && (inset < max(u.rimWidth * 2.2f * (1.0f + 1.9f * u.uneven), u.hairW * 0.5f + 0.75f));
    if (glow <= 0.0f && !nearEdge) {
        return float4((col + waveDither(fragPx) / 255.0f) * own, own);
    }

    bool ring = u.f3.w > 0.5f;
    float turn = atan2(w.q.y, w.q.x);
    float along = w.q.x * 0.0068f;
    float lobes = ring
        ? 0.5f + 0.5f * sin(2.0f * turn + time * 1.4f) * cos(turn - time * 0.7f + 1.2f)
        : 0.5f + 0.5f * sin(along * 1.3f + time * 1.4f) * cos(along * 0.6f - time * 0.7f + 1.2f);

    float bandA = 0.0f;
    if (glow > 0.0f && d < u.lead) {
        if (d >= 0.0f) {
            float k = 1.0f - d / max(u.lead, 1e-3f);
            bandA = k * k * k * (k * (k * 6.0f - 15.0f) + 10.0f);
        } else {
            bandA = pow(1.0f - glClamp01(-d / max(u.tail * mix(0.6f, 1.3f, lobes), 1e-3f)), 2.3f);
        }
        bandA *= glow * u.strength * mix(0.6f, 1.0f, exp(-inset / 140.0f)) * held;
    }

    float aroundA = atan2(c.y / max(u.size.y, 1.0f), c.x / max(u.size.x, 1.0f));
    float rimA = 0.0f;
    float hairA = 0.0f;
    float shimmer = 0.5f;
    if (nearEdge) {
        float2 edge = wavePerimeterAt(c, u.size * 0.5f, u.corner);
        float thickness = 1.0f;
        if (u.uneven > 0.0f) {
            thickness = max(1.0f + (waveRimThickness(edge.x, edge.y, u) - 1.0f) * u.uneven, 0.04f);
        }
        float hk = inset / max(u.rimWidth * thickness, 1e-3f);
        float hug = exp(-hk * hk);
        float reached = 1.0f - smoothstep(-u.lead * 0.7f, u.lead * 0.5f, d);
        float keptRim = smoothstep(-u.rimSoftness, u.rimSoftness, d + (u.f0.w - u.f3.x) / w.g);
        shimmer = 0.5f + 0.5f * sin(time * 3.4f - edge.x / edge.y * 4.0f * kWavePi);
        rimA = hug * reached * keptRim * rim * mix(1.0f, 0.7f + 0.3f * shimmer, u.pulse);
        if (u.hairW > 0.0f) {
            float line = 1.0f - smoothstep(u.hairW * 0.5f, u.hairW * 0.5f + 0.75f, inset);
            float hairKept = smoothstep(-u.rimSoftness, u.rimSoftness, d + (u.f0.w - u.f4.z) / w.g);
            hairA = line * reached * hairKept * rim * u.hairO
                * mix(0.5f, 1.0f, smoothstep(0.1f, 1.5f, thickness))
                * mix(1.0f, 0.55f + 0.45f * shimmer, u.pulse);
        }
    }

    float a = 1.0f - (1.0f - bandA) * (1.0f - rimA);
    float total = 1.0f - (1.0f - a) * (1.0f - hairA);
    if (total <= 0.0005f) {
        return float4((col + waveDither(fragPx) / 255.0f) * own, own);
    }

    float flow = 0.62f + (ring ? turn / (2.0f * kWavePi) : along * 0.2f) + time * 0.13f + d * 0.0015f
        + (ring ? 0.0f : 0.05f * sin(w.q.y * 0.009f + time));
    float3 lab = wavePaletteAt(flow, u);
    float aheadExp = abs((d - 30.0f) / 50.0f);
    float behindExp = abs((d + 84.0f) / 72.0f);
    float coreExp = abs((d + 8.0f) / 26.0f);
    lab = mix(lab, u.aheadLab.xyz, 0.5f * exp(-aheadExp * aheadExp));
    lab = mix(lab, u.behindLab.xyz, 0.5f * exp(-behindExp * behindExp));
    lab.yz *= 1.22f;
    lab = mix(lab, float3(0.99f, 0.0f, 0.0f), 0.7f * (1.0f - u.light) * exp(-coreExp * coreExp));

    float3 rimLab = wavePaletteAt(aroundA / (2.0f * kWavePi) + time * (0.12f + 0.25f * u.pulse) + inset * 0.0012f, u);
    rimLab.yz *= 1.1f;
    lab = mix(lab, rimLab, rimA / (rimA + bandA + 1e-4f));
    float3 rgb = oklabToSRGB(lab);
    if (hairA > 0.0f) {
        float3 hairBase = mix(float3(1.0f), float3(0.05f), u.light);
        float3 hair = mix(oklabToSRGB(rimLab), hairBase, u.hairWhite * (0.5f + 0.5f * shimmer));
        rgb = (rgb * a * (1.0f - hairA) + hair * hairA) / total;
    }

    float noise = waveDither(fragPx) * 2.0f / 255.0f;
    float over = glClamp01(total + noise);
    float3 outRGB = col * own * (1.0f - over) + glClamp01(rgb + noise) * over;
    float outA = 1.0f - (1.0f - own) * (1.0f - over);
    return float4(outRGB, outA);
}

// Twinkling particles: white on dark, near-black on light.
struct SweepDotUniforms {
    float2 size;
    float pointSizePx;
    float scalePxPerUnit;
    float ink;
};

struct SweepDotOut {
    float4 position [[position]];
    float pointSize [[point_size]];
    float packedAlphaAndSize;
};

vertex SweepDotOut sweepDotVertex(
    uint vid [[vertex_id]],
    constant packed_float3 *dots [[buffer(0)]],
    constant SweepDotUniforms &u [[buffer(1)]]
) {
    float3 dotData = float3(dots[vid]);
    float2 clip = float2(dotData.x / max(u.size.x, 1.0f) * 2.0f - 1.0f,
                         1.0f - dotData.y / max(u.size.y, 1.0f) * 2.0f);
    SweepDotOut out;
    out.position = float4(clip, 0.0f, 1.0f);
    out.pointSize = u.pointSizePx;
    out.packedAlphaAndSize = dotData.z;
    return out;
}

fragment float4 sweepDotFragment(
    SweepDotOut in [[stage_in]],
    float2 pointCoord [[point_coord]],
    constant SweepDotUniforms &u [[buffer(1)]]
) {
    float a = fract(in.packedAlphaAndSize);
    float size = floor(in.packedAlphaAndSize) / 10.0f;
    float r = length(pointCoord - 0.5f) * u.pointSizePx;
    float edge = size * u.scalePxPerUnit * 0.5f;
    float cov = glClamp01(edge - r + 0.5f);
    float alpha = a * cov;
    float c = alpha * u.ink;
    return float4(c, c, c, alpha);
}
