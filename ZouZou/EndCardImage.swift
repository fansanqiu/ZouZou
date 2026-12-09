import SwiftUI
import UIKit

/// 存下来的图里放什么：只有数据，不依赖实时界面。
struct EndCardImageContent: Equatable {
    let title: String
    let subtitle: String
    let distance: String
    let duration: String
    let speed: String
    let dateLine: String
    let coordinates: [Coordinate]
    var isLoop = true
    /// 名字和头像：填了才画。默认读本机设置，测试传自己的。
    var profile: EndCardProfile = .current
}

/// 把结束卡片渲染成 1080×1350（360×450 pt，3 倍）白底图。
@MainActor
enum EndCardImage {
    static let size = CGSize(width: 360, height: 450)
    static let scale: CGFloat = 3

    static func render(_ content: EndCardImageContent) -> UIImage? {
        let renderer = ImageRenderer(content: card(content))
        renderer.scale = scale
        renderer.proposedSize = ProposedViewSize(size)
        return renderer.uiImage
    }

    /// 一张图：标题、副句、路线小图、三项数据、日期，底部「走走」。
    static func card(_ content: EndCardImageContent) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                Text(content.title)
                    .font(.system(size: 30, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Text(content.subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(ImageColor.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .padding(.top, 44)
            .padding(.horizontal, 30)

            if content.coordinates.count > 1 {
                RouteThumbnail(
                    coordinates: content.coordinates,
                    isLoop: content.isLoop,
                    lineWidth: 2.5,
                    lineColor: ImageColor.accent
                )
                .padding(.horizontal, 54)
                .padding(.vertical, 22)
                .frame(maxHeight: 140)
                .accessibilityHidden(true)
            } else {
                Spacer(minLength: 20)
            }

            HStack(alignment: .top, spacing: 8) {
                stat(EndCardCopy.distanceLabel, content.distance)
                stat(EndCardCopy.durationLabel, content.duration)
                stat(EndCardCopy.speedLabel, content.speed)
            }
            .padding(.horizontal, 30)

            Text(content.dateLine)
                .font(.system(size: 12))
                .foregroundStyle(ImageColor.secondary)
                .lineLimit(1)
                .padding(.top, 14)

            nameRow(content.profile)

            Spacer(minLength: 12)

            Text(EndCardCopy.imageFooter)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ImageColor.accent)
                .padding(.top, 8)
                .padding(.bottom, 30)
        }
        .frame(width: size.width, height: size.height)
        .background(ImageColor.background)
        .environment(\.colorScheme, .light)
        .environment(\.dynamicTypeSize, .large)
    }

    /// 头像 20 圆 + 7 + 名字 13 semibold，单行最宽 190；都没填整行不画，不留空。
    @ViewBuilder
    private static func nameRow(_ profile: EndCardProfile) -> some View {
        if profile.showsNameRow {
            HStack(spacing: 7) {
                if let avatar = profile.avatar {
                    Image(uiImage: avatar)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 20, height: 20)
                        .clipShape(Circle())
                }
                if let name = profile.name {
                    CappedWidthLayout(maxWidth: 190) {
                        Text(name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ImageColor.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    private static func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(ImageColor.secondary)
            Text(value)
                .font(.system(size: 17, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
    }

    /// 图片固定用浅色：不跟随系统外观，存进相册的图始终是白底。
    enum ImageColor {
        static let background = Color.white
        static let accent = Color(red: 0 / 255, green: 122 / 255, blue: 255 / 255)
        /// #6C6C72
        static let secondary = Color(red: 108 / 255, green: 108 / 255, blue: 114 / 255)
        /// #111111
        static let primary = Color(red: 17 / 255, green: 17 / 255, blue: 17 / 255)
    }
}
