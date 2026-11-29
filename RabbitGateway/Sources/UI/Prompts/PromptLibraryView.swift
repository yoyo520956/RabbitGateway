import SwiftUI
import UIKit
import UniformTypeIdentifiers

// ============================================================================
// 兔子网关 · 提示词库（用户自存提示词的增删改查）
//   数据来源只有一处：AppData.prompts（本机 gateway-config.json）。
//   网关本身禁止夹带任何内置提示词：库默认必须为空，新建 / 导入 / 导出搬的都是
//   用户自己敲进去、自己选进来的内容；本文件不写死任何提示词正文。
//   形态：NavigationStack + List(.insetGrouped) + .searchable + 标签筛选 chips
//   + 置顶分区 + 行 swipeActions（删除 / 置顶 / 编辑）+ 工具栏（新建 / 导入 / 导出）
//   + 空态引导 + 统计头部（共 N 条）。
// ============================================================================

// MARK: - DataStore 提示词 CRUD

/// 提示词库的读写入口（新文件里用扩展补上，不改动已存在的 DataStore.swift）。
/// 一律走 store.save() 落盘，@Observable 会即时刷新列表。
extension DataStore {

    func prompt(id: UUID) -> PromptPreset? {
        data.prompts.first { $0.id == id }
    }

    /// 新增 / 更新一条提示词；标题为空时给中性占位名（不是提示词内容）
    @discardableResult
    func upsertPrompt(_ prompt: PromptPreset) -> PromptPreset {
        var updated = prompt
        updated.updatedAt = Date()
        if updated.createdAt == .distantPast { updated.createdAt = Date() }
        if updated.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.name = "未命名提示词"
        }
        // 标签去重、去空，保持用户输入顺序
        var seen = Set<String>()
        updated.tags = updated.tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        if let index = data.prompts.firstIndex(where: { $0.id == updated.id }) {
            data.prompts[index] = updated
        } else {
            data.prompts.append(updated)
        }
        save()
        return updated
    }

    func deletePrompt(id: UUID) {
        data.prompts.removeAll { $0.id == id }
        save()
    }

    /// 合并导入：保留现有提示词，新条目追加（同名同内容仍可并存，用户自己决定去留）
    @discardableResult
    func appendPrompts(_ prompts: [PromptPreset]) -> Int {
        for prompt in prompts { _ = upsertPrompt(prompt) }
        return prompts.count
    }

    /// 覆盖导入：先清空提示词库，再整批写入
    @discardableResult
    func replaceAllPrompts(_ prompts: [PromptPreset]) -> Int {
        data.prompts.removeAll()
        let count = appendPrompts(prompts)
        save()
        return count
    }
}

// MARK: - 提示词库页面

struct PromptLibraryView: View {

    /// 由外部传入的仓库（调用方显式给；留 nil 时走 environment 里的 DataStore）
    private let externalStore: DataStore?
    /// 环境里的仓库（RootView 已 .environment(store)）
    @Environment(DataStore.self) private var envStore

    private var store: DataStore { externalStore ?? envStore }

    /// 「插入」回调：把这条提示词交回调用方（试式调试页把它填进输入框）。
    /// 传 nil 时隐藏插入按钮。
    var onInsert: ((PromptPreset) -> Void)? = nil

    init(store: DataStore? = nil, onInsert: ((PromptPreset) -> Void)? = nil) {
        self.externalStore = store
        self.onInsert = onInsert
    }

    // MARK: 页面状态

    @State private var keyword = ""
    @State private var activeTag: String?
    @State private var editing: PromptPreset?
    @State private var pendingDelete: PromptPreset?
    @State private var showingDeleteConfirm = false
    @State private var showingFileImporter = false
    @State private var showingPasteImporter = false
    @State private var pastePayload: [PromptPreset]?
    @State private var importPreview: PromptImportPreview?
    @State private var alertItem: PromptAlertItem?

    /// 置顶的提示词 ID 列表（本机 UserDefaults，不写进 gateway-config.json）
    @AppStorage("promptLibrary.pinnedIDs") private var pinnedRaw: String = ""

