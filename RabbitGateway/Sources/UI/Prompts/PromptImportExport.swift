import SwiftUI
import UIKit
import UniformTypeIdentifiers

// ============================================================================
// 提示词库 · 导入 / 导出（只搬用户自己的数据，绝不夹带内置提示词）
//   导出：JSON（结构化，含 id / 标签 / 时间戳）+ 纯文本（### 分隔，方便人读人改），
//        经系统 ShareLink 调起分享面板；Transferable 的回调即「用户选好了去向」。
//   导入：fileImporter 选文件，或直接读剪贴板 / 粘贴文本；
//        解析后先出「预览数量」sheet，用户确认合并还是覆盖再真正写入。
//   解析容错：JSON 支持「裸数组」与「{prompts:[…]}」包装两种形态，
//        字段名兼容 name/title、content/text/prompt、tags 数组或顿号分隔字符串。
// ============================================================================

// MARK: - 导入来源

/// 一条提示词的来处（预览 sheet 与结果提示里展示）
enum PromptImportSource: String, Identifiable {
    case file = "文件"
    case clipboard = "剪贴板"
    case paste = "粘贴文本"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .file: return "doc"
        case .clipboard: return "clipboard"
        case .paste: return "text.cursor"
        }
    }

    var detail: String {
        switch self {
        case .file: return "从「文件」App 选择的备份"
        case .clipboard: return "读取系统剪贴板里的文本"
        case .paste: return "手动粘贴的一段文本"
        }
    }
}

// MARK: - 导入预览（先看数量，再决定写不写库）

/// 解析结果：来源 + 识别出的提示词条数（导入前预览用）
struct PromptImportPreview: Identifiable, Equatable {
    let id = UUID()
    var source: PromptImportSource
    var fileName: String?
    var presets: [PromptPreset]

    var count: Int { presets.count }
}

// MARK: - 导入 / 导出实现

enum PromptIO {

    // MARK: 导出

    /// 导出的 JSON 包裹层：自带 App 标识与时间戳，导入时也能被识别
    private struct Payload: Codable {
        var app: String = "RabbitGateway"
        var kind: String = "prompt-library"
        var version: Int = 1
        var exportedAt: Date = Date()
        var prompts: [PromptPreset]
    }

    private static let jsonEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    /// 导出为 JSON Data（与 gateway-config.json 同一套日期策略，可无损往返）
    static func renderJSON(_ prompts: [PromptPreset]) -> Data {
        (try? jsonEncoder.encode(Payload(prompts: prompts))) ?? Data("[]".utf8)
    }

    /// 导出文件名：兔子网关-提示词库-2026-11-29.json
    static func jsonFileName(_ date: Date = Date()) -> String {
        "兔子网关-提示词库-\(Self.stamp(date)).json"
    }

