import CoreGraphics
import Foundation
import simd

/// 1:1 Swift port of `glass-wave-model.ts` + `glass-sweep.ts` (`BLUE` center wave configuration).
enum LiquidGlassWaveModel {
    static let coverZone: Double = 60.0
    static let nearBlurPt: Double = 7.0
    static let phoneReferenceArea: Double = 393.0 * 852.0
    static let lumpCount = 7

    /// Exact `BLUE` palette from `glass-action-button-basic.tsx`:
    /// `['#0b3fb8', '#0a6cff', '#5aa9ff', '#d6e9ff']` (deep, vivid, light, pale).
    struct Palette: Equatable, Sendable {
        let colors: [SIMD3<Double>] // 0..255 sRGB
        let ahead: SIMD3<Double>
        let behind: SIMD3<Double>

        static let actionButtonBlue: Palette = {
            let deep = SIMD3<Double>(0x0B, 0x3F, 0xB8)  // #0b3fb8
            let vivid = SIMD3<Double>(0x0A, 0x6C, 0xFF) // #0a6cff
            let light = SIMD3<Double>(0x5A, 0xA9, 0xFF) // #5aa9ff
            let pale = SIMD3<Double>(0xD6, 0xE9, 0xFF)  // #d6e9ff
            func blend(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ t: Double) -> SIMD3<Double> {
                a + (b - a) * t
            }
            // Verbatim `paletteOf(colors)` from glass-sweep.ts:
            return Palette(
                colors: [
                    vivid,
                    light,
                    deep,
                    pale,
                    vivid,
                    blend(light, pale, 0.5),
                    blend(vivid, deep, 0.5),
                ],
                ahead: pale,
                behind: deep
            )
        }()
    }

    struct Style: Equatable, Sendable {
        var anticipation: Double = 0.0   // AT_ONCE
        var travel: Double = 3.43
        var launchGap: Double = 0.0
        var linger: Double = -0.35
        var rimFade: Double = 2.51
        var returnSpeed: Double = 1.45

        var pull: Double = 0.0           // AT_ONCE
        var inhale: Double = 0.0         // AT_ONCE
        var gatherGlow: Double = 0.0     // AT_ONCE
        var gatherDots: Double = 0.0     // AT_ONCE

        var amplitude: Double = 20.4
        var lensWidth: Double = 90.0
        var aberration: Double = 0.0
        var swell: Double = 13.2

        var blur: Double = 10.8
        var blurAhead: Double = 54.0
        var blurBehind: Double = 144.0

        var lead: Double = 78.0
        var tail: Double = 180.0
        var strength: Double = 0.6

        var rimWidth: Double = 14.0
        var rimUnevenness: Double = 1.0
        var rimStrength: Double = 0.6
        var rimSoftness: Double = 205.8
        var cornerRadius: Double = 0.0
        var rimPulse: Double = 0.6
        var hairlineWidth: Double = 1.5
        var hairlineOpacity: Double = 0.9
        var hairlineWhite: Double = 0.95
        var hairlineLinger: Double = 0.96
        var hairlineFade: Double = 3.0

        var orientation: Double = 0.5

        var particleCount: Int = 89
        var particleSize: Double = 1.8
        var particleReach: Double = 90.0
        var particleFlight: Double = 18.0
        var particleGap: Double = 11.0
        var particleLife: Double = 3.93
        var particleSpread: Double = 0.64

        var palette: Palette = .actionButtonBlue

        /// Total duration in seconds (`duration(s)` in glass-wave-model.ts).
        var duration: Double {
            anticipation + max(
                travel * 0.6,
                linger + rimFade,
                linger + hairlineLinger + hairlineFade,
                particleLife
            )
        }

        static func scaleFactor(for viewportSize: CGSize) -> Double {
            let area = max(1.0, Double(viewportSize.width * viewportSize.height))
            return min(2.2, max(0.6, sqrt(area / phoneReferenceArea)))
        }

        static func centerBlue(viewportSize: CGSize, screenCornerRadiusPt: Double = 0) -> (style: Style, scaleK: Double) {
            let k = scaleFactor(for: viewportSize)
            var style = Style()
            style.cornerRadius = screenCornerRadiusPt / k
            style.hairlineWidth /= sqrt(k)
            style.particleSize /= sqrt(k)
            return (style, k)
        }
    }

    struct Front: Equatable, Sendable {
        var ox: Double = 0
        var oy: Double = 0
        var tilt: Double = 0
        var spine: Double = 0
        var radius: Double = 0
        var moved: Double = 0
        var squash: Double = 1
        var time: Double = 0
        var energy: Double = 0
        var swell: Double = 0
        var width: Double = 0
        var height: Double = 0
        var gravity: Double = 0
        var glow: Double = 0
        var clearRadius: Double = 0
        var hairClearRadius: Double = 0
        var rim: Double = 0
        var sparkle: Double = 0
        var flying: Double = 0
        var launched = false
        var hasCleared = false
        var ring = true
        var hold: Double = 0
    }

