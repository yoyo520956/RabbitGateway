import SwiftUI

// ============================================================================
// 渠道批量导入（对应 one-api「批量创建渠道」）
// 每行一条渠道，竖线分隔，后两段可省略：
//   名称 | API Key | Base URL | 模型1,模型2
// 省略 Base URL 时用所选厂商的默认地址；省略模型时留空（创建后可补）。
// 只粘贴 Key（每行一个）也能直接批量建渠道。
// ============================================================================

struct ChannelBatchImportSheet: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var vendor: ChannelVendor = .custom
    @State private var group: String = "default"
    @State private var text = ""

    /// 解析结果：(名称, Key, BaseURL, [模型], 是否合法)
    private struct ParsedLine: Identifiable {
        let id = UUID()
        var name: String
        var key: String
        var baseURL: String
        var models: [String]
        var valid: Bool { !key.trimmingCharacters(in: .whitespaces).isEmpty }

        var summary: String {
            var parts = [key.count > 12 ? String(key.prefix(6)) + "…" + String(key.suffix(4)) : key]
            if !baseURL.isEmpty { parts.append(baseURL) }
            if !models.isEmpty { parts.append(models.joined(separator: ", ")) }
            return parts.joined(separator: " · ")
        }
    }

    private var parsed: [ParsedLine] {
        text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { line in
                let fields = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                let name = fields.count > 0 ? String(fields[0]) : ""
                let key = fields.count > 1 ? String(fields[1]) : String(fields[0])
                let base = fields.count > 2 && !fields[2].isEmpty ? String(fields[2]) : vendor.defaultBaseURL
                let models: [String] = fields.count > 3
                    ? String(fields[3])
                        .split(separator: ",")
                        .map { String($0).trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    : []
                return ParsedLine(name: name, key: key, baseURL: base, models: models)
            }
    }

    private var validCount: Int { parsed.filter(\.valid).count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    // 格式说明
                    GlassCard(tint: Theme.brandCyan) {
                        VStack(alignment: .leading, spacing: Theme.Space.sm) {
                            SectionHeader(title: "粘贴格式", systemImage: "text.insert", color: Theme.brandCyan)
                            Text("每行一条，竖线分隔：")
                                .font(Theme.display(.caption))
                                .foregroundStyle(.secondary)
                            Text("名称 | API Key | Base URL | 模型1,模型2")
                                .font(Theme.mono(.caption))
                                .padding(Theme.Space.xs)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .glassRow(cornerRadius: Theme.Radius.chip)
                            Text("Base URL 省略 = 用厂商默认地址；模型省略 = 留空待补；\n只贴 Key（每行一个）也能直接导入。以 # 开头的行会被忽略。")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }
                    }

                    // 默认厂商与分组
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            SectionHeader(title: "默认设置", systemImage: "slider.horizontal.3", color: Theme.brandBlue)
                            formRow(title: "厂商（未填 Base URL 时使用）") {
                                Menu {
                                    ForEach(ChannelVendor.allCases) { item in
                                        Button {
                                            vendor = item
                                        } label: {
                                            if vendor == item {
                                                Label(item.rawValue, systemImage: "checkmark")
                                            } else {
                                                Text(item.rawValue)
                                            }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: Theme.Space.sm) {
                                        Image(systemName: vendor.symbol)
                                            .foregroundStyle(vendor.brandColor)
                                        Text(vendor.rawValue)
                                            .font(Theme.display(.subheadline, weight: .medium))
                                        Spacer()
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            formRow(title: "分组") {
                                Menu {
                                    ForEach(store.data.groups, id: \.id) { item in
                                        Button {
                                            group = item.name
                                        } label: {
                                            if group == item.name {
                                                Label(item.name, systemImage: "checkmark")
                                            } else {
                                                Text(item.name)
                                            }
                                        }
                                    }
                                } label: {
                                    HStack {
                                        Text(group)
                                            .font(Theme.display(.subheadline, weight: .medium))
                                        Spacer()
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }

                    // 粘贴区
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            SectionHeader(title: "渠道列表", systemImage: "list.bullet.rectangle", color: Theme.brandPurple) {
                                Text("\(validCount) 条可导入")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                            }
                            TextEditor(text: $text)
                                .font(Theme.mono(.caption))
                                .frame(minHeight: 140)
                                .padding(Theme.Space.xs)
                                .glassRow(cornerRadius: Theme.Radius.control)
                                .scrollContentBackground(.hidden)
                            if parsed.isEmpty {
                                Text("还没有内容。把 Key 粘进来试试。")
                                    .font(Theme.display(.caption2))
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(parsed) { line in
                                    HStack(spacing: Theme.Space.xs) {
                                        Image(systemName: line.valid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(line.valid ? Theme.success : Theme.danger)
                                        Text(line.name.isEmpty ? "未命名渠道" : line.name)
                                            .font(Theme.display(.caption, weight: .medium))
                                            .lineLimit(1)
                                        Text(line.summary)
                                            .font(Theme.mono(.caption2))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        }
                    }

                    Button {
                        importAll()
                    } label: {
                        Text(validCount > 0 ? "导入 \(validCount) 个渠道" : "没有可导入的渠道")
                            .font(Theme.display(.headline))
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(validCount == 0)
                }
                .padding(Theme.Space.lg)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("批量导入渠道")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .font(Theme.display(.subheadline))
                }
            }
        }
    }

    private func formRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func importAll() {
        var created = 0
        for line in parsed where line.valid {
            var name = line.name
            if name.isEmpty { name = "\(vendor.rawValue) 批量 \(created + 1)" }
            let channel = Channel(
                name: name,
                vendor: vendor,
                baseURL: line.baseURL,
                keys: [ChannelKey(value: line.key)],
                models: line.models,
                group: group
            )
            store.upsertChannel(channel)
            created += 1
        }
        (created > 0 ? SoundCenter.shared.success() : SoundCenter.shared.failure())
        dismiss()
    }
}

#Preview {
    ChannelBatchImportSheet()
        .environment(DataStore())
}