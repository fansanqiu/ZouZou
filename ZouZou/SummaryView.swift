import SwiftUI

/// 一次运动的小结：在结束或到达时、导航状态清空之前记下。
struct WorkoutSummary: Identifiable, Equatable {
    let id = UUID()
    let activity: Activity
    let targetMinutes: Int
    let elapsedSeconds: TimeInterval
    let travelledMeters: Double
    let coordinates: [Coordinate]
    /// 终点名；绕圈 / 定时往返为 nil。
    let destinationName: String?
    /// 长按「结束」提前结束（没到终点）。
    var endedEarly: Bool = false
    /// 定时往返：路线一格写「定时往返」，点评按时到家文案（v25 §5）。
    var isTimedTrip: Bool = false
    /// 所选配速（秒/公里）；点评快慢用。骑行也换算成分/公里。
    var targetPaceSecondsPerKilometer: Double = 0
    /// 结束时间：定时往返点评里写到家时刻。
    var endedAt: Date = .now

    var isLoop: Bool { destinationName == nil && !isTimedTrip }

    /// 「跑完了」/「骑完了」/「走完了」；提前结束「这次先到这里」。
    var title: String {
        if endedEarly { return "这次先到这里" }
        return "\(activity.verb)完了"
    }

    /// 「目标 30 分钟，用时 30:42」。
    var subtitle: String {
        "目标 \(targetMinutes) 分钟，用时 \(Formatting.elapsed(elapsedSeconds))"
    }

    /// 平均配速：跑步、骑行都写分:秒/公里。
    var averagePace: String {
        Formatting.averagePace(meters: travelledMeters, seconds: elapsedSeconds, activity: activity)
    }

    /// 即时点评（v25 §5）：只由本次数据算出，不存储不比较历史；一条命中即止。
    var comment: String? {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        let elapsedMinutes = Int((elapsedSeconds / 60).rounded())
        // 提前结束：只陈述长短。
        if endedEarly {
            let short = targetMinutes - elapsedMinutes
            guard short > 0 else { return nil }
            return String(format: "这次 %d 分钟，比目标短了 %d 分钟。", elapsedMinutes, short)
        }
        // 定时往返按时回家：写定时与到家时刻。
        if isTimedTrip {
            return String(format: "定时 %d 分钟，%@ 到家，赶上了。", targetMinutes, formatter.string(from: endedAt))
        }
        // 用时在目标 ±10%（压线）：达成，配速点评在它后面（v25 §5）。
        if elapsedSeconds >= TimeInterval(targetMinutes) * 60 * 0.9,
           elapsedSeconds <= TimeInterval(targetMinutes) * 60 * 1.1 {
            return String(format: "目标 %d 分钟，用时 %@，压线。", targetMinutes, Formatting.elapsed(elapsedSeconds))
        }
        // 配速比较：平均配速换算成分:秒/公里。
        if targetPaceSecondsPerKilometer > 0, travelledMeters >= 10 {
            let perKm = Int((elapsedSeconds / (travelledMeters / 1_000)).rounded())
            let actual = String(format: "%d:%02d", perKm / 60, perKm % 60)
            let target = String(
                format: "%d:%02d",
                Int(targetPaceSecondsPerKilometer) / 60,
                Int(targetPaceSecondsPerKilometer) % 60
            )
            let difference = Int(targetPaceSecondsPerKilometer) - perKm
            if difference > 0 {
                return String(format: "平均配速 %@，比目标 %@ 快了 %d 秒。", actual, target, difference)
            }
            if difference < 0 {
                return String(format: "配速 %@，比目标慢了 %d 秒。", actual, -difference)
            }
        }
        // 绕圈完成：只陈述距离。
        if isLoop {
            return String(format: "绕了一圈回到起点，距离 %@。", Formatting.distance(travelledMeters))
        }
        return nil
    }
}

