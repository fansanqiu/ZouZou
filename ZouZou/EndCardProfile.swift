import Foundation
import SwiftUI
import UIKit

/// 结束卡片上「填了才显示」的名字和头像。
///
/// 只读，不写：R6 负责录入界面，把名字写进 `UserDefaults` 的 `profile.name`，
/// 把裁好的方图存进 Application Support/Profile/，再把文件名写进 `profile.avatarFile`。
/// 全部在设备本地，不上传。
struct EndCardProfile: Equatable {
    var name: String?
    var avatar: UIImage?

    init(name: String? = nil, avatar: UIImage? = nil) {
        self.name = name
        self.avatar = avatar
    }

    /// 整块是否出现：名字、头像都没有就整块不画，也不留空。
    var showsNameRow: Bool { name != nil || avatar != nil }

    /// 读屏：名字念名字本身，头像念「头像」，没头像不念；整行一个元素。
    var nameRowAccessibilityLabel: String {
        [name, avatar == nil ? nil : "头像"].compactMap { $0 }.joined(separator: "，")
    }

    // MARK: - 读取

    /// 当前设置：读本机存的名字和头像。测试传自己的 `defaults` 和目录。
    static var current: EndCardProfile { load() }

    static func load(
        defaults: UserDefaults = .standard,
        profileDirectory: URL? = nil
    ) -> EndCardProfile {
        EndCardProfile(
            name: storedName(defaults: defaults),
            avatar: avatarImage(defaults: defaults, profileDirectory: profileDirectory)
        )
    }

    /// 名字最多十个字，两侧空白去掉；只有空白等于没填。
    static let nameLimit = 10

    static func normalize(name raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(nameLimit))
    }

    static func storedName(defaults: UserDefaults) -> String? {
        normalize(name: defaults.string(forKey: Keys.name))
    }

    /// 头像文件名只是个名字，不是路径：容器在每次安装后都会变，
    /// 拼成绝对路径下次就找不到。只认最后一段，防住 `../`。
    static func avatarFileName(defaults: UserDefaults) -> String? {
        guard let raw = defaults.string(forKey: Keys.avatarFile) else { return nil }
        let name = (raw as NSString).lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != ".." else { return nil }
        return name
    }

    static func avatarImage(defaults: UserDefaults, profileDirectory: URL? = nil) -> UIImage? {
        guard let name = avatarFileName(defaults: defaults) else { return nil }
        let directory = profileDirectory ?? defaultProfileDirectory
        let url = directory.appendingPathComponent(name, isDirectory: false)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return UIImage(contentsOfFile: url.path(percentEncoded: false))
    }

    static var defaultProfileDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Profile", isDirectory: true)
    }

    enum Keys {
        static let name = "profile.name"
        static let avatarFile = "profile.avatarFile"
    }
}

/// 把子视图的宽度限制在 `maxWidth` 以内，但不撑满：短名字就是它自己的宽度，长名字在上限处被截断。
/// `.frame(maxWidth:)` 会把框撑到上限，头像和名字之间就会空出一大段。
struct CappedWidthLayout: Layout {
    var maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        return subview.sizeThatFits(ProposedViewSize(width: capped(proposal.width), height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }

    private func capped(_ width: CGFloat?) -> CGFloat {
        min(width ?? maxWidth, maxWidth)
    }
}
