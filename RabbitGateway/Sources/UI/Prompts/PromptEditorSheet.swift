import SwiftUI
import UIKit

// ============================================================================
// 提示词库 · 编辑器（新建 / 编辑同用一个 sheet）
//   标题 TextField · 内容 TextEditor（自动增高）· 标签输入（chips + 回车添加）
//   · 变量占位符说明（{{input}} 等，只作为说明文字，不是内置提示词）
//   保存 / 取消 · 删除确认 dialog。
//   网关本身不夹带任何内置提示词：这里出现的每一处文案都只是「控件标签」与
//   「使用说明」，保存进库里的只有用户自己敲进去的标题 / 内容 / 标签。
//   交互一律走 Haptics 封装 + SoundCenter.shared.tap()。
// ============================================================================

struct PromptEditorSheet: View {
    /// 由外部传入的仓库（提示词库页面显式传进来，脱离 environment 也能用）
    let store: DataStore
    /// 待编辑的提示词；新建时传一条全新的 PromptPreset(id: UUID())
    let preset: PromptPreset
    /// 保存完成回调（库页面用来刷统计或关 sheet）
    var onSaved: ((PromptPreset) -> Void)? = nil
    /// 删除回调（库页面负责真正删除 + 关闭 sheet）
    var onDeleted: ((PromptPreset) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var content: String
    @State private var tags: [String]
    @State private var newTag: String
    @State private var contentHeight: CGFloat = PromptEditorSheet.minEditorHeight
    @State private var showingDeleteConfirm = false

    /// 保存是否可用：标题或内容至少有一个非空
    @State private var canSave = false

    init(
        store: DataStore,
        preset: PromptPreset,
        onSaved: ((PromptPreset) -> Void)? = nil,
        onDeleted: ((PromptPreset) -> Void)? = nil
    ) {
        self.store = store
        self.preset = preset
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        _name = State(initialValue: preset.name)
        _content = State(initialValue: preset.content)
        _tags = State(initialValue: preset.tags)
        _newTag = State(initialValue: "")
    }

    /// 是否已存在于库中（新建的那条还没落库，因此隐藏删除入口）
    private var isExisting: Bool { store.prompt(id: preset.id) != nil }

    private static let minEditorHeight: CGFloat = 132
    private static let maxEditorHeight: CGFloat = 320
    private static let maxTags = 12
    private static let maxTagLength = 12

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    // 基本信息：标题 + 内容
                    GlassCard(tint: Theme.brandPurple) {
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            SectionHeader(
                                title: isExisting ? "编辑提示词" : "新建提示词",
                                systemImage: "text.bubble.fill",
                                color: Theme.brandPurple
                            )

                            formRow(title: "标题") {
                                TextField("给自己看的名字，例如：翻译助手", text: $name)
                                    .font(Theme.display(.subheadline))
                                    .autocorrectionDisabled()
                                    .submitLabel(.done)
                                    .padding(Theme.Space.sm)
                                    .glassRow(cornerRadius: Theme.Radius.chip)
                            }

                            formRow(title: "内容") {
                                ZStack(alignment: .topLeading) {
                                    if content.isEmpty {
                                        Text("写下这条提示词正文，需要时用 {{input}} 之类的占位符标记要替换的位置。")
                                            .font(Theme.display(.subheadline))
                                            .foregroundStyle(.tertiary)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 16)
                                            .allowsHitTesting(false)
                                    }
                                    AutoHeightTextEditor(
                                        text: $content,
                                        height: $contentHeight,
                                        minHeight: Self.minEditorHeight,
                                        maxHeight: Self.maxEditorHeight
                                    )
                                    .font(Theme.display(.subheadline))
                                    .padding(Theme.Space.xs)
                                    .glassRow(cornerRadius: Theme.Radius.chip)
                                }
                            }

                            // 变量占位符说明：纯说明文字，App 不预置任何提示词内容
                            variableHint
                        }
                    }

                    // 标签
                    GlassCard(tint: Theme.brandCyan) {
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            SectionHeader(
                                title: "标签",
                                systemImage: "tag.fill",
                                color: Theme.brandCyan
                            ) {
                                Text("\(tags.count)/\(Self.maxTags)")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                            }

                            if !tags.isEmpty {
                                tagChips
                            } else {
                                Text("还没有标签。标签只用来筛选，不影响提示词内容本身。")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            HStack(spacing: Theme.Space.sm) {
                                TextField("输入标签后按回车", text: $newTag)
                                    .font(Theme.display(.subheadline))
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .submitLabel(.done)
                                    .onSubmit(addTag)
                                    .padding(Theme.Space.sm)
                                    .glassRow(cornerRadius: Theme.Radius.chip)
                                Button {
                                    addTag()
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 14, weight: .semibold))
                                        .padding(.horizontal, Theme.Space.md)
                                        .padding(.vertical, 10)
                                }
                                .buttonStyle(GlassButtonStyle(compact: true))
                                .fixedSize()
                                .disabled(newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }

                            // 已有标签可作为快捷选项（只列用户自己建过的标签）
                            if !existingTags.isEmpty {
                                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                    Text("库里的标签")
                                        .font(Theme.display(.caption2))
                                        .foregroundStyle(.secondary)
                                    suggestionChips
                                }
                            }
                        }
                    }

                    // 保存 / 删除
                    actionButtons

                    Text("提示词只保存在这台 iPhone 上（gateway-config.json 的 prompts 字段），不会上传到任何服务器。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Theme.Space.lg)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isExisting ? "编辑提示词" : "新建提示词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        SoundCenter.shared.tap()
                        SoundCenter.shared.tap()
                        dismiss()
                    }
                    .font(Theme.display(.caption, weight: .medium))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        save()
                    }
                    .font(Theme.display(.caption, weight: .semibold))
                    .disabled(!canSave)
                }
            }
            .confirmationDialog(
                "删除这条提示词？",
                isPresented: $showingDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    confirmDelete()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后无法恢复，库里的其他提示词不受影响。")
            }
        }
        .onAppear { refreshCanSave() }
        .onChange(of: name) { refreshCanSave() }
        .onChange(of: content) { refreshCanSave() }
    }

    // MARK: - 变量占位符说明（只作为说明文字）

    private var variableHint: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .top, spacing: Theme.Space.xs) {
                Image(systemName: "curlybraces")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.brandMint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("变量占位符")
                        .font(Theme.display(.caption, weight: .semibold))
                        .foregroundStyle(Theme.brandMint)
                    Text("可以在内容里写 {{input}}、{{topic}}、{{tone}} 之类的占位符，发送前用自己的内容替换它。这里只是说明文字，App 不会预置任何提示词内容。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(Theme.Space.sm)
        .glassRow(cornerRadius: Theme.Radius.tile)
    }

    // MARK: - 标签 chips

    private var tagChips: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.xs) {
                ForEach(tags, id: \.self) { tag in
                    removableChip(tag)
                }
            }
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                ForEach(tags, id: \.self) { tag in
                    removableChip(tag)
                }
            }
        }
    }

    private func removableChip(_ tag: String) -> some View {
        HStack(spacing: 4) {
            Text(tag)
                .font(Theme.display(.caption2, weight: .medium))
                .lineLimit(1)
            Button {
                removeTag(tag)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Theme.brandCyan)
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, 4)
        .background(Capsule().fill(Theme.brandCyan.opacity(0.14)))
        .accessibilityLabel("删除标签 \(tag)")
    }

    /// 库里已存在的标签（排除当前已选的，按出现次数倒序）
    private var existingTags: [String] {
        var counts: [String: Int] = [:]
        for prompt in store.data.prompts {
            for tag in prompt.tags where !tags.contains(tag) {
                counts[tag, default: 0] += 1
            }
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    private var suggestionChips: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Space.xs) {
                ForEach(existingTags, id: \.self) { tag in
                    suggestionChip(tag)
                }
            }
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                ForEach(existingTags, id: \.self) { tag in
                    suggestionChip(tag)
                }
            }
        }
    }

    private func suggestionChip(_ tag: String) -> some View {
        Button {
            adoptTag(tag)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 8, weight: .bold))
                Text(tag)
                    .font(Theme.display(.caption2))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Space.sm)
            .padding(.vertical, 4)
            .background(Capsule().fill(.ultraThinMaterial))
            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 底部按钮

    private var actionButtons: some View {
        VStack(spacing: Theme.Space.sm) {
            Button {
                save()
            } label: {
                HStack(spacing: Theme.Space.xs) {
                    Image(systemName: "square.and.arrow.down")
                    Text(isExisting ? "保存修改" : "存入提示词库")
                        .font(Theme.display(.subheadline, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
            .disabled(!canSave)

            if isExisting {
                Button {
                    SoundCenter.shared.tap()
                    SoundCenter.shared.tap()
                    showingDeleteConfirm = true
                } label: {
                    HStack(spacing: Theme.Space.xs) {
                        Image(systemName: "trash")
                        Text("删除这条提示词")
                            .font(Theme.display(.subheadline, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(GlassButtonStyle(compact: true))
                .foregroundStyle(Theme.danger)
            }
        }
    }

    // MARK: - 表单片段

    private func formRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            content()
        }
    }

    // MARK: - 标签增删

    private func refreshCanSave() {
        let nameEmpty = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let contentEmpty = content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        canSave = !(nameEmpty && contentEmpty)
    }

    private func addTag() {
        let trimmed = newTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { newTag = ""; return }
        // 过长的标签截断而不是拒绝：用户粘贴一整句也能留下可用前缀
        let shortened = String(trimmed.prefix(Self.maxTagLength))
        guard !tags.contains(shortened) else {
            newTag = ""
            SoundCenter.shared.warning()
            return
        }
        guard tags.count < Self.maxTags else {
            SoundCenter.shared.warning()
            return
        }
        tags.append(shortened)
        newTag = ""
        SoundCenter.shared.select()
        SoundCenter.shared.tap()
    }

    private func adoptTag(_ tag: String) {
        guard !tags.contains(tag), tags.count < Self.maxTags else { return }
        tags.append(tag)
        SoundCenter.shared.select()
        SoundCenter.shared.tap()
    }

    private func removeTag(_ tag: String) {
        tags.removeAll { $0 == tag }
        SoundCenter.shared.tap()
        SoundCenter.shared.tap()
    }

    // MARK: - 保存 / 删除

    private func save() {
        var updated = preset
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.content = content
        updated.tags = tags
        _ = store.upsertPrompt(updated)
        SoundCenter.shared.success()
        SoundCenter.shared.tap()
        onSaved?(updated)
        dismiss()
    }

    private func confirmDelete() {
        onDeleted?(preset)
        SoundCenter.shared.warning()
        SoundCenter.shared.tap()
        dismiss()
    }
}

// MARK: - 自动增高的多行输入（UITextView）

/// 内容变长时自己长高（超过 maxHeight 才在内部滚动），避免「两行字配一大块空白」。
/// 高度通过 Binding 回写给调用方，调用方用 .frame(height:) 固定高度。
struct AutoHeightTextEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var minHeight: CGFloat = 132
    var maxHeight: CGFloat = 320

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isScrollEnabled = false
        view.isEditable = true
        view.isSelectable = true
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        view.textContainer.lineFragmentPadding = 4
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text {
            uiView.text = text
        }
        let target = measuredHeight(uiView)
        uiView.isScrollEnabled = target >= maxHeight - 0.5
        // 异步回写高度：避免在视图更新周期里改 state 触发 SwiftUI 警告
        if abs(target - height) > 0.5 {
            DispatchQueue.main.async { height = target }
        }
    }

    /// 按当前宽度量出内容的理想高度，并夹在 [minHeight, maxHeight] 内
    func measuredHeight(_ uiView: UITextView) -> CGFloat {
        let width = uiView.bounds.width > 1
            ? uiView.bounds.width
            : UIScreen.main.bounds.width - 44
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return min(max(fitted, minHeight), maxHeight)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        let parent: AutoHeightTextEditor

        init(parent: AutoHeightTextEditor) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            let target = parent.measuredHeight(textView)
            guard abs(target - parent.height) > 0.5 else { return }
            parent.height = target
        }
    }
}

#Preview {
    NavigationStack {
        PromptEditorSheet(
            store: DataStore(),
            preset: PromptPreset()
        )
    }
}