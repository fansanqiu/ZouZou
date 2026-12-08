import SwiftUI

/// 历史：从用户中心以 sheet 打开，关闭方式与其他二级页一致。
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

    /// 公历、本机时区、周一起算；不跟随系统的一周首日设置。
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        return calendar
    }

    var body: some View {
        Group {
            if let records {
                let sections = HistoryList.sections(records, now: .now, calendar: Self.calendar)
                if sections.isEmpty {
                    ContentUnavailableView(
                        "还没有历史",
                        systemImage: "figure.walk",
                        description: Text("满 5 分钟的一次会记在这里")
                    )
                } else {
                    List {
                        ForEach(sections, id: \.title) { section in
                            Section(section.title) {
                                ForEach(section.rows) { HistoryRowView(row: $0) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("历史")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // 500 条带折线可能有几 MB，放到后台读。
            records = await Task.detached(priority: .userInitiated) { HistoryStore().all() }.value
        }
    }
}

/// 一行：左边折线缩略图（自绘，不用地图快照），中间日期时间与「公里 · 分钟」，右边箭头。
/// 详情页在下一张票（#71）接上；在那之前这一行不可点。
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
        // 读屏不念中点：「12月7日 07:05，3.7 公里，32 分钟」。
        .accessibilityLabel("\(row.title)，\(row.subtitle.replacingOccurrences(of: " · ", with: "，"))")
    }
}
