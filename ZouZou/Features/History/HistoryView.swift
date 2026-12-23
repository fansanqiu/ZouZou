import MapKit
import SwiftUI
import UIKit

/// 历史：从设置页以 sheet 打开，关闭方式与其他二级页一致。
struct HistorySheet: View {
    var body: some View {
        NavigationStack {
            HistoryView()
                .secondaryPage(.history)
        }
    }
}

/// 历史列表：本周（周一起）与更早两组，新的在前。数据只在这台手机上。
struct HistoryView: View {
    /// nil：还在读文件。
    @State private var records: [HistoryRecord]?
    @Environment(\.appLanguage) private var language
    @Environment(\.locale) private var locale

    /// 公历、本机时区、周一起算；不跟随系统的一周首日设置。
    fileprivate static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        return calendar
    }

    var body: some View {
        Group {
            switch HistoryList.content(records, now: .now, calendar: Self.calendar, language: language, locale: locale) {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(language.historyAndEndCard("history.loading", "正在读取历史"))
            case .empty:
                ContentUnavailableView(
                    language.historyAndEndCard("history.empty", "还没有历史"),
                    systemImage: "figure.walk",
                    description: Text(language.historyAndEndCard("history.empty.description", "满 5 分钟的一次会记在这里"))
                )
            case .list(let sections):
                List {
                    ForEach(sections, id: \.isThisWeek) { section in
                        Section(section.title) {
                            ForEach(section.rows) { row in
                                NavigationLink {
                                    HistoryDetailView(record: row.record)
                                } label: {
                                    HistoryRowView(row: row)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(language.historyAndEndCard("history.title", "历史"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // 500 条带折线可能有几 MB，放到后台读。读不出来当作没有：落到空态，不无限转圈。
            records = await Task.detached(priority: .userInitiated) { (try? HistoryStore().load()) ?? [] }.value
        }
    }
}

/// 一行：左边折线缩略图（自绘，不用地图快照），中间日期时间与「公里 · 分钟」，右边箭头。
/// 点进去是这一趟的历史详情。
private struct HistoryRowView: View {
    let row: HistoryList.Row

    var body: some View {
        HStack(spacing: 12) {
            RouteThumbnail(coordinates: row.record.plannedCoordinates, isLoop: false, lineWidth: 2.5, showsMarkers: false)
                .frame(width: 56, height: 56)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                Text(row.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spokenLabel)
    }
}

// MARK: - 历史详情

/// 一趟的历史详情：上半屏地图画当次的线，下半屏距离、时长与平均速度。
/// 没有底部动作按钮；下拉与右上关闭都走 `secondaryPage` 那一套。
/// 只有规划路线、没有实际轨迹的旧记录照常打开，地图只画那一条。
struct HistoryDetailView: View {
    let record: HistoryRecord

    @Environment(\.appLanguage) private var language
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var lines: [HistoryDetail.DrawnLine] {
        HistoryDetail.lines(travelled: record.travelledCoordinates, planned: record.plannedCoordinates)
    }

    private var endpoints: HistoryDetail.Endpoints {
        HistoryDetail.endpoints(travelled: record.travelledCoordinates, planned: record.plannedCoordinates)
    }

    private var legendRows: [HistoryDetail.LegendRow] {
        HistoryDetail.legend(travelled: record.travelledCoordinates, planned: record.plannedCoordinates, language: language)
    }

    var body: some View {
        VStack(spacing: 0) {
            HistoryMapView(lines: lines, endpoints: endpoints)
                .overlay(alignment: .bottomLeading) { legend }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // 静态图：地图不吃手势，下拉关闭在整块地图上都能用。
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            readings
        }
        .navigationTitle(HistoryList.title(for: record, now: .now, calendar: HistoryView.calendar, language: language, locale: locale))
        .navigationBarTitleDisplayMode(.inline)
        .secondaryPage(.historyDetail)
    }

    /// 图例只说明真的画出来的线：两条线都有两行，只有一条时一行，一条都没有就不出现。
    @ViewBuilder
    private var legend: some View {
        if !legendRows.isEmpty {
            let names = legendRows.map(\.title).formatted(.list(type: .and).locale(language.locale))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(legendRows, id: \.line) { legendRow in
                    HStack(spacing: 8) {
                        LegendSwatch(line: legendRow.line)
                        Text(legendRow.title)
                            .font(.caption)
                    }
                }
            }
            .padding(10)
            .background(.regularMaterial, in: .rect(cornerRadius: 10, style: .continuous))
            .padding(12)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(language.historyAndEndCard("history.legend.accessibility", "图例：\(names)"))
        }
    }

    /// 距离、时长两列，平均速度一行。读数的文案与顺序由 `HistoryDetail.readings` 定。
    private var readings: some View {
        let readings = HistoryDetail.readings(record, language: language, locale: locale)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return VStack(spacing: 12) {
            layout {
                statTile(readings[0])
                statTile(readings[1])
            }
            speedRow(readings[2])
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }

    private func statTile(_ reading: HistoryDetail.Reading) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(reading.title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(reading.value)
                .font(.title2.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.cardBackground(reduceTransparency: reduceTransparency), in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.title)
        .accessibilityValue(reading.value)
    }

    private func speedRow(_ reading: HistoryDetail.Reading) -> some View {
        HStack(spacing: 8) {
            Text(reading.title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(reading.value)
                .font(.headline)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.cardBackground(reduceTransparency: reduceTransparency), in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.title)
        .accessibilityValue(EndCardFormatting.speedSpoken(kilometersPerHour: record.averageKilometersPerHour, language: language, locale: locale))
    }
}

/// 图例里的一小段线：样式与地图上的线一致，读屏不念。
private struct LegendSwatch: View {
    let line: HistoryDetail.Line

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height / 2))
            path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(path, with: .color(HistoryLineStyle.color(line)), style: HistoryLineStyle.strokeStyle(line))
        }
        .frame(width: 22, height: 6)
        .accessibilityHidden(true)
    }
}

/// 两条线各自的画法：实际轨迹是主色实线；规划路线更细、虚线、更低透明度，压在上面，
/// 因此两条重合时仍看得出规划路线落在哪。
private enum HistoryLineStyle {
    static let travelledWidth: CGFloat = 5
    static let plannedWidth: CGFloat = 2
    static let plannedDash: [CGFloat] = [5, 4]
    static let plannedAlpha: CGFloat = 0.6

    static func color(_ line: HistoryDetail.Line) -> Color {
        switch line {
        case .travelled: .accentColor
        case .planned: Color(uiColor: UIColor.label.withAlphaComponent(plannedAlpha))
        }
    }

    static func strokeStyle(_ line: HistoryDetail.Line) -> StrokeStyle {
        switch line {
        case .travelled:
            StrokeStyle(lineWidth: travelledWidth, lineCap: .round, lineJoin: .round)
        case .planned:
            StrokeStyle(lineWidth: plannedWidth, lineCap: .butt, lineJoin: .round, dash: plannedDash)
        }
    }
}

/// 历史详情的地图：只画这一趟的线（顺序由 `HistoryDetail.lines` 定，后画的在上）与起终点标记。
/// 没有线时不画，地图照常出现，不崩。
struct HistoryMapView: View {
    let lines: [HistoryDetail.DrawnLine]
    let endpoints: HistoryDetail.Endpoints

    @Environment(\.appLanguage) private var language

    var body: some View {
        Map(initialPosition: position, interactionModes: []) {
            ForEach(lines, id: \.line) { drawn in
                MapPolyline(coordinates: drawn.coordinates.map(\.clLocationCoordinate))
                    .stroke(HistoryLineStyle.color(drawn.line), style: HistoryLineStyle.strokeStyle(drawn.line))
            }
            if let origin = endpoints.origin {
                Annotation(language.historyAndEndCard("history.origin", "起点"), coordinate: origin.clLocationCoordinate) {
                    EndpointDot(isOrigin: true)
                }
            }
            if let destination = endpoints.destination {
                Annotation(language.historyAndEndCard("history.destination", "终点"), coordinate: destination.clLocationCoordinate) {
                    EndpointDot(isOrigin: false)
                }
            }
        }
    }

    private var position: MapCameraPosition {
        let points = lines.flatMap(\.coordinates) + [endpoints.origin, endpoints.destination].compactMap { $0 }
        guard let rect = HistoryMapView.boundingRect(points) else { return .automatic }
        return .rect(rect)
    }

    /// 所有点的包围盒，四周留出余量，起终点标记不被边缘裁掉。
    private static func boundingRect(_ coordinates: [Coordinate]) -> MKMapRect? {
        guard let first = coordinates.first else { return nil }
        let rect = coordinates.reduce(MKMapRect.null) { result, coordinate in
            result.union(MKMapRect(origin: MKMapPoint(coordinate.clLocationCoordinate), size: MKMapSize(width: 1, height: 1)))
        }
        // 极短的路线（或只有一个点）至少给方圆 100 米。
        let minimum = 100 / MKMetersPerMapPointAtLatitude(first.latitude)
        let padX = max(rect.width * 0.12, minimum)
        let padY = max(rect.height * 0.12, minimum)
        return rect.insetBy(dx: -padX, dy: -padY)
    }
}

/// 起终点标记：18pt 圆点、白边 3，起点蓝、终点绿；与选点页地图上的两个点一致。
private struct EndpointDot: View {
    let isOrigin: Bool

    var body: some View {
        Circle()
            .fill(isOrigin ? Color.originBlue : Color.accentColor)
            .overlay(Circle().stroke(.white, lineWidth: 3))
            .frame(width: 18, height: 18)
    }
}
