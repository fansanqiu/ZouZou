import PhotosUI
import SwiftUI

/// 名字和头像的编辑页（v2 §5）：从用户中心以 sheet 打开。
/// 打字、选图、不用头像都只改草稿，点「完成」才写盘；有未保存修改时下拉会先弹确认卡。
struct ProfileEditView: View {
    let store: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProfileDraft
    @State private var pickedItem: PhotosPickerItem?
    @State private var showsFailure = false
    @State private var failureTask: Task<Void, Never>?
    @State private var showDiscard = false
    @FocusState private var nameFocused: Bool

    init(store: ProfileStore) {
        self.store = store
        _draft = State(initialValue: ProfileDraft(store: store))
    }

    /// 名字或头像和已存值不一样。名字只差首尾空白不算（v2 §5.2）。
    private var isDirty: Bool { draft.isDirty }

    var body: some View {
        NavigationStack {
            page
                .navigationTitle("名字和头像")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(role: .close) {
                            attemptClose()
                        }
                        .accessibilityLabel("关闭")
                        .accessibilityHint(isDirty ? "放弃这次的修改" : "")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            commitAndClose()
                        } label: {
                            Text("完成")
                                .font(.body.weight(isDirty ? .semibold : .regular))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("完成")
                        .accessibilityHint("保存并返回")
                    }
                }
                .alert("放弃这次的修改？", isPresented: $showDiscard) {
                    Button("放弃更改", role: .destructive) { discardAndClose() }
                    Button("继续编辑", role: .cancel) {
                        // 回到页面后把焦点放回名字框；下一轮再设，等 alert 收完。
                        Task { @MainActor in nameFocused = true }
                    }
                } message: {
                    Text("名字和头像都不会保存。")
                }
        }
        // 下拉和左上关闭走同一条退出路径：脏就弹卡，不脏直接关（v2 §5.3）。
        // 让系统自己保持「不许下拉」：SwiftUI 每次更新都会把 isModalInPresentation 写成这个值。
        .interactiveDismissDisabled(isDirty)
        .background {
            DismissAttemptReader(isModal: isDirty) { attemptClose() }
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.15), value: showsFailure)
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            Task { await loadAvatar(from: item) }
        }
    }

    private var page: some View {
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
    }

    // MARK: - 头像卡

    private var avatarCard: some View {
        HStack(alignment: .center, spacing: 16) {
            AvatarView(image: draft.avatar, version: draft.avatarVersion, size: 72)
            VStack(alignment: .leading, spacing: 4) {
                if draft.avatar == nil {
                    picker(title: "选一张照片", label: "选择头像")
                    Text("从相册挑，不额外要权限")
                        .font(.footnote)
                        .foregroundStyle(Color(.secondaryLabel))
                } else {
                    picker(title: "换一张", label: "更换头像")
                    Button {
                        draft.removeAvatar()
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
            Spacer(minLength: 0)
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
                text: Binding(
                    get: { draft.name },
                    set: { draft.name = String($0.prefix(ProfileStore.nameLimit)) }
                ),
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

    // MARK: - 退出

    /// 下拉和左上关闭共用：脏就弹确认卡，不脏直接关（v2 §5.3）。
    private func attemptClose() {
        switch draft.closeDecision {
        case .confirmDiscard: showDiscard = true
        case .close: dismiss()
        }
    }

    /// 点「完成」：先写盘再关；写失败留在页面，顶部出原有的红字。
    private func commitAndClose() {
        do {
            try draft.commit(to: store)
            dismiss()
        } catch {
            showFailure()
        }
    }

    /// 点「放弃更改」：草稿丢掉（随页面一起销毁），直接关。
    private func discardAndClose() {
        dismiss()
    }

    /// 取回选中的照片，压成方图放进草稿。任何一步失败，只在页面顶部出一行红字，2 秒后自己消失。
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
            guard let jpeg, draft.replaceAvatar(squareJPEG: jpeg) else {
                showFailure()
                return
            }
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

/// 把「用户试图下拉关闭 sheet」翻出来给 SwiftUI（v2 §5.3）。
///
/// SwiftUI 只有 `interactiveDismissDisabled(_:)`，它只是不让关，不会告诉你有没人试过。
/// 这里挂一个 0 尺寸的控制器，拿到所在 sheet 的 `UIPresentationController`，
/// 把 `isModalInPresentation` 设成「有没有未保存修改」：脏时 UIKit 拦住手势并回调
/// `presentationControllerDidAttemptToDismiss`，我们据此弹确认卡。
///
/// 注意：桥接控制器自己只是 sheet 里的子控制器，问它的 `presentationController` 拿到的不是 sheet 的
/// （实测 `presentedViewController` 就是桥接控制器自己，设 `isModalInPresentation` 无效）。
/// 要沿 parent 链爬到被 present 的根控制器再设。它在 `updateUIViewController` 那一刻
/// 可能还没进窗口层，所以在 `viewDidAppear`、布局和每次更新时都试着挂一次。
/// 另外，presentationController 的 delegate 原本是承载 sheet 的控制器（SwiftUI 自己的），
/// 直接覆盖会拦掉系统的收尾回调，所以这里用代理转发：自己的回调先跑，再转给原来的 delegate。
struct DismissAttemptReader: UIViewControllerRepresentable {
    var isModal: Bool
    var onAttempt: () -> Void

    func makeUIViewController(context: Context) -> ReaderViewController {
        let vc = ReaderViewController()
        vc.coordinator = context.coordinator
        vc.isModal = isModal
        return vc
    }

    func updateUIViewController(_ vc: ReaderViewController, context: Context) {
        vc.isModal = isModal
        context.coordinator.onAttempt = onAttempt
        vc.attachIfPossible()
    }

    func makeCoordinator() -> Coordinator { Coordinator(onAttempt) }

    final class ReaderViewController: UIViewController {
        weak var coordinator: Coordinator?
        var isModal = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attachIfPossible()
        }

        /// 布局时再挂一次：SwiftUI 更新 sheet 时可能把 delegate 换回自己的。
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            attachIfPossible()
        }

        /// 被 present 出来的那个控制器：沿 parent 一路爬到根，它的 `presentingViewController` 不为空。
        /// 不能直接问自己的 `presentationController`：自己只是塞在 sheet 里的子控制器，
        /// 问到的不是 sheet 的那个（实测 `presentedViewController` 就是自己），设了也不会拦下拉。
        private func presentedRoot() -> UIViewController? {
            var node: UIViewController = self
            while let parent = node.parent { node = parent }
            return node.presentingViewController == nil ? nil : node
        }

        func attachIfPossible() {
            guard let host = presentedRoot(), let coordinator else { return }
            let sheet = host.presentationController
            if let sheet, sheet.delegate !== coordinator {
                // 保存 SwiftUI 原本的 delegate，回调原样转回去。
                coordinator.originalDelegate = sheet.delegate
                sheet.delegate = coordinator
            }
            // UIKit 在下拉手势开始时看这个值：true 就不关，改为回调 didAttemptToDismiss。
            host.isModalInPresentation = isModal
        }
    }

    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        var onAttempt: () -> Void
        weak var originalDelegate: UIAdaptivePresentationControllerDelegate?

        init(_ onAttempt: @escaping () -> Void) {
            self.onAttempt = onAttempt
        }

        func presentationControllerDidAttemptToDismiss(_ pc: UIPresentationController) {
            onAttempt()
            originalDelegate?.presentationControllerDidAttemptToDismiss?(pc)
        }

        func presentationControllerWillDismiss(_ pc: UIPresentationController) {
            originalDelegate?.presentationControllerWillDismiss?(pc)
        }

        func presentationControllerDidDismiss(_ pc: UIPresentationController) {
            originalDelegate?.presentationControllerDidDismiss?(pc)
        }
    }
}
