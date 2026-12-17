import SwiftUI
import UIKit

/// 路线小图：画路线的形状——主色线、蓝色起点；不是绕圈时再画主色终点。
/// 传入 `plannedCoordinates` 时画双线：实际轨迹在上层（主色不透明），规划路线在下层（同主色、深浅两档 alpha），
/// 起终点标记跟随实际轨迹。历史列表的小缩略图不传，保持单线。
struct RouteThumbnail: View {
    let coordinates: [Coordinate]
    let isLoop: Bool
    var lineWidth: CGFloat = 3.5
    /// 颜色显式传入：ImageRenderer 里环境主色拿不到，`Color.accentColor` 会画成系统蓝。
    var lineColor: Color = .accentColor
    /// 起终点标记固定 14pt，历史列表里的小缩略图放不下，关掉只画折线。
    var showsMarkers = true
    /// 下层淡线（规划路线）：同主色，深浅两档 alpha；nil 时只画 `coordinates` 单线。
    var plannedCoordinates: [Coordinate]? = nil

    var body: some View {
        Canvas { context, size in
            // 实际与规划两组点共用一套包围盒，两条线叠在同一坐标系里。
            let all = (plannedCoordinates ?? []) + coordinates
            guard all.count > 1 else { return }
            let midLatitude = all.map(\.latitude).reduce(0, +) / Double(all.count)
            let xScale = cos(midLatitude * .pi / 180)
            let xs = all.map { $0.longitude * xScale }
            let ys = all.map(\.latitude)
            let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
            let spanX = max(maxX - minX, 1e-9), spanY = max(maxY - minY, 1e-9)
            // 路线外框等比缩放到 80%，四周各留 10%，再居中。
            let scale = min(size.width * 0.8 / spanX, size.height * 0.8 / spanY)
            let offsetX = (size.width - spanX * scale) / 2
            let offsetY = (size.height - spanY * scale) / 2
            func points(_ coords: [Coordinate]) -> [CGPoint] {
                coords.map { coordinate in
                    let x = coordinate.longitude * xScale
                    let y = coordinate.latitude
                    return CGPoint(x: offsetX + (x - minX) * scale, y: offsetY + (maxY - y) * scale)
                }
            }
            // 下层：规划路线，同主色、深浅两档 alpha，不画标记。
            if let plannedCoordinates, plannedCoordinates.count > 1 {
                var plannedPath = Path()
                plannedPath.addLines(points(plannedCoordinates))
                context.stroke(plannedPath, with: .color(plannedLineColor), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
            // 上层：实际轨迹，主色不透明。
            guard coordinates.count > 1 else { return }
            var path = Path()
            path.addLines(points(coordinates))
            context.stroke(path, with: .color(lineColor), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            guard showsMarkers else { return }
            // 起终点标记：半径 7。起点空心（白底、主色描边 3.5），终点实心（主色、白描边 2.5）。
            // 绕圈时起终点是一点，只画起点样式。
            func marker(_ point: CGPoint, fill: Color, stroke: Color, strokeWidth: CGFloat) {
                let outer = CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14)
                context.fill(Path(ellipseIn: outer), with: .color(fill))
                let ring = outer.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2)
                context.stroke(Path(ellipseIn: ring), with: .color(stroke), style: StrokeStyle(lineWidth: strokeWidth))
            }
            let actualPoints = points(coordinates)
            if !isLoop, let last = actualPoints.last {
                marker(last, fill: lineColor, stroke: .white, strokeWidth: 2.5)
            }
            if let first = actualPoints.first {
                marker(first, fill: .white, stroke: lineColor, strokeWidth: 3.5)
            }
        }
    }

    /// 规划线颜色：同主色，浅色档 alpha 0.35、深色档 0.5（深底提一档免得糊）。
    private var plannedLineColor: Color {
        Color(uiColor: UIColor { traits in
            let alpha: CGFloat = traits.userInterfaceStyle == .dark ? 0.5 : 0.35
            return UIColor(lineColor).withAlphaComponent(alpha)
        })
    }
}
