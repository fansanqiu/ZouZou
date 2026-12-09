import Foundation
import ImageIO
import Observation
import UIKit

/// 名字和头像：只存在这台手机上，不联网、不上传。
///
/// 存储约定（别的分支的读取端按这个约定读，改动前先对齐）：
/// - 名字：`UserDefaults` 键 `profile.name`，字符串，最多 10 个字；没填就没有这个键。
/// - 头像：Application Support/Profile/ 里的一张方形原图（JPEG，长边不超过 512），
///   文件名记在 `UserDefaults` 键 `profile.avatarFile`。存的是方形图，圆形只在显示时裁。
@MainActor
@Observable
final class ProfileStore {
    /// 与其他分支共用的两个键。有单元测试锁死这两个字符串。
    nonisolated static let nameKey = "profile.name"
    nonisolated static let avatarFileKey = "profile.avatarFile"
    /// 头像存放的子目录名（在 Application Support 下）。
    nonisolated static let directoryName = "Profile"
    /// 名字最多 10 个字。
    nonisolated static let nameLimit = 10
    /// 头像方图的边长上限（像素）。
    nonisolated static let avatarEdge = 512

    /// 已保存的名字；没填为 nil。
    private(set) var name: String?
    /// 已保存的头像文件名；没选为 nil。
    private(set) var avatarFile: String?
    /// 读到的头像；没选，或文件名对不上任何文件时为 nil。
    private(set) var avatar: UIImage?

    private let defaults: UserDefaults
    private let directory: URL

    init(defaults: UserDefaults = .standard, directory: URL = ProfileStore.defaultDirectory()) {
        self.defaults = defaults
        self.directory = directory
        reload()
    }

    /// Application Support/Profile/。
    nonisolated static func defaultDirectory() -> URL {
        let base = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(directoryName, isDirectory: true)
    }

    // MARK: - 名字

    /// 去掉首尾空白，最多 10 个字；空就是 nil。
    nonisolated static func normalizedName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let capped = String(trimmed.prefix(nameLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
        return capped.isEmpty ? nil : capped
    }

    /// 写入名字；清空等于不填，直接删掉这个键。
    func setName(_ raw: String?) {
        let value = Self.normalizedName(raw)
        if let value {
            defaults.set(value, forKey: Self.nameKey)
        } else {
            defaults.removeObject(forKey: Self.nameKey)
        }
        name = value
    }

    // MARK: - 头像

    enum AvatarError: Error {
        case unreadableImage
        case writeFailed
    }

    /// 保存选好的照片：居中裁成方形，长边压到 512，存成 JPEG；成功后换掉旧文件。
    /// 失败时旧头像原样保留。解码在主线程做，只给测试和小图用；界面走 `setAvatar(squareJPEG:)`。
    func setAvatar(from data: Data) throws {
        guard let jpeg = Self.squareAvatarJPEG(from: data) else { throw AvatarError.unreadableImage }
        try setAvatar(squareJPEG: jpeg)
    }

    /// 保存已经处理好的方形 JPEG（`squareAvatarJPEG(from:)` 的结果），成功后换掉旧文件。
    func setAvatar(squareJPEG jpeg: Data) throws {
        let fileName = "avatar-\(UUID().uuidString).jpg"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try jpeg.write(to: directory.appendingPathComponent(fileName), options: .atomic)
        } catch {
            throw AvatarError.writeFailed
        }
        let previous = defaults.string(forKey: Self.avatarFileKey)
        defaults.set(fileName, forKey: Self.avatarFileKey)
        if let previous, previous != fileName { removeFile(named: previous) }
        reload()
    }

    /// 不用头像：删文件，清掉路径。
    func removeAvatar() {
        if let current = defaults.string(forKey: Self.avatarFileKey) { removeFile(named: current) }
        defaults.removeObject(forKey: Self.avatarFileKey)
        reload()
    }

    /// 头像文件的位置；文件名带路径（想跳出目录）时不认。
    func avatarURL(fileName: String) -> URL? {
        guard !fileName.isEmpty, fileName == (fileName as NSString).lastPathComponent,
              fileName != ".", fileName != ".." else { return nil }
        return directory.appendingPathComponent(fileName)
    }

    /// 从本机重新读一遍。
    func reload() {
        name = Self.normalizedName(defaults.string(forKey: Self.nameKey))
        avatarFile = defaults.string(forKey: Self.avatarFileKey)
        avatar = avatarFile
            .flatMap { avatarURL(fileName: $0) }
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { UIImage(data: $0) }
    }

