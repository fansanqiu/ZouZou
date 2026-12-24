import CoreGraphics
import Foundation
import simd

/// 中心圆环波浪与聚拢模型：参考 DistortionWavesKit 的 `.colorful` 聚拢与波浪质感，保持本应用 1.5s 聚拢 + 3.93s 波浪时序。
enum LiquidGlassWaveModel {
    static let coverZone: Double = 60.0
    static let nearBlurPt: Double = 7.0
    static let phoneReferenceArea: Double = 393.0 * 852.0
    static let lumpCount = 7

    /// DistortionWavesKit 默认 `.colorful` 调色板，以及它在浅色表面上的版本。
    struct Palette: Equatable, Sendable {
        let colors: [SIMD3<Double>] // 0..255 sRGB
        let ahead: SIMD3<Double>
        let behind: SIMD3<Double>

        static let colorful = Palette(
            colors: [
                SIMD3(255, 201, 21), SIMD3(126, 196, 255),
                SIMD3(180, 40, 230), SIMD3(235, 100, 160),
                SIMD3(255, 176, 122), SIMD3(154, 160, 255),
                SIMD3(127, 217, 238),
            ],
            ahead: SIMD3(255, 122, 182),
            behind: SIMD3(90, 190, 255)
        )

        static let lightColorful = Palette(
            colors: [
                SIMD3(255, 186, 0), SIMD3(70, 160, 255),
                SIMD3(180, 40, 230), SIMD3(235, 90, 150),
                SIMD3(255, 140, 80), SIMD3(120, 110, 255),
                SIMD3(40, 190, 220),
            ],
            ahead: SIMD3(235, 90, 150),
            behind: SIMD3(70, 160, 255)
        )
    }

    struct Style: Equatable, Sendable {
        /// 波浪阶段从起波即开始，聚拢由独立的 1.5 秒阶段驱动。
        var anticipation: Double = 0.0
        var travel: Double = 2.28
        var launchGap: Double = 0.0
        var linger: Double = -0.35
        var rimFade: Double = 3.03
        var returnSpeed: Double = 1.45

        /// 聚拢阶段时长，与 `StartTransition.gatherSeconds` 一致。
        var gatherDuration: TimeInterval = StartTransition.gatherSeconds
        var pull: Double = 24.0
        var inhale: Double = 56.0
        var gatherGlow: Double = 0.33
        var gatherDots: Double = 1.0

        var amplitude: Double = 34.0
        var lensWidth: Double = 150.0
        var aberration: Double = 0.78
        var swell: Double = 22.0

        var blur: Double = 18.0
        var blurAhead: Double = 90.0
        var blurBehind: Double = 240.0

        var lead: Double = 130.0
        var tail: Double = 300.0
        var strength: Double = 0.92

        var rimWidth: Double = 14.0
        var rimUnevenness: Double = 1.0
        var rimStrength: Double = 0.82
        var rimSoftness: Double = 343.0
        var cornerRadius: Double = 0.0
        var rimPulse: Double = 0.6
        var hairlineWidth: Double = 1.5
        var hairlineOpacity: Double = 0.9
        var hairlineWhite: Double = 0.95
        var hairlineLinger: Double = 0.47
        var hairlineFade: Double = 3.0

        var orientation: Double = 0.5

        var particleCount: Int = 64
        var particleSize: Double = 1.8
        var particleReach: Double = 150.0
        var particleFlight: Double = 30.0
        var particleGap: Double = 24.0
        var particleLife: Double = 3.93
        var particleSpread: Double = 1.0

        var palette: Palette = .colorful

        /// Total duration in seconds; 保持现有 3.93 秒波浪时长。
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

        /// 浅色表面版本：颜色更淡、模糊更轻，调色板切到浅色版本。
        func light() -> Style {
            var s = self
            s.strength *= 0.6
            s.rimStrength *= 0.6
            s.hairlineOpacity *= 0.6
            s.gatherGlow *= 0.6
            s.blur *= 0.35
            s.blurBehind *= 0.5
            if s.palette == .colorful { s.palette = .lightColorful }
            return s
        }