    static func textFileName(_ date: Date = Date()) -> String {
        "兔子网关-提示词库-\(Self.stamp(date)).txt"
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func stamp(_ date: Date) -> String {
        stampFormatter.string(from: date)
    }

    /// 导出为纯文本：每条以「###」开头，「标签：」一行可省略；# 开头是注释。
    static func renderText(_ presets: [PromptPreset]) -> String {
        var lines: [String] = [
            "# 兔子网关 · 提示词库导出",
            "# 共 \(prespts.count) 条 · 生成于 \(Self.stamp(Date()))",
            "# 每条提示词以「###」开头，「标签：」一行可省略，# 开头的行是注释"
        ]
        for preset in prompts {
            lines.append("")
            lines.append("### " + (preset.name.isEmpty ? "未命名提示词" : preset.name))
            if !preset.tags.isEmpty {
                lines.append("标签：" + preset.tags.joined(separator: "、"))
            }
            lines.append(preset.content)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: 导入

    /// 判断一段文本是不是 JSON（看第一个非空白字符）
    static func looksLikeJSON(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("{") || trimmed.hasPrefix("[")
    }

    /// 从 Data 解析（文件导入）：先按 UTF-8 解码，再按内容判断 JSON / 文本
    static func parse(data: Data) -> [PromptPreset] {
        guard let raw = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .unicode)
        else { return [] }
        return parse(text: raw)
    }

    /// 从文本解析（剪贴板 / 粘贴 / 文件文本）
    static func parse(text raw: String) -> [PromptPreset] {
        if looksLikeJSON(raw), let data = raw.data(using: .utf8) {
            let parsed = parseJSON(data)
            // JSON 解析不出东西时，回落按纯文本格式再试一次
            if !parsed.isEmpty { return parsed }
        }
        return parseText(raw)
    }

    // MARK: JSON 解析（容错：字段名多写法 + 两种外层形态）

    private static func parseJSON(_ data: Data) -> [PromptPreset] {
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var rows: [[String: Any]] = []
        if let array = object as? [[String: Any]] {
            rows = array
        } else if let dict = object as? [String: Any] {
            for key in ["prompts", "items", "presets", "data", "list"] {
                if let array = dict[key] as? [[String: Any]] {
                    rows = array
                    break
                }
            }
        }
        return rows.compactMap(preset(from:))
    }

    /// 一条 JSON 记录 → PromptPreset（缺字段时用默认值，不因为少一个字段就丢整条）
    private static func preset(from raw: [String: Any]) -> PromptPreset? {
        var preset = PromptPreset()
        if let idText = firstString(raw, ["id"]), let id = UUID(uuidString: idText) {
            preset.id = id
        }
        if let name = firstString(raw, ["name", "title"]) { preset.name = name }
        if let content = firstString(raw, ["content", "body", "text", "prompt"]) { preset.content = content }
        preset.tags = tags(from: raw["tags"])
        if let createdAt = date(from: raw["createdAt"] ?? raw["created_at"]) { preset.createdAt = createdAt }
        if let updatedAt = date(from: raw["updatedAt"] ?? raw["updated_at"]) { preset.updatedAt = updatedAt }
        return preset
    }

    private static func firstString(_ raw: [String: Any], _ keys: [String]) -> String? {
        for key in keys {
            if let value = raw[key] as? String,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }
        return nil
    }

    /// tags 兼容数组与字符串两种写法
    private static func tags(from value: Any?) -> [String] {
        if let array = value as? [String] {
            return array.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let text = value as? String {
            return splitTags(text)
        }
        return []
    }

    private static func splitTags(_ text: String) -> [String] {
        text.split { $0 == "," || $0 == "，" || $0 == "、" || $0 == "/" || $0 == " " }
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func date(from value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        return withFractional.date(from: text) ?? plain.date(from: text)
    }

    // MARK: 纯文本解析

    private static func parseText(_ raw: String) -> [PromptPreset] {
        var result: [PromptPreset] = []
        var current: PromptPreset?

        func flush() {
            if var preset = current {
                let hasContent = !preset.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let hasName = !preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if hasContent || hasName {
                    if !hasName { preset.name = "导入提示词 \(result.count + 1)" }
                    result.append(preset)
                }
            }
            current = nil
        }

        for line in raw.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("###") {
                flush()
                var preset = PromptPreset()
                preset.name = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                current = preset
                continue
            }

            // 注释行（# 开头但不以 ### 开头）
            if trimmed.hasPrefix("#") { continue }

            if current == nil {
                // 头部说明文字：没有「###」引导时隐式开一条，避免整段被丢掉
                if trimmed.isEmpty { continue }
                current = PromptPreset()
            }

            if trimmed.hasPrefix("标签：") || trimmed.hasPrefix("标签:") {
                let rest = String(trimmed.dropFirst(3))
                current?.tags.append(contentsOf: splitTags(rest))
                continue
            }

            if var preset = current {
                preset.content = preset.content.isEmpty ? line : preset.content + "\n" + line
                current = preset
            }
        }
        flush()
        return result
    }
}

// MARK: - 导出文件（系统 ShareLink + Transferable）

/// 提示词库 JSON：结构化备份（含 id / 标签 / 时间戳），可再导入回来
struct PromptLibraryJSONFile: Transferable {
    let data: Data
    let fileName: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            // 用户在分享面板里选定去向 = 导出成功
            SoundCenter.shared.success()
            SoundCenter.shared.tap()
            return file.data
        }
    }
}

/// 提示词库纯文本：人读人改的形态（### 分隔 + 标签：行）
struct PromptLibraryTextFile: Transferable {
    let text: String
    let fileName: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { file in
            SoundCenter.shared.success()
            SoundCenter.shared.tap()
            return Data(file.text.utf8)
        }
    }
}

// MARK: - 导入预览 sheet（合并 / 覆盖前先把条数说清楚）