    // MARK: - 数据派生

    private var prompts: [PromptPreset] { store.data.prompts }

    private var totalCount: Int { prompts.count }

    private var pinnedIDs: Set<UUID> {
        Set(pinnedRaw.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    /// 排序：最近更新的在前（同一秒内按创建时间倒序）
    private func sorted(_ list: [PromptPreset]) -> [PromptPreset] {
        list.sorted { a, b in
            a.updatedAt != b.updatedAt ? a.updatedAt > b.updatedAt : a.createdAt > b.createdAt
        }
    }

    /// 关键词 + 标签筛选后的可见集合
    private var visible: [PromptPreset] {
        var list = prompts
        let key = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !key.isEmpty {
            list = list.filter { preset in
                preset.name.lowercased().contains(key)
                    || preset.content.lowercased().contains(key)
                    || preset.tags.contains { $0.lowercased().contains(key) }
            }
        }
        if let activeTag {
            list = list.filter { $0.tags.contains(activeTag) }
        }
        return sorted(list)
    }

    private var pinnedVisible: [PromptPreset] {
        visible.filter { pinnedIDs.contains($0.id) }
    }

    private var normalVisible: [PromptPreset] {
        visible.filter { !pinnedIDs.contains($0.id) }
    }

    /// 全部标签（按使用次数倒序，同次数按字母序）
    private var allTags: [String] {
        var counts: [String: Int] = [:]
        for preset in prompts {
            for tag in preset.tags where !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                counts[tag, default: 0] += 1
            }
        }
        return counts
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map(\.key)
    }

    private var tagCount: Int { allTags.count }

    // MARK: - 导出文件（每次求值都是当前库的快照）

    private var exportJSON: PromptLibraryJSONFile {
        PromptLibraryJSONFile(data: PromptIO.renderJSON(prompts), fileName: PromptIO.jsonFileName())
    }

    private var exportText: PromptLibraryTextFile {
        PromptLibraryTextFile(text: PromptIO.renderText(prompts), fileName: PromptIO.textFileName())
    }

    private var deleteTitle: String {
        pendingDelete.map { "删除「\($0.name)」？" } ?? "删除这条提示词？"
    }

    // MARK: - 页面

    var body: some View {
        content
            .modifier(StoreInjector(store: externalStore))
    }

    private var content: some View {
        NavigationStack {
            List {
                // 统计头部（共 N 条）
                Section {
                    DashboardHeroHeader(
                        title: "提示词库",
                        subtitle: "共 \(totalCount) 条 · 只保存在这台 iPhone 上"
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: Theme.Space.xs, bottom: 0, trailing: Theme.Space.xs))
                }

                Section {
                    statRow
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: Theme.Space.sm, bottom: 4, trailing: Theme.Space.sm))
                }

                // 标签筛选 chips
                if !allTags.isEmpty {
                    Section {
                        tagFilterRow
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: Theme.Space.sm, bottom: Theme.Space.xs, trailing: Theme.Space.sm))
                    }
                }

                // 列表本体
                if visible.isEmpty {
                    Section {
                        emptyBlock
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    }
                } else {
                    if !pinnedVisible.isEmpty {
                        Section {
                            ForEach(pinnedVisible) { promptRow($0) }
                        } header: {
                            sectionHeader(title: "置顶", symbol: "pin.fill", color: Theme.warning, trailing: "\(pinnedVisible.count) 条")
                        } footer: {
                            footerText("置顶的提示词排在最前面，左滑可以取消置顶。")
                        }
                    }

                    Section {
                        ForEach(normalVisible) { promptRow($0) }
                    } header: {
                        sectionHeader(
                            title: pinnedVisible.isEmpty ? "全部" : "其他",
                            symbol: "text.bubble.fill",
                            color: Theme.brandPurple,
                            trailing: "\(normalVisible.count) 条"
                        )
                    } footer: {
                        footerText("左右滑动可置顶、编辑或删除；长按还有复制与插入。全部数据只在本机，不上传任何服务器。")
                    }
                }

                // 说明分区（强调「库默认是空的、没有内置提示词」）
                Section {
                    noteRow
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .searchable(
                text: $keyword,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索标题 / 内容 / 标签"
            )
            .navigationTitle(Text(L10n.t("nav.prompts")))
            .toolbar { toolbarContent }
            .sheet(item: $editing) { preset in
                PromptEditorSheet(store: store, preset: preset)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $importPreview) { preview in
                PromptImportPreviewSheet(store: store, preview: preview) { _ in
                    alertItem = PromptAlertItem(
                        title: "导入完成",
                        message: "提示词库现在共 \(totalCount) 条。"
                    )
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .fileImporter(
                isPresented: $showingFileImporter,
                allowedContentTypes: [.json, .plainText, .data],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { importFile(url) }
                case .failure(let error):
                    alertItem = PromptAlertItem(title: "无法读取文件", message: error.localizedDescription)
                }
            }
            .sheet(isPresented: $showingPasteImporter) {
                PromptPasteSheet { parsed in
                    // 先收下解析结果并关 sheet，真正写入在预览确认之后
                    pastePayload = parsed
                    showingPasteImporter = false
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .onChange(of: showingPasteImporter) { _, isPresented in
                // 粘贴 sheet 关掉后再出预览：两个 sheet 不必同时在场
                guard !isPresented, let payload = pastePayload else { return }
                pastePayload = nil
                if payload.isEmpty {
                    alertItem = PromptAlertItem(
                        title: "没有识别到提示词",
                        message: "支持两种格式：提示词库导出的 JSON，或「###」开头的纯文本。"
                    )
                } else {
                    importPreview = PromptImportPreview(source: .paste, fileName: nil, presets: payload)
                }
            }
            .confirmationDialog(deleteTitle, isPresented: $showingDeleteConfirm, titleVisibility: .visible) {
                Button("删除", role: .destructive) { confirmDelete() }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("删除后无法恢复，其他提示词不受影响。")
            }
            .alert(item: $alertItem) { item in
                Alert(
                    title: Text(item.title),
                    message: Text(item.message),
                    dismissButton: .default(Text("好"))
                )
            }
        }
    }

    // MARK: - 工具栏（新建 / 导入 / 导出）

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                createPrompt()
            } label: {
                Image(systemName: "plus.circle")
                    .font(Theme.display(.body))
            }
            .accessibilityLabel("新建提示词")
        }

        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Section("导入") {
                    Button {
                        SoundCenter.shared.tap()
                        SoundCenter.shared.tap()
                        showingFileImporter = true
                    } label: {
                        Label("从文件导入…", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        SoundCenter.shared.tap()
                        SoundCenter.shared.tap()
                        showingPasteImporter = true
                    } label: {
                        Label("粘贴文本导入…", systemImage: "text.cursor")
                    }
                    Button {
                        importFromClipboard()
                    } label: {
                        Label("从剪贴板导入", systemImage: "clipboard")
                    }
                }

                Section("导出（\(totalCount) 条）") {
                    ShareLink(item: exportJSON, preview: SharePreview(exportJSON.fileName, image: Image(systemName: "text.bubble.fill"))) {
                        Label("导出 JSON", systemImage: "curlybraces")
                    }
                    ShareLink(item: exportText, preview: SharePreview(exportText.fileName, image: Image(systemName: "text.alignleft"))) {
                        Label("导出纯文本", systemImage: "text.alignleft")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(Theme.display(.body))
            }
            .accessibilityLabel("导入与导出")
        }
    }

    // MARK: - 行

    private func promptRow(_ preset: PromptPreset) -> some View {
        PromptRow(preset: preset, isPinned: pinnedIDs.contains(preset.id), onInsert: onInsert)
            .listRowBackground(
                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
            .listRowSeparator(.hidden)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) {
                    askDelete(preset)
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button {
                    togglePin(preset)
                } label: {
                    Label(
                        pinnedIDs.contains(preset.id) ? "取消置顶" : "置顶",
                        systemImage: pinnedIDs.contains(preset.id) ? "pin.slash" : "pin"
                    )
                }
                .tint(Theme.warning)
                Button {
                    edit(preset)
                } label: {
                    Label("编辑", systemImage: "pencil")
                }
                .tint(Theme.brandBlue)
            }
            .contextMenu {
                Button {
                    SoundCenter.shared.tap()
                    SoundCenter.shared.tap()
                    UIPasteboard.general.string = preset.content
                } label: {
                    Label("复制内容", systemImage: "doc.on.doc")
                }
                Button {
                    edit(preset)
                } label: {
                    Label("编辑", systemImage: "pencil")
                }
                Button {
                    togglePin(preset)
                } label: {
                    Label(
                        pinnedIDs.contains(preset.id) ? "取消置顶" : "置顶",
                        systemImage: pinnedIDs.contains(preset.id) ? "pin.slash" : "pin"
                    )
                }
                if onInsert != nil {
                    Button {
                        SoundCenter.shared.tap()
                        SoundCenter.shared.tap()
                        onInsert?(preset)
                    } label: {
                        Label("插入到输入框", systemImage: "arrow.up.forward.app")
                    }
                }
                Button(role: .destructive) {
                    askDelete(preset)
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
    }

    // MARK: - 统计 / 筛选 / 空态 / 说明

    private var statRow: some View {
        HStack(spacing: Theme.Space.sm) {
            StatTile(
                title: "共 \(totalCount) 条",
                value: "\(totalCount)",
                systemImage: "text.bubble.fill",
                tint: Theme.brandPurple
            )
            StatTile(
                title: "置顶",
                value: "\(prompts.filter { pinnedIDs.contains($0.id) }.count)",
                systemImage: "pin.fill",
                tint: Theme.warning
            )
            StatTile(
                title: "标签",
                value: "\(tagCount)",
                systemImage: "tag.fill",
                tint: Theme.brandCyan
            )
        }
    }

    private var tagFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.sm) {
                filterChip(title: "全部", symbol: "tray.full.fill", selected: activeTag == nil) {
                    SoundCenter.shared.select()
                    SoundCenter.shared.tap()
                    activeTag = nil
                }
                ForEach(allTags, id: \.self) { tag in
                    filterChip(title: tag, symbol: "tag.fill", selected: activeTag == tag) {
                        SoundCenter.shared.select()
                        SoundCenter.shared.tap()
                        activeTag = (activeTag == tag) ? nil : tag
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func filterChip(
        title: String,
        symbol: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(Theme.display(.caption, weight: .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, Theme.Space.sm)
            .padding(.vertical, 7)
            .background(Capsule().fill(selected ? AnyShapeStyle(Theme.brandGradient) : AnyShapeStyle(.ultraThinMaterial)))
            .overlay(Capsule().stroke(Color.white.opacity(selected ? 0.30 : 0.16), lineWidth: 1))
            .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var emptyBlock: some View {
        Group {
            if prompts.isEmpty {
                EmptyStateView(
                    systemImage: "text.bubble.fill",
                    title: "提示词库还是空的",
                    message: "这里只放你自己保存的提示词，网关不预置任何内容。写下第一句，或从文件 / 剪贴板导入。",
                    action: { createPrompt() },
                    actionTitle: "新建第一条"
                )
            } else {
                EmptyStateView(
                    systemImage: "magnifyingglass",
                    title: "没有匹配的提示词",
                    message: "换个关键词，或点标签 chips 里的「全部」取消筛选。"
                )
            }
        }
    }

    private var noteRow: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .top, spacing: Theme.Space.xs) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.brandMint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("没有内置提示词")
                        .font(Theme.display(.caption, weight: .semibold))
                        .foregroundStyle(Theme.brandMint)
                    Text("网关不夹带任何预置提示词，库默认是空的。导入 / 导出只搬你自己的数据，全部写在本机 gateway-config.json 的 prompts 字段。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(Theme.Space.md)
        .glassRow(cornerRadius: Theme.Radius.control)
    }

    private func sectionHeader(title: String, symbol: String, color: Color, trailing: String) -> some View {
        SectionHeader(title: title, systemImage: symbol, color: color) {
            Text(trailing)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
        }
    }

    private func footerText(_ text: String) -> some View {
        Text(text)
            .font(Theme.display(.caption2))
            .foregroundStyle(.tertiary)
    }

    // MARK: - 动作

    private func createPrompt() {
        SoundCenter.shared.tap()
        SoundCenter.shared.tap()
        editing = PromptPreset()
    }

    private func edit(_ preset: PromptPreset) {
        SoundCenter.shared.tap()
        SoundCenter.shared.tap()
        editing = preset
    }

    private func askDelete(_ preset: PromptPreset) {
        SoundCenter.shared.warning()
        SoundCenter.shared.tap()
        pendingDelete = preset
        showingDeleteConfirm = true
    }

    private func confirmDelete() {
        guard let preset = pendingDelete else { return }
        store.deletePrompt(id: preset.id)
        unpinQuietly(preset.id)
        pendingDelete = nil
    }

    private func togglePin(_ preset: PromptPreset) {
        var ids = pinnedIDs
        if ids.contains(preset.id) {
            ids.remove(preset.id)
            SoundCenter.shared.tap()
            SoundCenter.shared.tap()
        } else {
            ids.insert(preset.id)
            SoundCenter.shared.success()
            SoundCenter.shared.tap()
        }
        pinnedRaw = ids.map(\.uuidString).joined(separator: ",")
    }

    /// 删除时顺手把置顶记录清掉，避免 UserDefaults 里留孤儿 ID
    private func unpinQuietly(_ id: UUID) {
        guard pinnedIDs.contains(id) else { return }
        let remaining = pinnedIDs.filter { $0 != id }
        pinnedRaw = remaining.map(\.uuidString).joined(separator: ",")
    }

    // MARK: - 导入

    private func importFile(_ url: URL) {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            alertItem = PromptAlertItem(
                title: "无法读取文件",
                message: "可能是文件已被移除或没有读取权限，换一个文件试试。"
            )
            return
        }
        let parsed = PromptIO.parse(data: data)
        handleParsed(parsed, source: .file, fileName: url.lastPathComponent)
    }

    private func importFromClipboard() {
        SoundCenter.shared.tap()
        SoundCenter.shared.tap()
        guard let raw = UIPasteboard.general.string,
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            alertItem = PromptAlertItem(
                title: "剪贴板是空的",
                message: "先复制一段提示词文本（支持导出用的 JSON 或 ### 纯文本格式），再回来导入。"
            )
            return
        }
        handleParsed(PromptIO.parse(text: raw), source: .clipboard, fileName: nil)
    }

    private func handleParsed(_ presets: [PromptPreset], source: PromptImportSource, fileName: String?) {
        guard !presets.isEmpty else {
            alertItem = PromptAlertItem(
                title: "没有识别到提示词",
                message: "支持两种格式：提示词库导出的 JSON，或「###」开头的纯文本。"
            )
            return
        }
        importPreview = PromptImportPreview(source: source, fileName: fileName, presets: presets)
    }
}

// MARK: - 提示信息

/// 页面内的统一提示载体（Alert + .alert(item:)）
struct PromptAlertItem: Identifiable {
    var id = UUID()
    var title: String
    var message: String
}

// MARK: - 仓库注入

/// 把外部传入的 store 补注入环境（子视图若用 @Environment(DataStore.self) 也能拿到）。
/// 已经由调用方放入环境时（externalStore == nil）什么都不做。
struct StoreInjector: ViewModifier {
    let store: DataStore?

    func body(content: Content) -> some View {
        if let store {
            content.environment(store)
        } else {
            content
        }
    }
}

#Preview {
    PromptLibraryView(store: DataStore(), onInsert: { _ in })
}