    private func removeFile(named fileName: String) {
        guard let url = avatarURL(fileName: fileName) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - 方图

    /// 居中裁成方形，边长为照片短边（不超过 512），输出 JPEG。读不出图返回 nil。
    /// 用 ImageIO 直接缩略解码，大照片不会整张解到内存里；缩略时已按拍摄方向转正。
    nonisolated static func squareAvatarJPEG(from data: Data, edge: Int = avatarEdge) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        let shortSide = min(width, height)
        let longSide = max(width, height)
        // 方图边长取 min(512, 原图短边)：不放大，也不超过 512。
        // 缩略时按长短边比例把短边送到这个边长，再居中裁掉长边多出来的部分。
        let target = min(edge, shortSide)
        let maxPixel = min(4096, max(target, Int((Double(longSide) * Double(target) / Double(shortSide)).rounded(.up))))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let side = min(thumbnail.width, thumbnail.height)
        let crop = CGRect(
            x: (thumbnail.width - side) / 2,
            y: (thumbnail.height - side) / 2,
            width: side,
            height: side
        )
        guard let square = thumbnail.cropping(to: crop) else { return nil }
        return UIImage(cgImage: square).jpegData(compressionQuality: 0.85)
    }
}

/// 名字和头像编辑页的草稿（用户中心 v2 §5.2）。
/// 打字、选图、不用头像都只改草稿；`commit(to:)` 才写盘。草稿和已存值一样就不算未保存修改。
@MainActor
@Observable
final class ProfileDraft {
    enum AvatarChange: Equatable {
        /// 头像不动。
        case keep
        /// 换成 `pendingJPEG`。
        case replace
        /// 已存的头像要删掉。
        case remove
    }

    /// 输入框里的名字（最多 10 个字由编辑页截断）。
    var name: String
    private(set) var avatarChange: AvatarChange = .keep
    /// 选好、还没写盘的方形 JPEG。
    private(set) var pendingJPEG: Data?
    /// 头像换了几次，用来让头像淡入。
    private(set) var avatarRevision = 0

    private let savedName: String?
    private let savedAvatar: UIImage?
    private let savedAvatarFile: String?
    private var pendingImage: UIImage?

    init(store: ProfileStore) {
        savedName = store.name
        savedAvatar = store.avatar
        savedAvatarFile = store.avatarFile
        name = store.name ?? ""
    }

    /// 页面上现在该显示的头像。
    var avatar: UIImage? {
        switch avatarChange {
        case .keep: savedAvatar
        case .replace: pendingImage
        case .remove: nil
        }
    }

    /// 头像淡入的触发值：草稿改过头像就用草稿的版本号，否则用已存文件名。
    var avatarVersion: String? {
        avatarChange == .keep ? savedAvatarFile : "draft-\(avatarRevision)"
    }

    /// 名字或头像和已存的不一样。名字只差首尾空白不算。
    var isDirty: Bool {
        ProfileStore.normalizedName(name) != savedName || avatarChange != .keep
    }

    /// 下拉或点左上关闭时怎么办：脏就先问，不脏直接关（v2 §5.3）。两条退出路径共用这一个判断。
    enum CloseDecision: Equatable {
        case close
        case confirmDiscard
    }

    var closeDecision: CloseDecision { Self.closeDecision(isDirty: isDirty) }

    nonisolated static func closeDecision(isDirty: Bool) -> CloseDecision {
        isDirty ? .confirmDiscard : .close
    }

    /// 选了新头像（已处理成方形 JPEG）。读不出图返回 false，草稿不变。
    @discardableResult
    func replaceAvatar(squareJPEG jpeg: Data) -> Bool {
        guard let image = UIImage(data: jpeg) else { return false }
        pendingJPEG = jpeg
        pendingImage = image
        avatarChange = .replace
        avatarRevision += 1
        return true
    }

    /// 点「不用头像」。已存的没有头像时，等于撤销刚选的那张，回到不动。
    func removeAvatar() {
        pendingJPEG = nil
        pendingImage = nil
        avatarChange = savedAvatar == nil ? .keep : .remove
        avatarRevision += 1
    }

    /// 写盘：先头像后名字，头像写失败就抛出，名字也不写，草稿原样保留。
    func commit(to store: ProfileStore) throws {
        switch avatarChange {
        case .keep: break
        case .replace:
            if let pendingJPEG { try store.setAvatar(squareJPEG: pendingJPEG) }
        case .remove:
            store.removeAvatar()
        }
        store.setName(String(name.prefix(ProfileStore.nameLimit)))
    }
}