/// 导入预览：列出识别出的条数与逐条摘要，用户确认后才写库。
/// 合并 = 保留现有提示词；覆盖 = 清空后整批写入（都有明确文案，不会误触）。
struct PromptImportPreviewSheet: View {
    let store: DataStore
    let preview: PromptImportPreview
    /// 真正导入完成后的回调（库页面用来弹结果提示）
    var onImported: ((Int) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    private var summary: String {
        "共识别出 \(preview.count) 条提示词，来自\(preview.source.rawValue)。"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        HStack(spacing: Theme.Space.sm) {
                            Image(systemName: preview.source.symbol)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.brandMint)
                            Text(sourceTitle)
                                .font(Theme.display(.subheadline, weight: .semibold))
                            Spacer(minLength: Theme.Space.xs)
                            StatusPill(text: "\(preview.count) 条", color: Theme.brandMint)
                        }
                        Text(preview.source.detail)
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                        if let fileName = preview.fileName, !fileName.isEmpty {
                            Text(fileName)
                                .font(Theme.mono(.caption2))
                                .foregroundStyle(.tertiary)
                                .lineLimit(2)
                        }
                        Text(summary)
                            .font(Theme.display(.caption))
                            .foregroundStyle(.secondary)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: Theme.Space.sm, leading: Theme.Space.sm, bottom: Theme.Space.sm, trailing: Theme.Space.sm))
                }

                Section {
                    ForEach(preview.presets) { preset in
                        previewRow(preset)
                            .listRowBackground(
                                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                                    .fill(.ultraThinMaterial)
                            )
                            .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                            .listRowSeparator(.hidden)
                    }
                } header: {
                    SectionHeader(title: "预览", systemImage: "text.bubble.fill", color: Theme.brandPurple)
                } footer: {
                    Text("只展示前几条；导入后可在提示词库里继续编辑。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.tertiary)
                }

                Section {
                    actionButtons
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("导入预览")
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
            }
        }
    }

    private var sourceTitle: String {
        "来自" + preview.source.rawValue + "的提示词"
    }

    private func previewRow(_ preset: PromptPreset) -> some View {
        let summary = preset.content
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 4) {
            Text(preset.name.isEmpty ? "未命名提示词" : preset.name)
                .font(Theme.display(.subheadline, weight: .semibold))
                .lineLimit(1)

            if !summary.isEmpty {
                Text(summary)
                    .font(Theme.display(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                Text("（没有内容）")
                    .font(Theme.display(.caption))
                    .foregroundStyle(.tertiary)
            }

            if !preset.tags.isEmpty {
                HStack(spacing: Theme.Space.xs) {
                    ForEach(preset.tags.prefix(4), id: \.self) { tag in
                        TagChip(text: tag, color: Theme.brandCyan)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var actionButtons: some View {
        VStack(spacing: Theme.Space.sm) {
            Button {
                performImport(mode: .merge)
            } label: {
                HStack(spacing: Theme.Space.xs) {
                    Image(systemName: "plus.circle")
                    Text("合并导入（保留现有）")
                        .font(Theme.display(.subheadline, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))

            Button {
                performImport(mode: .replace)
            } label: {
                HStack(spacing: Theme.Space.xs) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text("覆盖导入（清空后整批写入）")
                        .font(Theme.display(.subheadline, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(GlassButtonStyle(compact: true))
            .foregroundStyle(Theme.warning)
        }
    }

    private enum Mode {
        case merge, replace
    }

    private func performImport(mode: Mode) {
        let incoming = preview.presets
        switch mode {
        case .merge:
            _ = store.appendPrompts(incoming)
        case .replace:
            _ = store.replaceAllPrompts(incoming)
        }
        SoundCenter.shared.success()
        SoundCenter.shared.tap()
        onImported?(incoming.count)
        dismiss()
    }
}

// MARK: - 粘贴导入（手动把一段文本解析成提示词）

/// 粘贴文本导入：适合「在别处看到一段提示词，想尽快存进来」的场景。
/// 点「解析」只做解析并回调给调用方，由调用方弹出预览数量 sheet 后才真正写入库。
struct PromptPasteSheet: View {
    /// 解析结果回调（空数组 = 什么都没认出来，调用方提示用户）
    var onParsed: ([PromptPreset]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var raw = ""

    private var trimmed: String { raw.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                GlassCard(tint: Theme.brandMint) {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        SectionHeader(
                            title: "粘贴文本",
                            systemImage: "clipboard",
                            color: Theme.brandMint
                        ) {
                            Text("\(raw.count) 字")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }

                        Text("支持两种格式：提示词库导出的 JSON，或「###」开头的纯文本。解析后会先给预览，确认才写入。")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        ZStack(alignment: .topLeading) {
                            if raw.isEmpty {
                                Text("把提示词粘到这里，例如：\n### 我的提示词\n标签：写作、翻译\n正文……")
                                    .font(Theme.display(.subheadline))
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 16)
                                    .allowsHitTesting(false)
                            }
                            TextEditor(text: $raw)
                                .font(Theme.display(.subheadline))
                                .frame(minHeight: 180)
                                .padding(Theme.Space.xs)
                                .glassRow(cornerRadius: Theme.Radius.chip)
                        }
                    }
                }

                Button {
                    let parsed = PromptIO.parse(text: raw)
                    SoundCenter.shared.tap()
                    SoundCenter.shared.tap()
                    onParsed(parsed)
                } label: {
                    HStack(spacing: Theme.Space.xs) {
                        Image(systemName: "wand.and.stars")
                        Text("解析")
                            .font(Theme.display(.subheadline, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                .disabled(trimmed.isEmpty)

                Spacer(minLength: 0)
            }
            .padding(Theme.Space.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("粘贴导入")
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
        }
    }
}