/// 小结（全屏）：完成标记、标题、路线缩略图、2×2 数据卡（距离 / 用时 / 平均配速 / 路线）。点「完成」回到选点页。
struct SummaryView: View {
    let summary: WorkoutSummary
    let done: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 76, height: 76)
                        .background(Color.accentSoft, in: .circle)
                        .padding(.top, 30)
                        .padding(.bottom, 14)
                        .accessibilityHidden(true)

                    VStack(spacing: 6) {
                        Text(summary.title)
                            .font(.largeTitle.weight(.bold))
                            .multilineTextAlignment(.center)
                        Text(summary.subtitle)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        // 即时点评（v25 §5）：副标题下 10pt，13pt secondary 居中，最多一行。
                        if let comment = summary.comment {
                            Text(comment)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                                .padding(.top, 10)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)

                    RouteThumbnail(coordinates: summary.coordinates, isLoop: summary.isLoop, lineWidth: 4)
                        .padding(15)
                        .frame(height: 150)
                        .frame(maxWidth: .infinity)
                        .background(Color.thumbnailBackground, in: .rect(cornerRadius: 18))
                        .allowsHitTesting(false)
                        .padding(.top, 22)
                        .padding(.bottom, 14)
                        .accessibilityHidden(true)

                    Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                        GridRow {
                            stat("距离", Formatting.kilometers(summary.travelledMeters), unit: "公里")
                            stat("用时", Formatting.elapsed(summary.elapsedSeconds))
                        }
                        GridRow {
                            stat("平均配速", summary.averagePace, unit: "/公里")
                            stat("路线", summary.isTimedTrip ? "定时往返" : (summary.destinationName ?? "绕圈"), isText: true)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)

            Button("完成", action: done)
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityHint("回到选点页")
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
        .background(Color(.systemGroupedBackground))
    }

    /// 标签 13 secondary；数值 26 bold 等宽（路线地名 20）；单位 15 medium secondary。
    private func stat(_ title: String, _ value: String, unit: String? = nil, isText: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: isText ? 20 : 26, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(isText ? 2 : 1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
        .padding(14)
        .background(Color.cardBackground, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

/// 路线小图：只画这条路线的形状——主色线、蓝色起点；不是绕圈时再画主色终点。
struct RouteThumbnail: View {
    let coordinates: [Coordinate]
    let isLoop: Bool
    var lineWidth: CGFloat = 3.5

    var body: some View {
        Canvas { context, size in
            guard coordinates.count > 1 else { return }
            // 起终点圆点直径 7（外圈白边）。
            let dot: CGFloat = 3.5
            let midLatitude = coordinates.map(\.latitude).reduce(0, +) / Double(coordinates.count)
            let xScale = cos(midLatitude * .pi / 180)
            let xs = coordinates.map { $0.longitude * xScale }
            let ys = coordinates.map(\.latitude)
            let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
            let spanX = max(maxX - minX, 1e-9), spanY = max(maxY - minY, 1e-9)
            // 路线外框等比缩放到 80%，四周各留 10%，再居中。
            let scale = min(size.width * 0.8 / spanX, size.height * 0.8 / spanY)
            let offsetX = (size.width - spanX * scale) / 2
            let offsetY = (size.height - spanY * scale) / 2
            let points = zip(xs, ys).map { x, y in
                CGPoint(x: offsetX + (x - minX) * scale, y: offsetY + (maxY - y) * scale)
            }
            var path = Path()
            path.addLines(points)
            context.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            func endpoint(_ point: CGPoint, _ color: Color) {
                let rect = CGRect(x: point.x - dot, y: point.y - dot, width: dot * 2, height: dot * 2)
                context.fill(Path(ellipseIn: rect), with: .color(.white))
                let inner = rect.insetBy(dx: 1.5, dy: 1.5)
                context.fill(Path(ellipseIn: inner), with: .color(color))
            }
            if !isLoop, let last = points.last { endpoint(last, .accentColor) }
            if let first = points.first { endpoint(first, .originBlue) }
        }
    }
}