    struct Particle: Equatable, Sendable {
        let index: Int
        let column: Double
        let heading: Double
        let pace: Double
        let drift: Double
        let sway: Double
        let swayRate: Double
        let twinkleRate: Double
        let phase: Double
        let life: Double
        let size: Double
        let brightness: Double
        let hop: Double
        let hopOffset: Double
    }

    struct Spot: Equatable, Sendable {
        var x: Double
        var y: Double
        var a: Double
    }

    static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let denom = b - a
        guard abs(denom) > 1e-9 else { return x >= b ? 1 : 0 }
        let t = min(1.0, max(0.0, (x - a) / denom))
        return t * t * (3.0 - 2.0 * t)
    }

    static func frontEase(_ x: Double) -> Double {
        LiquidGlassLetterMotion.cubicBezier(0.22, 1.0, 0.36, 1.0, at: x)
    }

    static func rimEase(_ x: Double) -> Double {
        LiquidGlassLetterMotion.cubicBezier(0.42, 0.0, 0.58, 1.0, at: x)
    }

    /// Computes `WaveFront` for a center ring wave at normalized `progress` in `[0, 1]`.
    /// When `holdSourceClear` is `false` (clear glass / native buttons with no separate opaque overlay button),
    /// `f.hold` is `0` so the blue wave ring and refraction cross the button cleanly without leaving a hole.
    static func waveFront(
        progress: Double,
        source: CGRect,
        width: Double,
        height: Double,
        style: Style,
        holdSourceClear: Bool = true
    ) -> Front {
        let dur = style.duration
        let t = min(1.0, max(0.0, progress)) * dur
        let sinceLaunch = t - style.anticipation
        let gathered = smooth(0, max(style.anticipation, 0.001), t)
        let x = min(1.0, max(0.0, sinceLaunch / max(style.travel, 0.001)))
        let moved = frontEase(x)

        let midX = Double(source.midX)
        let midY = Double(source.midY)
        let startRadius = Double(min(source.width, source.height)) * 0.5

        var reach = 0.0
        for i in 0..<4 {
            let cx = (i & 1) != 0 ? width : 0.0
            let cy = (i & 2) != 0 ? height : 0.0
            reach = max(reach, hypot(cx - midX, cy - midY))
        }

        // Release zone behind wavefront is coverZone + style.swell + 12 + 40; keep contentFlag active
        // until the entire release tail has cleared all four corners so there is zero seam.
        let releaseZone = coverZone + style.swell + 54.0
        let crossed = reach + style.swell + coverZone
        let fullyReleased = reach + style.swell + releaseZone
        let settling = 1.0 - smooth(0.2, 0.55, x)
        let launchRadius = startRadius + max(style.launchGap, 0)
        let overshoot = 100.0
        let radius = sinceLaunch < 0
            ? launchRadius + style.inhale * (1.0 - gathered)
            : launchRadius + (crossed + overshoot - launchRadius) * moved
        let gatheredGlow = min(0.5 * max(style.gatherGlow, 0), 1.0)
        let clearStart = startRadius - style.rimSoftness
        let clearEnd = reach + style.rimSoftness + style.swell

        var f = Front()
        f.ox = midX
        f.oy = midY
        f.tilt = 0
        f.spine = 0
        f.radius = radius
        f.moved = moved
        f.squash = 1.0
        f.time = t
        f.energy = smooth(0, 0.05, x) * settling
        f.swell = style.swell * smooth(0, 0.3, moved)
        f.width = width
        f.height = height
        f.gravity = style.pull * gathered * (1.0 - smooth(0, 0.22, sinceLaunch))
        f.glow = sinceLaunch < 0
            ? gatheredGlow * gathered
            : (gatheredGlow + (1.0 - gatheredGlow) * smooth(0, 0.07, x)) * settling
        f.clearRadius = clearStart + (clearEnd - clearStart) * rimEase((sinceLaunch - style.linger) / max(style.rimFade, 0.01))
        f.hairClearRadius = clearStart + (clearEnd - clearStart) * rimEase((sinceLaunch - style.linger - style.hairlineLinger) / max(style.hairlineFade, 0.01))
        f.rim = style.rimStrength * smooth(0, 0.1, x) * (1.0 - smooth(0.9, 1.0, t / max(dur, 0.001)))
        f.sparkle = smooth(0, max(style.anticipation, 0.001) * 0.35, t)
        f.flying = max(sinceLaunch, 0)
        f.launched = sinceLaunch > 0
        f.hasCleared = radius > fullyReleased
        f.ring = true
        f.hold = holdSourceClear ? startRadius : 0.0
        return f
    }

    static func rimLumps(time: Double, width: Double, height: Double, cornerRadius: Double, pulse: Double) -> [SIMD4<Float>] {
        func lumpHash(_ i: Int, _ a: Double, _ b: Double) -> Double {
            let v = sin(Double(i) * a + b) * 43758.5453
            return v - floor(v)
        }
        let ex = max(width * 0.5 - cornerRadius, 0)
        let ey = max(height * 0.5 - cornerRadius, 0)
        let perimeter = 4.0 * (ex + ey + 0.5 * .pi * cornerRadius)
        var out: [SIMD4<Float>] = []
        out.reserveCapacity(lumpCount)
        for i in 0..<lumpCount {
            let a = lumpHash(i, 12.9898, 1.3)
            let b = lumpHash(i, 78.233, 4.1)
            let c = lumpHash(i, 39.425, 2.7)
            let centre = (perimeter * (Double(i) + 0.35 * a)) / Double(lumpCount)
                + time * (-22.0 + 44.0 * b) * (1.0 + 2.0 * pulse)
            let length = (perimeter / Double(lumpCount)) * (0.2 + 0.25 * c)
            let breath = (0.25 + 0.3 * pulse) * sin(time * (1.1 + 1.2 * a) * (1.0 + pulse) + Double(i) * 2.4)
            let depth = (0.2 + 2.6 * b) * (1.0 + breath)
            out.append(SIMD4(Float(centre), Float(length), Float(depth), 0))
        }
        return out
    }

    static func makeParticles(style: Style) -> [Particle] {
        var out: [Particle] = []
        out.reserveCapacity(style.particleCount)
        for k in 0..<style.particleCount {
            let i = Double(k + 1)
            func scatter(_ step: Double) -> Double {
                let raw = i * step
                return raw - floor(raw)
            }
            let small = scatter(0.5497004779)
            out.append(Particle(
                index: k + 1,
                column: (scatter(0.7548776662) * 2.0 - 1.0) * 0.92,
                heading: scatter(0.7548776662) * 2.0 * .pi,
                pace: 0.35 + 0.72 * sqrt(scatter(0.8191725134)),
                drift: 15.0 + 50.0 * scatter(0.6710436067),
                sway: 3.0 + 11.0 * scatter(0.4142135624),
                swayRate: 2.5 + 3.5 * scatter(0.7320508076),
                twinkleRate: 8.0 + 12.0 * scatter(0.2360679775),
                phase: scatter(0.6180339887) * 2.0 * .pi,
                life: style.particleLife * (0.4 + 0.6 * scatter(0.6457513111)),
                size: style.particleSize * (0.55 + 0.45 * small * small),
                brightness: 0.3 + 0.7 * scatter(0.6055512755),
                hop: 0.16 + 0.14 * scatter(0.1231056256),
                hopOffset: scatter(0.472135955)
            ))
        }
        return out
    }

    static func particleAt(_ p: Particle, front: Front, source: CGRect, style: Style) -> Spot {
        let twinkle = 0.5 + 0.5 * sin(front.time * p.twinkleRate + p.phase)
        let glint = p.brightness * (0.7 + 0.3 * twinkle)
        let spread = min(1.0, max(0.0, style.particleSpread))
        if !front.launched {
            return Spot(x: front.ox, y: front.oy, a: 0)
        }
        let burning = 1.0 - smooth(p.life * 0.55, p.life, front.flying)
        let a = burning * glint
        let swaying = p.sway * sin(p.swayRate * front.flying + p.phase) * min(front.flying / 0.25, 1.0)
        let edge = Double(min(source.width, source.height)) * 0.5
        let d = edge + ((front.radius - edge) * p.pace + p.drift * front.flying) * spread
        let dx = cos(p.heading)
        let dy = sin(p.heading)
        return Spot(
            x: front.ox + dx * d - dy * swaying,
            y: front.oy + dy * d + dx * swaying,
            a: a
        )
    }

    static func oklab(srgb255 c: SIMD3<Double>) -> SIMD4<Float> {
        func lin(_ v: Double) -> Double {
            let x = min(1.0, max(0.0, v / 255.0))
            return x <= 0.04045 ? (x / 12.92) : pow((x + 0.055) / 1.055, 2.4)
        }
        let r = lin(c.x)
        let g = lin(c.y)
        let b = lin(c.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD4(
            Float(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s),
            Float(1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s),
            Float(0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s),
            0
        )
    }
}
