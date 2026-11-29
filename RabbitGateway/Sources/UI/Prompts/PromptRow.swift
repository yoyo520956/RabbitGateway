import SwiftUI
import UIKit

// ============================================================================
// 提示词库 · 单行（PromptPreset 的最小展示单元）
//   置顶图标（pin.fill，置顶项用警示色，一眼分出头等舱）
//   · 标题（lineLimit 1）· 内容摘要（2 行，超出省略）
//   · 标签 chips（TagChip 复用设计系统）
//   · 复制按钮（UIPasteboard）· 插入按钮（onInsert 回调，交给调用方填空输入框）
//   本 App 不预置任何提示词：行里的标题 / 摘要 / 标签全部来自用户自己保存的内容。
//   交互一律走 Haptics 封装 + SoundCenter.shared.tap()。
// ============================================================================

/// 提示词库单行。浅色 / 深色都跟随系统（Theme.display 动态字体 + 材质按钮）。
struct PromptRow: View {
    let preset: PromptPreset
    var isPinned: Bool = false
    /// 「插入」回调：把这条提示词交回调用方（试式调试页把它填进输入框）。
    /// 传 nil 时隐藏插入按钮（纯浏览场景）。
    var onInsert: ((PromptPreset) -> Void)? = nil

    /// 内容摘要：折叠换行，最多展示 2 行（原内容不动，只是展示摘要）
    private var summary: String {
        let collapsed = preset.content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed
    }

    /// 标题兜底：用户没填标题时给一个中性占位（不是提示词内容）
    private var titleText: String {
        let name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "未命名提示词" : name
    }

    /// 最近更新时间（相对时间，短格式）
    private var updatedText: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.localizedString(for: preset.updatedAt, relativeTo: Date())
    }

    private var tint: Color { isPinned ? Theme.warning : Theme.brandPurple }

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.sm) {
            leadingIcon
            textStack
            Spacer(minLength: Theme.Space.xs)
            actionStack
        }
        .padding(.vertical, 2)
    }

    // MARK: 左侧标识（置顶 / 普通）

    private var leadingIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                .fill(tint.opacity(0.18))
            Image(systemName: isPinned ? "pin.fill" : "text.bubble.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: 30, height: 30)
        .accessibilityLabel(isPinned ? "已置顶" : "提示词")
    }

    // MARK: 标题 + 摘要 + 标签 + 更新时间

    private var textStack: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Theme.Space.xs) {
                Text(titleText)
                    .font(Theme.display(.subheadline, weight: .semibold))
                    .lineLimit(1)
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.warning)
                }
            }

            if !summary.isEmpty {
                Text(summary)
                    .font(Theme.display(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            } else {
                Text("还没有内容，点进去补几句吧。")
                    .font(Theme.display(.caption))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            HStack(spacing: Theme.Space.xs) {
                ForEach(preset.tags, id: \.self) { tag in
                    TagChip(text: tag, color: Theme.brandCyan)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: Theme.Space.xs) {
                Image(systemName: "clock")
                    .font(.system(size: 8, weight: .bold))
                Text(updatedText)
                Text("·")
                Text("\(preset.content.count) 字")
            }
            .font(Theme.display(.caption2))
            .foregroundStyle(.tertiary)
        }
    }

    // MARK: 右侧动作（复制 / 插入）

    private var actionStack: some View {
        VStack(spacing: Theme.Space.xs) {
            copyButton
            if onInsert != nil {
                insertButton
            }
        }
    }

    private var copyButton: some View {
        Button {
            copyToPasteboard()
        } label: {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .background(.ultraThinMaterial, in: Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
        .disabled(summary.isEmpty)
        .opacity(summary.isEmpty ? 0.4 : 1)
        .accessibilityLabel("复制提示词内容")
    }

    private var insertButton: some View {
        Button {
            insert()
        } label: {
            Image(systemName: "arrow.up.forward.app")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.plain)
        .background(.ultraThinMaterial, in: Circle())
        .overlay(Circle().stroke(Theme.brandCyan.opacity(0.35), lineWidth: 1))
        .foregroundStyle(Theme.brandCyan)
        .accessibilityLabel("插入到输入框")
    }

    // MARK: 动作实现

    /// 复制内容到剪贴板（本机操作，不需要任何 entitlement）
    private func copyToPasteboard() {
        UIPasteboard.general.string = preset.content
        SoundCenter.shared.success()
        SoundCenter.shared.tap()
    }

    /// 插入：回调交给调用方（试式调试页把它填进输入框）
    private func insert() {
        SoundCenter.shared.tap()
        SoundCenter.shared.tap()
        onInsert?(preset)
    }
}

#Preview {
    NavigationStack {
        List {
            Section {
                PromptRow(
                    preset: PromptPreset(name: "示例条目", content: "这是我自己保存的提示词内容。", tags: ["写作", "润色"]),
                    isPinned: true,
                    onInsert: { _ in }
                )
                .listRowBackground(Color.clear)
                PromptRow(
                    preset: PromptPreset(name: "未命名", content: "", tags: []),
                    isPinned: false,
                    onInsert: nil
                )
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
    }
}