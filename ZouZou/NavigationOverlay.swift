import SwiftUI

/// 导航浮层顶部的卡片：跑步或骑行时一眼可读，先看距离，再看转向。
struct NavigationCard: View {
    let navigation: NavigationController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(navigationTitle, systemImage: navigationSymbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .contentTransition(.symbolEffect(.replace))
                Spacer()
                if navigation.state == .rerouting {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在重算路线")
                }
            }

            if navigation.state == .guidingBack, let distance = navigation.distanceFromRoute {
                Text(Formatting.distance(distance))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: distance))
                    .accessibilityLabel("距离路线 \(Formatting.distance(distance))")
            } else if let distance = navigation.distanceToNextStep, navigation.state != .arrived {
                Text(Formatting.distance(distance))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: distance))
                    .accessibilityLabel("下一步 \(Formatting.distance(distance))")
            }

            Text(navigation.state == .guidingBack ? "请返回原路线" : navigation.currentInstruction)
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(.horizontal)
        .padding(.top, 8)
        .animation(motion, value: navigation.distanceToNextStep)
        .animation(motion, value: navigation.distanceFromRoute)
        .animation(motion, value: navigation.currentInstruction)
        .accessibilityElement(children: .combine)
    }

    private var navigationTitle: String {
        switch navigation.state {
        case .idle: "导航"
        case .navigating: "导航中"
        case .guidingBack: "引导返回"
        case .rerouting: "正在重算"
        case .arrived: "已到达"
        }
    }

    private var navigationSymbol: String {
        switch navigation.state {
        case .idle, .navigating: "location.north.fill"
        case .guidingBack: "arrow.uturn.backward"
        case .rerouting: "arrow.triangle.branch"
        case .arrived: "flag.checkered"
        }
    }
}

/// 导航浮层底部的控件：剩余距离、已运动时长、回到当前位置和停止。
struct NavigationControls: View {
    let navigation: NavigationController
    @Binding var isFollowingUser: Bool
    @Binding var recenterRequest: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: Animation { .standard(reduceMotion: reduceMotion) }

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("剩余")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(Formatting.distance(navigation.distanceRemaining))
                        .font(.headline)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: navigation.distanceRemaining))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .accessibilityElement(children: .combine)
                .animation(motion, value: navigation.distanceRemaining)

                TimelineView(.periodic(from: navigation.startedAt ?? .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: 0) {
                        Text("已运动")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(Formatting.elapsed(navigation.elapsedTime(at: context.date)))
                            .font(.headline)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .accessibilityElement(children: .combine)

                Spacer(minLength: 0)

                if !isFollowingUser {
                    Button {
                        isFollowingUser = true
                        recenterRequest += 1
                    } label: {
                        Image(systemName: "location.fill")
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("回到当前位置")
                    .transition(.scale.combined(with: .opacity))
                }

                ViewThatFits(in: .horizontal) {
                    navigationActions
                    navigationActions.labelStyle(.iconOnly)
                }
            }
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.bottom, 8)
        .animation(motion, value: isFollowingUser)
        .animation(motion, value: navigation.state)
    }

    private var navigationActions: some View {
        HStack(spacing: 12) {
            Button(navigation.state == .arrived ? "完成" : "停止", systemImage: "xmark", role: .destructive) {
                navigation.stop()
            }
            .buttonStyle(.glassProminent)
            .tint(.red)
        }
    }
}
