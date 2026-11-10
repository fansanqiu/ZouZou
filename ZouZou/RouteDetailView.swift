import SwiftUI

/// 路线详情页：顶部是终点名称、预计耗时和距离，下面按顺序列出转向步骤，底部"出发"与路线卡片规则一致。
struct RouteDetailView: View {
    let route: RouteCandidate
    let destinationName: String
    /// 不能出发的原因；为 nil 时可以出发。与路线卡片使用同一判定。
    let departureBlockedReason: String?
    let depart: () -> Void

    private var steps: [(step: NavigationStep, distance: Double)] {
        Array(zip(route.navigationSteps ?? [], NavigationGeometry.stepDistances(on: route)))
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(destinationName)
                        .font(.title2.weight(.bold))
                    Text("\(Formatting.duration(route.durationSeconds)) · \(Formatting.distance(route.distanceMeters))")
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }

            Section("路线步骤") {
                if steps.isEmpty {
                    Text("这条路线没有转向步骤")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(steps.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.step.instruction)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        // 到达步骤之后没有路程，不显示距离。
                        if item.distance > 0 {
                            Text(Formatting.distance(item.distance))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .navigationTitle("路线详情")
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if let departureBlockedReason {
                    Text(departureBlockedReason)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                Button(action: depart) {
                    Text("出发").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.green)
                .disabled(departureBlockedReason != nil)
                .accessibilityHint(departureBlockedReason ?? "开始语音导航")
            }
            .padding()
        }
    }
}
