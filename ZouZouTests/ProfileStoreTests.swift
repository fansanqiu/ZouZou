import Foundation
import Testing
import UIKit
@testable import ZouZou

/// 名字和头像：键名与文件位置是和其他分支（结束卡片读取端）之间的约定，这里锁死。
@MainActor
struct ProfileStoreTests {
    /// 每个测试用自己的 UserDefaults 套件和临时目录，不碰真实数据。
    private func makeStore() throws -> (store: ProfileStore, defaults: UserDefaults, directory: URL) {
        let suite = "profile-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("profile-tests-\(UUID().uuidString)", isDirectory: true)
        return (ProfileStore(defaults: defaults, directory: directory), defaults, directory)
    }

    private func photo(width: Int, height: Int) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return try #require(image.jpegData(compressionQuality: 0.9))
    }

    // MARK: - 约定

    @Test func keyStringsAreThePinnedContractWithTheOtherBranch() {
        #expect(ProfileStore.nameKey == "profile.name")
        #expect(ProfileStore.avatarFileKey == "profile.avatarFile")
        #expect(ProfileStore.directoryName == "Profile")
        #expect(ProfileStore.nameLimit == 10)
        #expect(ProfileStore.avatarEdge == 512)
    }

    @Test func defaultDirectoryIsProfileUnderApplicationSupport() throws {
        let directory = ProfileStore.defaultDirectory()
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false
        )
        #expect(directory.lastPathComponent == "Profile")
        #expect(directory.deletingLastPathComponent().standardizedFileURL == support.standardizedFileURL)
    }

    @Test func nameIsWrittenUnderTheExactKey() throws {
        let (store, defaults, _) = try makeStore()
        store.setName("小跑")
        #expect(defaults.string(forKey: "profile.name") == "小跑")
    }

    // MARK: - 名字

    @Test func nameIsTrimmed() throws {
        let (store, defaults, _) = try makeStore()
        store.setName("  小跑 \n")
        #expect(store.name == "小跑")
        #expect(defaults.string(forKey: "profile.name") == "小跑")
    }

    @Test func emptyOrBlankNameIsNilAndRemovesTheKey() throws {
        let (store, defaults, _) = try makeStore()
        store.setName("小跑")
        store.setName("   ")
        #expect(store.name == nil)
        #expect(defaults.object(forKey: "profile.name") == nil)
        store.setName("小跑")
        store.setName("")
        #expect(store.name == nil)
        #expect(defaults.object(forKey: "profile.name") == nil)
        store.setName(nil)
        #expect(store.name == nil)
    }

    @Test func nameIsCappedAtTenCharacters() throws {
        let (store, defaults, _) = try makeStore()
        store.setName("一二三四五六七八九十十一十二")
        #expect(store.name == "一二三四五六七八九十")
        #expect(defaults.string(forKey: "profile.name") == "一二三四五六七八九十")
        store.setName("abcdefghijklmnop")
        #expect(store.name == "abcdefghij")
    }

    @Test func tenCharacterNameIsKeptWhole() {
        #expect(ProfileStore.normalizedName("一二三四五六七八九十") == "一二三四五六七八九十")
    }

    @Test func nameRoundTripsThroughANewStore() throws {
        let (store, defaults, directory) = try makeStore()
        store.setName("小跑")
        let again = ProfileStore(defaults: defaults, directory: directory)
        #expect(again.name == "小跑")
    }

    @Test func storedOverlongNameIsCappedWhenRead() throws {
        let (_, defaults, directory) = try makeStore()
        defaults.set("一二三四五六七八九十十一", forKey: "profile.name")
        #expect(ProfileStore(defaults: defaults, directory: directory).name == "一二三四五六七八九十")
    }

    // MARK: - 头像

    @Test func avatarFileNameRoundTripsAndLivesInTheProfileDirectory() throws {
        let (store, defaults, directory) = try makeStore()
        try store.setAvatar(from: photo(width: 800, height: 600))
        let fileName = try #require(defaults.string(forKey: "profile.avatarFile"))
        #expect(store.avatarFile == fileName)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(fileName).path))
        #expect(store.avatar != nil)

        let again = ProfileStore(defaults: defaults, directory: directory)
        #expect(again.avatarFile == fileName)
        #expect(again.avatar != nil)
    }

    @Test func storedAvatarIsSquareWithLongEdgeAtMost512() throws {
        let (store, _, directory) = try makeStore()
        try store.setAvatar(from: photo(width: 3000, height: 2000))
        let fileName = try #require(store.avatarFile)
        let image = try #require(UIImage(contentsOfFile: directory.appendingPathComponent(fileName).path))
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        #expect(pixels.width == pixels.height)
        #expect(pixels.width <= 512)
        #expect(pixels.width == 512)
    }

    @Test func smallPhotoIsNotEnlarged() throws {
        let data = try photo(width: 300, height: 200)
        let jpeg = try #require(ProfileStore.squareAvatarJPEG(from: data))
        let image = try #require(UIImage(data: jpeg))
        #expect(image.size.width * image.scale == 200)
        #expect(image.size.height * image.scale == 200)
    }

    @Test func tallPhotoIsCroppedToASquareToo() throws {
        let data = try photo(width: 1000, height: 4000)
        let jpeg = try #require(ProfileStore.squareAvatarJPEG(from: data))
        let image = try #require(UIImage(data: jpeg))
        #expect(image.size.width * image.scale == 512)
        #expect(image.size.height * image.scale == 512)
    }

    @Test func unreadableDataThrowsAndKeepsTheOldAvatar() throws {
        let (store, defaults, _) = try makeStore()
        try store.setAvatar(from: photo(width: 400, height: 400))
        let before = defaults.string(forKey: "profile.avatarFile")
        #expect(throws: ProfileStore.AvatarError.self) {
            try store.setAvatar(from: Data("not an image".utf8))
        }
        #expect(defaults.string(forKey: "profile.avatarFile") == before)
        #expect(store.avatar != nil)
    }

    @Test func replacingTheAvatarRemovesTheOldFile() throws {
        let (store, _, directory) = try makeStore()
        try store.setAvatar(from: photo(width: 400, height: 400))
        let first = try #require(store.avatarFile)
        try store.setAvatar(from: photo(width: 500, height: 500))
        let second = try #require(store.avatarFile)
        #expect(first != second)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(first).path))
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(second).path))
    }

    @Test func removingTheAvatarDeletesTheFileAndClearsTheKey() throws {
        let (store, defaults, directory) = try makeStore()
        try store.setAvatar(from: photo(width: 400, height: 400))
        let fileName = try #require(store.avatarFile)
        store.removeAvatar()
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(fileName).path))
        #expect(defaults.object(forKey: "profile.avatarFile") == nil)
        #expect(store.avatarFile == nil)
        #expect(store.avatar == nil)
    }

    @Test func removingWhenThereIsNoAvatarIsHarmless() throws {
        let (store, _, _) = try makeStore()
        store.removeAvatar()
        #expect(store.avatar == nil)
    }

    @Test func unknownFileNameGivesNoImage() throws {
        let (_, defaults, directory) = try makeStore()
        defaults.set("missing.jpg", forKey: "profile.avatarFile")
        let store = ProfileStore(defaults: defaults, directory: directory)
        #expect(store.avatar == nil)
    }

    @Test func fileNameThatEscapesTheDirectoryGivesNoImage() throws {
        let (store, defaults, directory) = try makeStore()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let outside = directory.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString).jpg")
        try photo(width: 100, height: 100).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        defaults.set("../\(outside.lastPathComponent)", forKey: "profile.avatarFile")
        store.reload()
        #expect(store.avatar == nil)
    }

    @Test func nameAndAvatarAreIndependent() throws {
        let (store, _, _) = try makeStore()
        try store.setAvatar(from: photo(width: 400, height: 400))
        #expect(store.name == nil)
        store.setName("小跑")
        store.removeAvatar()
        #expect(store.name == "小跑")
        #expect(store.avatar == nil)
    }
}

