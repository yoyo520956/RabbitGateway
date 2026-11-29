import SwiftUI

// ============================================================================
// 模型广场：浏览内置「模型参数库」（市面公开模型参数全部收录），
// 可按能力 / 厂商 / 免费筛选，查看上下文、输出上限、公开价格，
// 一键把模型加入某个渠道，或按参数库价格补全模型倍率。
// ============================================================================

struct ModelSquareView: View {
    @Environment(DataStore.self) private var store
    @State private var keyword = ""
    @State private var capability: ModelCapability?
    @State private var onlyFree = false
    @State private var adding: ModelSpec?

    private enum SquareFilter: String, CaseIterable, Identifiable {
        case all = "全部", free = "免费", chat = "对话", vision = "视觉",
             image = "绘图", thinking = "推理", embedding = "向量"
        var id: String { rawValue }
    }

    @State private var filter: SquareFilter = .all

    private var specs: [ModelSpec] {
        var list = ModelCatalog.all
        if !keyword.trimmingCharacters(in: .whitespaces).isEmpty {
            let k = keyword.lowercased()
            list = list.filter {
                $0.model.lowercased().contains(k)
                    || $0.vendor.lowercased().contains(k)
                    || $0.aliases.contains { $0.lowercased().contains(k) }
            }
        }
        switch filter {
        case .all: break
        case .free: list = list.filter { $0.inputPrice <= 0 && $0.outputPrice <= 0 }
        case .chat: list = list.filter { $0.capabilities.contains(.chat) }
        case .vision: list = list.filter { $0.capabilities.contains(.vision) }
        case .image: list = list.filter { $0.capabilities.contains(.image) }
        case .thinking: list = list.filter { $0.capabilities.contains(.thinking) }
        case .embedding: list = list.filter { $0.capabilities.contains(.embedding) }
        }
        return list.sorted { $0.model < $1.model }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: Theme.Space.lg) {
                        miniStat(title: "收录模型", value: "\(ModelCatalog.all.count)", tint: Theme.brandBlue)
                        miniStat(title: "免费 / 未标价", value: "\(ModelCatalog.all.filter { $0.inputPrice <= 0 && $0.outputPrice <= 0 }.count)", tint: Theme.success)
                        miniStat(title: "当前结果", value: "\(specs.count)", tint: Theme.brandCyan)
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                    .listRowBackground(
                        RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(.ultraThinMaterial)
                    )
                } footer: {
                    Text("参数来自各厂商官方公开文档；标价为「输入 / 输出」美元每百万 Token，0 表示免费或未公布。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Theme.Space.xs) {
                            ForEach(SquareFilter.allCases) { item in
                                Button {
                                    filter = item
                                    SoundCenter.shared.select()
                                } label: {
                                    Text(item.rawValue)
                                        .font(Theme.display(.caption, weight: filter == item ? .semibold : .regular))
                                        .padding(.horizontal, Theme.Space.sm)
                                        .padding(.vertical, 6)
                                        .background(
                                            Capsule().fill(filter == item ? AnyShapeStyle(Theme.brandGradient) : AnyShapeStyle(.ultraThinMaterial))
                                        )
                                        .foregroundStyle(filter == item ? Color.white : Color.primary)
                                        .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, Theme.Space.xs)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                Section {
                    if specs.isEmpty {
                        EmptyStateView(systemImage: "magnifyingglass", title: "没有匹配的模型", message: "换个关键字或筛选条件试试。")
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(specs) { spec in
                            specRow(spec)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索模型 / 厂商 / 别名")
            .navigationTitle(L10nText("nav.models"))
            .toolbarBackground(.hidden, for: .navigationBar)
            .sheet(item: $adding) { spec in
                ModelSquareDetailSheet(spec: spec)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private func miniStat(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(Theme.display(.headline, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(tint)
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func specRow(_ spec: ModelSpec) -> some View {
        Button {
            adding = spec
            SoundCenter.shared.tap()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Theme.Space.xs) {
                    Text(spec.model)
                        .font(Theme.mono(.subheadline, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: Theme.Space.xs)
                    Text(priceText(spec))
                        .font(Theme.mono(.caption2))
                        .foregroundStyle(spec.inputPrice <= 0 && spec.outputPrice <= 0 ? Theme.success : Theme.secondary)
                }
                HStack(spacing: Theme.Space.xs) {
                    TagChip(text: spec.vendor, color: Theme.brandBlue)
                    if spec.contextK > 0 {
                        TagChip(text: "\(spec.contextK)K", color: Theme.brandPurple)
                    }
                    ForEach(spec.capabilities.prefix(3), id: \.self) { cap in
                        TagChip(text: cap.rawValue, color: Theme.brandMint)
                    }
                    if spec.capabilities.count > 3 {
                        TagChip(text: "+\(spec.capabilities.count - 3)", color: Theme.brandMint)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
        .listRowBackground(
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(.ultraThinMaterial)
        )
        .listRowSeparator(.hidden)
    }

    private func priceText(_ spec: ModelSpec) -> String {
        if spec.inputPrice <= 0 && spec.outputPrice <= 0 { return "免费 / 未标价" }
        return "$\(fmt(spec.inputPrice)) / $\(fmt(spec.outputPrice)) 每 M"
    }

    private func fmt(_ v: Double) -> String {
        v == v.rounded() ? String(format: "%.2f", v) : String(format: "%.3f", v)
    }
}

/// 模型详情与动作：加入渠道 / 按参数库补倍率
struct ModelSquareDetailSheet: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let spec: ModelSpec
    @State private var pickedChannel: UUID?

    private var channels: [Channel] { store.data.channels }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        Text(spec.model)
                            .font(Theme.mono(.headline, weight: .bold))
                        HStack(spacing: Theme.Space.xs) {
                            TagChip(text: spec.vendor, color: Theme.brandBlue)
                            ForEach(spec.capabilities, id: \.self) { cap in
                                TagChip(text: cap.rawValue, color: Theme.brandMint)
                            }
                        }
                        Text("上下文 \(spec.contextK > 0 ? "\(spec.contextK)K" : "未公布") · 最大输出 \(spec.maxOutputK > 0 ? "\(spec.maxOutputK)K" : "未公布")")
                            .font(Theme.mono(.caption))
                            .foregroundStyle(.secondary)
                        Text("价格：输入 $\(spec.inputPrice) / 输出 $\(spec.outputPrice) 每百万 Token")
                            .font(Theme.mono(.caption))
                            .foregroundStyle(.secondary)
                        if let note = spec.note, !note.isEmpty {
                            Text(note)
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.tertiary)
                        }
                        if !spec.aliases.isEmpty {
                            Text("别名：\(spec.aliases.joined(separator: "、"))")
                                .font(Theme.mono(.caption2))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                Section {
                    if channels.isEmpty {
                        Text("还没有渠道。请先到「渠道」页添加渠道，再把模型加进来。")
                            .font(Theme.display(.caption))
                            .foregroundStyle(.secondary)
                    } else {
                        Picker("加入渠道", selection: $pickedChannel) {
                            Text("请选择渠道").tag(UUID?.none)
                            ForEach(channels, id: \.id) { channel in
                                Text("\(channel.name.isEmpty ? channel.vendor.rawValue : channel.name)（\(channel.models.contains(spec.model) ? "已包含" : "未包含")）")
                                    .tag(UUID?.some(channel.id))
                            }
                        }
                        Button {
                            addToChannel()
                        } label: {
                            Text("把该模型加入所选渠道")
                                .font(Theme.display(.subheadline, weight: .medium))
                        }
                        .buttonStyle(PrimaryButtonStyle(compact: true))
                        .disabled(pickedChannel == nil)

                        Button {
                            fillRate()
                        } label: {
                            Text("按参数库价格补全该模型倍率")
                                .font(Theme.display(.subheadline, weight: .medium))
                        }
                        .buttonStyle(GlassButtonStyle(compact: true))
                    }
                } footer: {
                    Text("加入后即可在「试式调试」选择该模型；倍率按官方价格折算（rate 1 ≈ $2 / 1M Token）。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .navigationTitle("模型详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func addToChannel() {
        guard let id = pickedChannel, let channel = store.channel(id: id) else { return }
        guard !channel.models.contains(spec.model) else { return }
        var updated = channel
        updated.models.append(spec.model)
        updated.updatedAt = Date()
        store.upsertChannel(updated)
        SoundCenter.shared.success()
        dismiss()
    }

    private func fillRate() {
        let rate = ModelCatalog.autoRate(spec, completionRatio: store.data.settings.completionRatio)
        store.upsertModelRate(ModelRate(model: spec.model, rate: rate, note: "参数库自动填入"))
        SoundCenter.shared.success()
        dismiss()
    }
}

#Preview {
    NavigationStack {
        ModelSquareView()
            .environment(DataStore())
    }
}