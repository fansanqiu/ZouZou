import SwiftUI

/// 一次运动的小结：在结束或到达时、导航状态清空之前记下。
struct WorkoutSummary: Identifiable, Equatable {
    let id = UUID()
    let activity: Activity
    let targetMinutes: Int
    let elapsedSeconds: TimeInterval
    let travelledMeters: Double
    let coordinates: [Coordinate]
    /// 终点名；绕圈时为 nil。
    let destinationName: String?
    /// 长按「结束」提前结束（没到终点）。
    var endedEarly: Bool = false

    var isLoop: Bool { destinationName == nil }

    /// 「跑完了」/「骑完了」；提前结束「这次先到这里」。
    var title: String {
        if endedEarly { return "这次先到这里" }
        return activity == .running ? "跑完了" : "骑完了"
    }

    /// 「目标 30 分钟，用时 30:42」。
    var subtitle: String {
        "目标 \(targetMinutes) 分钟，用时 \(Formatting.elapsed(elapsedSeconds))"
    }

    /// 平均配速：跑步、骑行都写分:秒/公里。
    var averagePace: String {
        Formatting.averagePace(meters: travelledMeters, seconds: elapsedSeconds, activity: activity)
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
                            stat("路线", summary.destinationName ?? "绕圈", isText: true)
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
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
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
            let dot = lineWidth * 1.5
            let inset = dot + 2
            let midLatitude = coordinates.map(\.latitude).reduce(0, +) / Double(coordinates.count)
            let xScale = cos(midLatitude * .pi / 180)
            let xs = coordinates.map { $0.longitude * xScale }
            let ys = coordinates.map(\.latitude)
            let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
            let spanX = max(maxX - minX, 1e-9), spanY = max(maxY - minY, 1e-9)
            let available = CGSize(width: size.width - inset * 2, height: size.height - inset * 2)
            let scale = min(available.width / spanX, available.height / spanY)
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
                let inner = rect.insetBy(dx: lineWidth * 0.5, dy: lineWidth * 0.5)
                context.fill(Path(ellipseIn: inner), with: .color(color))
            }
            if !isLoop, let last = points.last { endpoint(last, .accentColor) }
            if let first = points.first { endpoint(first, .originBlue) }
        }
    }
}