/// 草稿只在 commit 时写盘；和已存值一样就不算未保存修改。
@MainActor
struct ProfileDraftTests {
    private func makeStore(name: String? = nil, withAvatar: Bool = false) throws -> (ProfileStore, UserDefaults) {
        let suite = "draft-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("draft-tests-\(UUID().uuidString)", isDirectory: true)
        let store = ProfileStore(defaults: defaults, directory: directory)
        if let name { store.setName(name) }
        if withAvatar { try store.setAvatar(squareJPEG: try jpeg()) }
        return (store, defaults)
    }

    private func jpeg(_ color: UIColor = .systemTeal) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        return try #require(image.jpegData(compressionQuality: 0.9))
    }

    @Test func freshDraftIsNotDirty() throws {
        let (store, _) = try makeStore(name: "小跑", withAvatar: true)
        let draft = ProfileDraft(store: store)
        #expect(draft.name == "小跑")
        #expect(!draft.isDirty)
        #expect(draft.avatar != nil)
    }

    @Test func typingOnlyChangesTheDraft() throws {
        let (store, defaults) = try makeStore(name: "小跑")
        let draft = ProfileDraft(store: store)
        draft.name = "大跑"
        #expect(draft.isDirty)
        #expect(store.name == "小跑")
        #expect(defaults.string(forKey: ProfileStore.nameKey) == "小跑")
    }

    @Test func whitespaceOnlyDifferenceIsNotDirty() throws {
        let (store, _) = try makeStore(name: "小跑")
        let draft = ProfileDraft(store: store)
        draft.name = "  小跑 "
        #expect(!draft.isDirty)
    }

    @Test func typingBackToTheSavedNameIsNotDirty() throws {
        let (store, _) = try makeStore(name: "小跑")
        let draft = ProfileDraft(store: store)
        draft.name = "大跑"
        draft.name = "小跑"
        #expect(!draft.isDirty)
    }

    @Test func pickingAnAvatarIsDirtyButNotWritten() throws {
        let (store, defaults) = try makeStore()
        let draft = ProfileDraft(store: store)
        #expect(draft.replaceAvatar(squareJPEG: try jpeg()))
        #expect(draft.isDirty)
        #expect(draft.avatar != nil)
        #expect(store.avatar == nil)
        #expect(defaults.string(forKey: ProfileStore.avatarFileKey) == nil)
    }

    @Test func unreadableImageLeavesTheDraftAlone() throws {
        let (store, _) = try makeStore()
        let draft = ProfileDraft(store: store)
        #expect(!draft.replaceAvatar(squareJPEG: Data([0, 1, 2])))
        #expect(!draft.isDirty)
    }

    @Test func removingASavedAvatarIsDirtyButNotWritten() throws {
        let (store, _) = try makeStore(withAvatar: true)
        let draft = ProfileDraft(store: store)
        draft.removeAvatar()
        #expect(draft.isDirty)
        #expect(draft.avatar == nil)
        #expect(store.avatar != nil)
    }

    @Test func pickingThenRemovingWithNoSavedAvatarIsNotDirty() throws {
        let (store, _) = try makeStore()
        let draft = ProfileDraft(store: store)
        draft.replaceAvatar(squareJPEG: try jpeg())
        draft.removeAvatar()
        #expect(!draft.isDirty)
        #expect(draft.avatar == nil)
    }

    @Test func commitWritesNameAndAvatar() throws {
        let (store, defaults) = try makeStore()
        let draft = ProfileDraft(store: store)
        draft.name = "小跑"
        draft.replaceAvatar(squareJPEG: try jpeg())
        try draft.commit(to: store)
        #expect(store.name == "小跑")
        #expect(defaults.string(forKey: ProfileStore.nameKey) == "小跑")
        #expect(store.avatar != nil)
        #expect(defaults.string(forKey: ProfileStore.avatarFileKey) != nil)
    }

    @Test func commitRemovesTheSavedAvatar() throws {
        let (store, defaults) = try makeStore(name: "小跑", withAvatar: true)
        let draft = ProfileDraft(store: store)
        draft.removeAvatar()
        try draft.commit(to: store)
        #expect(store.avatar == nil)
        #expect(defaults.string(forKey: ProfileStore.avatarFileKey) == nil)
        #expect(store.name == "小跑")
    }

    @Test func commitClearsTheNameWhenEmptied() throws {
        let (store, defaults) = try makeStore(name: "小跑")
        let draft = ProfileDraft(store: store)
        draft.name = "   "
        try draft.commit(to: store)
        #expect(store.name == nil)
        #expect(defaults.string(forKey: ProfileStore.nameKey) == nil)
    }

    @Test func avatarVersionChangesWhenTheDraftChanges() throws {
        let (store, _) = try makeStore(withAvatar: true)
        let draft = ProfileDraft(store: store)
        let before = draft.avatarVersion
        draft.replaceAvatar(squareJPEG: try jpeg(.systemOrange))
        #expect(draft.avatarVersion != before)
    }

    // MARK: - 关闭决策（v2 §5.3：下拉和左上关闭共用）

    @Test func cleanDraftClosesWithoutAsking() throws {
        let (store, _) = try makeStore(name: "小跑")
        let draft = ProfileDraft(store: store)
        #expect(draft.closeDecision == .close)
        draft.name = " 小跑 "
        #expect(draft.closeDecision == .close)
    }

    @Test func dirtyDraftAsksBeforeClosing() throws {
        let (store, _) = try makeStore(name: "小跑")
        let draft = ProfileDraft(store: store)
        draft.name = "大跑"
        #expect(draft.closeDecision == .confirmDiscard)
        draft.name = "小跑"
        draft.replaceAvatar(squareJPEG: try jpeg())
        #expect(draft.closeDecision == .confirmDiscard)
    }

    @Test func closeDecisionIsAPureFunctionOfDirtiness() {
        #expect(ProfileDraft.closeDecision(isDirty: false) == .close)
        #expect(ProfileDraft.closeDecision(isDirty: true) == .confirmDiscard)
    }

    @Test func discardingLeavesTheStoreUntouched() throws {
        let (store, defaults) = try makeStore(name: "小跑", withAvatar: true)
        let savedFile = store.avatarFile
        let draft = ProfileDraft(store: store)
        draft.name = "大跑"
        draft.removeAvatar()
        // 放弃 = 不 commit，草稿丢掉。
        #expect(store.name == "小跑")
        #expect(store.avatarFile == savedFile)
        #expect(defaults.string(forKey: ProfileStore.nameKey) == "小跑")
    }

    @Test func failedCommitKeepsTheDraftAndWritesNothing() throws {
        // 头像目录被一个同名文件占住，写盘必然失败。
        let suite = "draft-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let blocker = FileManager.default.temporaryDirectory
            .appendingPathComponent("draft-blocker-\(UUID().uuidString)")
        try Data().write(to: blocker)
        let store = ProfileStore(defaults: defaults, directory: blocker.appendingPathComponent("Profile"))
        let draft = ProfileDraft(store: store)
        draft.name = "小跑"
        draft.replaceAvatar(squareJPEG: try jpeg())
        #expect(throws: ProfileStore.AvatarError.self) { try draft.commit(to: store) }
        #expect(store.name == nil)
        #expect(draft.isDirty)
        #expect(draft.name == "小跑")
    }
}
