import PhotosUI
import SwiftUI

/// 名字和头像的编辑页（spec §4.2）：头像卡、名字卡、底部说明。全部本机读写，不联网。
/// 名字边写边存，头像选好即存；「完成」只是收起这一页，所以返回键和侧滑返回也不会丢内容。
struct ProfileEditView: View {
    let store: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var draft: String
    @State private var pickedItem: PhotosPickerItem?
    @State private var showsFailure = false
    @State private var failureTask: Task<Void, Never>?
    @FocusState private var nameFocused: Bool

    init(store: ProfileStore) {
        self.store = store
        _draft = State(initialValue: store.name ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if showsFailure {
                    Text("没能存下来，再试一次")
                        .font(.footnote)
                        .foregroundStyle(Color(.systemRed))
                        .padding(.horizontal, 8)
                        .padding(.bottom, 12)
                        .transition(.opacity)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                avatarCard
                nameCard
                    .padding(.top, 20)
                Text("只存在这台手机上，不会上传。填了会显示在结束卡片和存下来的图片上，不填就不显示。")
                    .font(.footnote)
                    .foregroundStyle(Color(.secondaryLabel))
                    .padding(.leading, 8)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .navigationTitle("名字和头像")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    commitName()
                    dismiss()
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                        Text("返回")
                            .font(.body)
                    }
                }
                .accessibilityLabel("返回")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    commitName()
                    dismiss()
                } label: {
                    Text("完成")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("完成")
                .accessibilityHint("保存并返回")
            }
        }
        .animation(.easeOut(duration: 0.15), value: showsFailure)
        .onChange(of: draft) { _, value in
            // 最多 10 个字：打不进去，粘贴超长自动截到 10。
            if value.count > ProfileStore.nameLimit {
                draft = String(value.prefix(ProfileStore.nameLimit))
            } else {
                store.setName(value)
            }
        }
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task { await loadAvatar(from: item) }
        }
        .onDisappear { commitName() }
    }

    // MARK: - 头像卡

    private var avatarCard: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        return layout {
            AvatarView(image: store.avatar, version: store.avatarFile, size: 72)
            VStack(alignment: .leading, spacing: 4) {
                if store.avatar == nil {
                    picker(title: "选一张照片", label: "选择头像")
                    Text("从相册挑，不额外要权限")
                        .font(.footnote)
                        .foregroundStyle(Color(.secondaryLabel))
                } else {
                    picker(title: "换一张", label: "更换头像")
                    Button {
                        store.removeAvatar()
                    } label: {
                        Text("不用头像")
                            .font(.body)
                            .foregroundStyle(Color(.secondaryLabel))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("不用头像")
                    .accessibilityHint("移除当前的头像")
                    .accessibilityAddTraits(.isButton)
                    Text("会显示在结束卡片和存下来的图片上")
                        .font(.footnote)
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
    }

    /// 文字按钮，不做胶囊；点它打开系统相册选择器（不申请相册读取权限）。
    private func picker(title: String, label: String) -> some View {
        PhotosPicker(selection: $pickedItem, matching: .images, photoLibrary: .shared()) {
            Text(title)
                .font(.body)
                .foregroundStyle(Color.accentColor)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint("从相册选一张照片")
    }

    // MARK: - 名字卡

    private var nameCard: some View {
        HStack(spacing: 12) {
            Text("名字")
                .font(.body)
                .foregroundStyle(Color(.label))
                .accessibilityHidden(true)
            TextField(
                "名字",
                text: $draft,
                prompt: Text("不填也行").foregroundStyle(Color(.tertiaryLabel))
            )
            .font(.body)
            .foregroundStyle(Color(.label))
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused($nameFocused)
            .onSubmit { nameFocused = false }
            .accessibilityLabel("名字")
            .accessibilityHint("最多十个字，可以不填")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
        .onTapGesture { nameFocused = true }
    }

    // MARK: - 写入

    /// 把输入框里的字写进本机（清空即不填）。
    private func commitName() {
        store.setName(String(draft.prefix(ProfileStore.nameLimit)))
    }

    /// 取回选中的照片，压成方图再存。任何一步失败，只在页面顶部出一行红字，2 秒后自己消失。
    private func loadAvatar(from item: PhotosPickerItem) async {
        defer { pickedItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                showFailure()
                return
            }
            let jpeg = await Task.detached(priority: .userInitiated) {
                ProfileStore.squareAvatarJPEG(from: data)
            }.value
            guard let jpeg else {
                showFailure()
                return
            }
            try store.setAvatar(squareJPEG: jpeg)
        } catch {
            showFailure()
        }
    }

    private func showFailure() {
        failureTask?.cancel()
        showsFailure = true
        failureTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            showsFailure = false
        }
    }
}