        static func colorfulCenter(
            viewportSize: CGSize,
            screenCornerRadiusPt: Double = 0,
            isLight: Bool = false
        ) -> (style: Style, scaleK: Double) {
            let k = scaleFactor(for: viewportSize)
            var style = Style()
            style.cornerRadius = screenCornerRadiusPt / k
            style.hairlineWidth /= sqrt(k)
            style.particleSize /= sqrt(k)
            if isLight { style = style.light() }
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

    /// 把按下位置限制在源按钮矩形内；nil 表示回退到按钮中心。
    static func clampedFocus(_ focus: CGPoint?, in source: CGRect) -> CGPoint? {
        guard let focus else { return nil }
        return CGPoint(
            x: min(max(focus.x, source.minX), source.maxX),
            y: min(max(focus.y, source.minY), source.maxY)
        )
    }

    static func frontEase(_ x: Double) -> Double {
        LiquidGlassLetterMotion.cubicBezier(0.22, 1.0, 0.36, 1.0, at: x)
    }

    static func rimEase(_ x: Double) -> Double {
        LiquidGlassLetterMotion.cubicBezier(0.42, 0.0, 0.58, 1.0, at: x)
    }

    /// Computes `WaveFront` for a center ring wave at normalized `progress` in `[0, 1]`.
    /// When `holdSourceClear` is `false` (clear glass / native buttons with no separate opaque overlay button),
    /// `f.hold` is `0` so the colorful wave ring and refraction cross the button cleanly without leaving a hole.
    static func waveFront(
        progress: Double,
        source: CGRect,
        width: Double,
        height: Double,
        style: Style,
        holdSourceClear: Bool = true,
        timeOffset: Double = 0,
        focus: CGPoint? = nil
    ) -> Front {
        let dur = style.duration
        let t = min(1.0, max(0.0, progress)) * dur
        let sinceLaunch = t - style.anticipation
        let gathered = style.anticipation > 0
            ? smooth(0, style.anticipation, t)
            : 1.0
        let x = min(1.0, max(0.0, sinceLaunch / max(style.travel, 0.001)))
        let moved = frontEase(x)

        let origin = focus ?? CGPoint(x: source.midX, y: source.midY)
        let midX = Double(origin.x)
        let midY = Double(origin.y)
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
        f.time = timeOffset + t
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

    /// 聚拢阶段（1.5 秒）：复刻 DistortionWavesKit 的 anticipation —— 内容被拉向起点，
    /// 一圈颜色从 `inhale` 外收拢到源轮廓，汇聚粒子向源跳动。
    static func gatherFront(
        progress: Double,
        source: CGRect,
        width: Double,
        height: Double,
        style: Style,
        holdSourceClear: Bool = false,
        focus: CGPoint? = nil
    ) -> Front {
        let p = min(1.0, max(0.0, progress))
        let t = p * style.gatherDuration
        // progress 来自已按 smoothstep 缓动的聚拢强度，这里不再二次缓动。
        let gathered = p
        let origin = focus ?? CGPoint(x: source.midX, y: source.midY)
        let midX = Double(origin.x)
        let midY = Double(origin.y)
        let startRadius = Double(min(source.width, source.height)) * 0.5
        let launchRadius = startRadius + max(style.launchGap, 0)
        let gatheredGlow = min(0.5 * max(style.gatherGlow, 0), 1.0)

        var f = Front()
        f.ox = midX
        f.oy = midY
        f.tilt = 0
        f.spine = 0
        f.radius = launchRadius + style.inhale * (1.0 - gathered)
        f.moved = 0
        f.squash = 1.0
        f.time = t
        f.energy = 0
        f.swell = 0
        f.width = width
        f.height = height
        f.gravity = style.pull * gathered
        f.glow = gatheredGlow * gathered
        f.clearRadius = startRadius - style.rimSoftness
        f.hairClearRadius = f.clearRadius
        f.rim = 0
        f.sparkle = smooth(0, max(style.gatherDuration, 0.001) * 0.35, t)
        f.flying = 0
        f.launched = false
        f.hasCleared = false
        f.ring = true
        f.hold = holdSourceClear ? startRadius : 0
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
        let edge = Double(min(source.width, source.height)) * 0.5

        if front.launched {
            let burning = 1.0 - smooth(p.life * 0.55, p.life, front.flying)
            let a = burning * glint
            guard a > 0 else { return Spot(x: 0, y: 0, a: 0) }
            let swaying = p.sway * sin(p.swayRate * front.flying + p.phase) * min(front.flying / 0.25, 1.0)
            let d = edge + ((front.radius - edge) * p.pace + p.drift * front.flying) * spread
            let dx = cos(p.heading)
            let dy = sin(p.heading)
            return Spot(
                x: front.ox + dx * d - dy * swaying,
                y: front.oy + dy * d + dx * swaying,
                a: a
            )
        }

        // 聚拢阶段：粒子一跳到源附近，越跳越近，并在起波前淡出。
        guard style.gatherDots > 0 else { return Spot(x: 0, y: 0, a: 0) }
        let hops = front.time / p.hop + p.hopOffset
        let count = hops.rounded(.down)
        let along = hops - count
        let hopping = smooth(0, 0.25, along) * (1.0 - smooth(0.55, 1, along))
        let ending = 1.0 - smooth(style.gatherDuration * 0.75, style.gatherDuration, front.time)
        let a = front.sparkle * hopping * ending * glint * style.gatherDots
        guard a > 0.002 else { return Spot(x: 0, y: 0, a: 0) }
        let index = Double(p.index)
        let angle = particleHash(index, count, 1) * 2.0 * .pi
        let nearest = edge + style.particleGap + style.particleFlight
        let away = nearest + max(style.particleReach - nearest, 0) * particleHash(index, count, 2)
        let distance = away - style.particleFlight * along * along
        return Spot(
            x: front.ox + cos(angle) * distance,
            y: front.oy + sin(angle) * distance,
            a: a
        )
    }

    private static func particleHash(_ i: Double, _ n: Double, _ salt: Double) -> Double {
        let x = sin(i * 12.9898 + n * 78.233 + salt * 37.719) * 43758.5453
        return x - floor(x)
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
