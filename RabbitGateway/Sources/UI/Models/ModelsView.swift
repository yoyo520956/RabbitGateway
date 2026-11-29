//
//  ModelsView.swift
//  RabbitGateway
//
//  模型管理 —— one-api 模型页（ability / 模型倍率 / 模型映射）的本地移植：
//   1. 模型总览：聚合全部「已启用」渠道的 models，得到 模型名 → 渠道 / 厂商 / 分组 / 倍率
//   2. 模型倍率：为单个模型单独指定倍率；未设置的模型按所在渠道的倍率计费
//   3. 模型映射：把请求里的模型名重定向到另一个名字（请求体会被重新构造）
//   4. 模型参数库（ModelCatalog）：总览行展示匹配到的「上下文 / 能力 / 价格」，
//      未收录时显示「未收录参数」；总览 SectionHeader 提供「自动补全倍率」，
//      按参数库为「未设置 / 仍为默认 1.0」的模型一键写入倍率。
//  数据全部来自本地 DataStore，无服务器、无登录。
//
//  【本轮 · iOS 规范化改造（HIG 原生范式）】
//  - 三个主列表（总览 / 倍率 / 映射）全部改为苹果原生范式：List + .listStyle(.insetGrouped)
//    + .scrollContentBackground(.hidden)，让品牌渐变背景透出；行背景统一
//    .listRowBackground(磨砂圆角) + .listRowInsets 控制行间距，不再手搓行。
//    统计磁贴 / SectionHeader 仍是 GlassCard 分区，只是放进原生 List 的 Section。
//  - 搜索换成系统原生：.searchable(placement: .navigationBarDrawer(displayMode: .always))。
//  - 下拉刷新：.refreshable —— 重新读 store（@Observable 会即时反映）并重算统计。
//  - 原生滑动操作：倍率 / 映射行 .swipeActions(edge: .trailing) 删除（role: .destructive）；
//    contextMenu 保留编辑 / 删除。
//  - 大标题：.navigationTitle + 默认 large 显示模式；删掉 .inline 与
//    .toolbarBackground(.hidden) 旧写法，NavigationStack 保留。
//  - 触觉反馈：行点选用 SoundCenter.shared.tap()，删除 SoundCenter.shared.warning()，
//    保存成功 SoundCenter.shared.success()。
//  - 动态字体：全部走 Theme.display(.textStyle) / Theme.mono(.textStyle)，不再写死字号。
//  - 编辑器 sheet 内部保持 ScrollView + GlassCard 表单，navigationTitle 同样走大标题
//    规范，保存 / 删除加触觉。
//

import SwiftUI
import Foundation

// MARK: - 模型页（总览 + 倍率 + 映射）

struct ModelsView: View {
    @Environment(DataStore.self) private var store

    @State private var keyword = ""
    @State private var editingRate: ModelRate?
    @State private var editingMapping: ModelMapping?

    // MARK: 参数库自动补全（一键写入倍率后的结果提示）

    @State private var showAutoFillAlert = false
    @State private var autoFillMessage = ""

    // MARK: 聚合用的视图模型

    /// 单个模型的聚合信息：同名模型可能被多个已启用渠道同时支持
    private struct OverviewItem: Identifiable {
        let model: String
        let channelCount: Int
        let vendors: [ChannelVendor]
        let groups: [String]
        let rate: Double
        let customRate: Bool     // true = 在 modelRates 里单独设置过
        var id: String { model }
    }

    /// 厂商标签色板（品牌亮色）：ChannelVendor.brandColor 里有近黑色，
    /// 直接贴在深色玻璃背景上会糊成一片，这里按厂商序号取品牌亮色保证可读性。
    private static let vendorTints: [Color] = [
        Theme.brandCyan, Theme.brandBlue, Theme.brandPurple,
        Theme.brandPink, Theme.brandMint, Theme.success,
        Theme.info, Theme.warning
    ]

    private func vendorTint(_ vendor: ChannelVendor) -> Color {
        let index = ChannelVendor.allCases.firstIndex(of: vendor) ?? 0
        return Self.vendorTints[index % Self.vendorTints.count]
    }

    private var trimmedKeyword: String { keyword.trimmingCharacters(in: .whitespaces) }

    /// 全部已启用渠道提供的模型名（去重、字典序）
    private var allModels: [String] {
        var names = Set<String>()
        for channel in store.data.channels where channel.enabled {
            for model in channel.models where !model.trimmingCharacters(in: .whitespaces).isEmpty {
                names.insert(model)
            }
        }
        return names.sorted()
    }

    /// 模型名 → [渠道] 映射 + 每行展示所需的厂商 / 分组 / 倍率
    private var overview: [OverviewItem] {
        var map: [String: [Channel]] = [:]
        for channel in store.data.channels where channel.enabled {
            let unique = Set(channel.models).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            for model in unique where map[model]?.contains(channel) != true {
                map[model, default: []].append(channel)
            }
        }
        let key = trimmedKeyword.lowercased()
        return map.keys.sorted().compactMap { model -> OverviewItem? in
            guard key.isEmpty || model.lowercased().contains(key) else { return nil }
            let channels = map[model] ?? []
            var vendors: [ChannelVendor] = []
            var groups: [String] = []
            for c in channels {
                if !vendors.contains(c.vendor) { vendors.append(c.vendor) }
                if !groups.contains(c.group) { groups.append(c.group) }
            }
            let custom = store.data.modelRates.first { $0.model == model }
            return OverviewItem(
                model: model,
                channelCount: channels.count,
                vendors: vendors,
                groups: groups,
                rate: custom?.rate ?? 1.0,
                customRate: custom != nil
            )
        }
    }

    private var rates: [ModelRate] { store.data.modelRates.sorted { $0.model < $1.model } }

    private var mappings: [ModelMapping] { store.data.modelMappings.sorted { $0.from < $1.from } }

    // MARK: 列表行的统一材质与间距（精致微调：行内 4 / 行间 8）

    /// 玻璃行背景：让品牌渐变从行里透出来，深浅色自动适配
    private var glassRowBackground: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            .fill(.ultraThinMaterial)
    }

    /// 行间距由 inset 控制（上下 4 留出呼吸，左右 8 与 insetGrouped 对齐）
    private var rowInsets: EdgeInsets {
        EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
    }

    // MARK: 页面主体

    var body: some View {
        NavigationStack {
            List {
                // 品牌头部：兔子标识 + 概览（大标题由导航栏承担）
                Section {
                    DashboardHeroHeader(title: "模型", subtitle: "模型总览 · 倍率 · 映射（one-api 模型管理）")
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: Theme.Space.xs, bottom: 0, trailing: Theme.Space.xs))
                }

                // 统计磁贴（GlassCard 分区）
                Section {
                    statRow
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: Theme.Space.sm, bottom: Theme.Space.xs, trailing: Theme.Space.sm))
                }

                // 模型总览（点一行即可为该模型设置倍率）
                Section {
                    if overview.isEmpty {
                        emptyOverview
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    } else {
                        ForEach(overview) { item in
                            overviewRow(item)
                                .listRowBackground(glassRowBackground)
                                .listRowInsets(rowInsets)
                                .listRowSeparator(.hidden)
                        }
                    }
                } header: {
                    SectionHeader(title: "模型总览", systemImage: "cpu", color: Theme.brandCyan) {
                        HStack(spacing: Theme.Space.sm) {
                            Text("\(overview.count) 个模型")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)

                            // 一键按参数库补全倍率（只补「未设置 / 仍为默认」的模型）
                            Button {
                                autoFillRates()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "wand.and.stars")
                                        .font(Theme.display(.caption, weight: .semibold))
                                    Text("自动补全倍率")
                                        .font(Theme.display(.caption2, weight: .semibold))
                                }
                                .foregroundStyle(overview.isEmpty ? Color.secondary : Theme.brandCyan)
                            }
                            .buttonStyle(.plain)
                            .disabled(overview.isEmpty)
                        }
                    }
                } footer: {
                    sectionFooter("参数库收录了主流模型的公开参数（上下文 / 能力 / 价格），未匹配到时显示「未收录参数」；点「自动补全倍率」按上下文长度与价格为未设置的模型写入倍率。")
                }

                // 模型倍率
                Section {
                    if rates.isEmpty {
                        emptyRates
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    } else {
                        ForEach(rates) { rate in
                            rateRow(rate)
                                .listRowBackground(glassRowBackground)
                                .listRowInsets(rowInsets)
                                .listRowSeparator(.hidden)
                                // 右滑：删除（destructive）
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        SoundCenter.shared.warning()
                                        store.deleteModelRate(id: rate.id)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                                // 长按：编辑 / 删除
                                .contextMenu {
                                    Button {
                                        SoundCenter.shared.tap()
                                        editingRate = rate
                                    } label: {
                                        Label("编辑", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        SoundCenter.shared.warning()
                                        store.deleteModelRate(id: rate.id)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                } header: {
                    SectionHeader(title: "模型倍率", systemImage: "percent", color: Theme.warning) {
                        Button {
                            SoundCenter.shared.tap()
                            editingRate = ModelRate(model: "", rate: 1.0, note: "")
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                    .font(Theme.display(.caption, weight: .semibold))
                                Text("新增")
                                    .font(Theme.display(.caption2, weight: .semibold))
                            }
                            .foregroundStyle(Theme.warning)
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    sectionFooter("为单个模型单独指定倍率；未设置的模型使用其所在渠道的倍率（Channel.modelRate）。")
                }

                // 模型映射
                Section {
                    if mappings.isEmpty {
                        emptyMappings
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    } else {
                        ForEach(mappings) { mapping in
                            mappingRow(mapping)
                                .listRowBackground(glassRowBackground)
                                .listRowInsets(rowInsets)
                                .listRowSeparator(.hidden)
                                // 右滑：删除（destructive）
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        SoundCenter.shared.warning()
                                        store.deleteModelMapping(id: mapping.id)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                                // 长按：编辑 / 删除
                                .contextMenu {
                                    Button {
                                        SoundCenter.shared.tap()
                                        editingMapping = mapping
                                    } label: {
                                        Label("编辑", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        SoundCenter.shared.warning()
                                        store.deleteModelMapping(id: mapping.id)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                } header: {
                    SectionHeader(title: "模型映射", systemImage: "arrow.left.and.right", color: Theme.brandPink) {
                        Button {
                            SoundCenter.shared.tap()
                            editingMapping = ModelMapping(from: "", to: "")
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                    .font(Theme.display(.caption, weight: .semibold))
                                Text("新增")
                                    .font(Theme.display(.caption2, weight: .semibold))
                            }
                            .foregroundStyle(Theme.brandPink)
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    sectionFooter("把请求里的模型名重定向到另一个名字（如 gpt-4 → deepseek-chat）。设置后请求体会被重新构造，非必要不设置。")
                }

                // 页脚
                Section {
                    footer
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                // 模型页刷新 = 重新读 store（@Observable 会即时反映）并重算统计
                SoundCenter.shared.tap()
                _ = store.stats()
            }
            // 系统原生搜索（导航栏抽屉样式，常驻显示）
            .searchable(
                text: $keyword,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索模型名，例如 gpt-4o"
            )
            // 参数库一键补全的结果提示
            .alert("倍率自动补全", isPresented: $showAutoFillAlert) {
                Button("好") { }
            } message: {
                Text(autoFillMessage)
            }
            .navigationTitle(Text(L10n.t("nav.models")))
            .sheet(item: $editingRate) { rate in
                ModelRateEditorView(rate: rate)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $editingMapping) { mapping in
                ModelMappingEditorView(mapping: mapping)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    // MARK: 参数库（ModelCatalog）

    /// 参数库参数行：`128K上下文 · 输出16K · 视觉·工具调用 · $2.50/$10.00 per M`；
    /// 未匹配到参数库时显示「未收录参数」。vendorHint 传该模型所在任一渠道的厂商名。
    @ViewBuilder
    private func specLine(model: String, vendorHint: String?) -> some View {
        if let spec = ModelCatalog.lookup(model: model, vendorHint: vendorHint) {
            Text(Self.specSummary(spec))
                .font(Theme.mono(.caption2))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            Text("未收录参数")
                .font(Theme.mono(.caption2))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    /// 参数文案：上下文 · 最大输出 · 能力 · 价格（per 1M tokens）
    private static func specSummary(_ spec: ModelSpec) -> String {
        var parts: [String] = []
        parts.append(spec.contextK > 0 ? "\(spec.contextK)K上下文" : "上下文未公布")
        if spec.maxOutputK > 0 { parts.append("输出\(spec.maxOutputK)K") }
        if !spec.capabilities.isEmpty {
            parts.append(spec.capabilities.map(\.rawValue).joined(separator: "·"))
        }
        if spec.inputPrice > 0 || spec.outputPrice > 0 {
            parts.append(String(format: "$%.2f/$%.2f per M", spec.inputPrice, spec.outputPrice))
        } else {
            parts.append("价格未公布")
        }
        return parts.joined(separator: " · ")
    }

    /// 参数库里的输入价 / 输出价（倍率表行旁小字）；未收录或价格为 0 时返回 nil
    private func priceText(model: String) -> String? {
        guard let spec = ModelCatalog.lookup(model: model) else { return nil }
        guard spec.inputPrice > 0 || spec.outputPrice > 0 else { return nil }
        return String(format: "$%.2f/$%.2f", spec.inputPrice, spec.outputPrice)
    }

    /// 一键补全倍率：遍历当前总览的模型，参数库匹配到的按
    /// `ModelCatalog.autoRate(spec, completionRatio:)` 计算倍率，
    /// 只为「modelRates 里没有该模型」或「rate == 1（默认）」的模型写入 / 更新，
    /// 备注统一写「参数库自动填入」；已单独设置过倍率的模型不覆盖。
    private func autoFillRates() {
        SoundCenter.shared.tap()
        var filled = 0
        let completionRatio = store.data.settings.completionRatio

        for item in overview {
            guard let spec = ModelCatalog.lookup(model: item.model, vendorHint: item.vendors.first?.rawValue) else { continue }
            let computed = ModelCatalog.autoRate(spec, completionRatio: completionRatio)
            // 算不出有效倍率时跳过；同时收敛到编辑器支持的 0 – 20 区间
            guard computed.isFinite, computed > 0 else { continue }
            let rate = min(max(computed, 0), 20)

            if let existing = store.data.modelRates.first(where: { $0.model == item.model }) {
                guard existing.rate == 1 else { continue }   // 已单独设置过，不覆盖
                var updated = existing
                updated.rate = rate
                updated.note = "参数库自动填入"
                store.upsertModelRate(updated)
            } else {
                store.upsertModelRate(ModelRate(model: item.model, rate: rate, note: "参数库自动填入"))
            }
            filled += 1
        }

        autoFillMessage = filled == 0
            ? "0 个模型已按参数库补全倍率：未匹配到参数库，或这些模型已单独设置过倍率。"
            : "\(filled) 个模型已按参数库补全倍率"
        showAutoFillAlert = true
        SoundCenter.shared.success()
    }

    // MARK: 统计小卡

    private var statRow: some View {
        HStack(spacing: Theme.Space.sm) {
            StatTile(title: "可用模型", value: "\(allModels.count)", systemImage: "cpu", tint: Theme.brandCyan)
            StatTile(title: "倍率设置", value: "\(store.data.modelRates.count)", systemImage: "percent", tint: Theme.warning)
            StatTile(title: "模型映射", value: "\(store.data.modelMappings.count)", systemImage: "arrow.left.and.right", tint: Theme.brandPink)
        }
    }

    // MARK: 分区说明（Section footer）

    private func sectionFooter(_ text: String) -> some View {
        Text(text)
            .font(Theme.display(.caption2))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Theme.Space.xs)
    }

    // MARK: 空状态

    @ViewBuilder
    private var emptyOverview: some View {
        if trimmedKeyword.isEmpty {
            EmptyStateView(
                systemImage: "server.rack",
                title: "还没有可用模型",
                message: "到「渠道」页添加并启用渠道、填写模型名称后，这里会自动聚合同名模型、厂商与倍率。"
            )
        } else {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: "没有匹配的模型",
                message: "换个关键词试试，模型名不区分大小写。"
            )
        }
    }

    private var emptyRates: some View {
        EmptyStateView(
            systemImage: "percent",
            title: "还没有倍率设置",
            message: "模型倍率参与计费：额度 = 分组倍率 × 模型倍率 × (提示 + 补全 × 补全倍率)。",
            action: { editingRate = ModelRate(model: "", rate: 1.0, note: "") },
            actionTitle: "新增倍率"
        )
    }

    private var emptyMappings: some View {
        EmptyStateView(
            systemImage: "arrow.left.and.right",
            title: "还没有模型映射",
            message: "映射在请求进入渠道选择前生效，可把任意模型名改写到本机已有的模型上。",
            action: { editingMapping = ModelMapping(from: "", to: "") },
            actionTitle: "新增映射"
        )
    }

    // MARK: 模型总览行

    /// 总览单行：模型名（等宽粗体）+ 当前倍率 / 参数库参数 / 厂商标签 / 渠道数与分组。
    /// 点按即打开该模型的倍率编辑（已设置过则编辑现有条目）。
    private func overviewRow(_ item: OverviewItem) -> some View {
        HStack(spacing: Theme.Space.sm) {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                HStack(spacing: Theme.Space.xs) {
                    Text(item.model)
                        .font(Theme.mono(.subheadline, weight: .bold))
                        .lineLimit(1)
                    Spacer(minLength: Theme.Space.xs)
                    // 来自 modelRates 的匹配值；未单独设置时默认 1.0（用渠道倍率计费）
                    TagChip(
                        text: String(format: "%.1f×", item.rate),
                        color: item.customRate ? Theme.warning : Theme.brandBlue
                    )
                }

                // 参数库匹配到的详细参数（未收录时显示「未收录参数」）
                specLine(model: item.model, vendorHint: item.vendors.first?.rawValue)

                HStack(spacing: Theme.Space.xs) {
                    ForEach(Array(item.vendors.prefix(3)), id: \.rawValue) { vendor in
                        TagChip(text: vendor.rawValue, color: vendorTint(vendor))
                    }
                    if item.vendors.count > 3 {
                        TagChip(text: "+\(item.vendors.count - 3)", color: Theme.brandBlue)
                    }
                }

                HStack(spacing: Theme.Space.xs) {
                    Image(systemName: "server.rack")
                    Text("\(item.channelCount) 个渠道")
                    Text("·")
                    Image(systemName: "square.stack.3d.up")
                    Text(item.groups.isEmpty ? "无分组" : item.groups.joined(separator: " / "))
                        .lineLimit(1)
                }
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            }

            Image(systemName: "chevron.right")
                .font(Theme.display(.caption, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(Theme.Space.md)
        .contentShape(Rectangle())
        .onTapGesture {
            SoundCenter.shared.tap()
            if let existing = store.data.modelRates.first(where: { $0.model == item.model }) {
                editingRate = existing
            } else {
                editingRate = ModelRate(model: item.model, rate: 1.0, note: "")
            }
        }
    }

    // MARK: 模型倍率行

    private func rateRow(_ rate: ModelRate) -> some View {
        HStack(spacing: Theme.Space.md) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                    .fill(Theme.warning.opacity(0.18))
                Image(systemName: "percent")
                    .font(Theme.display(.footnote, weight: .semibold))
                    .foregroundStyle(Theme.warning)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                // 模型名 + 参数库里的输入价 / 输出价（未收录时不显示）
                HStack(spacing: Theme.Space.xs) {
                    Text(rate.model)
                        .font(Theme.mono(.subheadline, weight: .bold))
                        .lineLimit(1)
                    if let price = priceText(model: rate.model) {
                        Text(price)
                            .font(Theme.mono(.caption2))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if !rate.note.isEmpty {
                    Text(rate.note)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: Theme.Space.xs)

            Text(String(format: "%.1f×", rate.rate))
                .font(Theme.mono(.subheadline, weight: .bold))
                .foregroundStyle(Theme.warning)

            Image(systemName: "chevron.right")
                .font(Theme.display(.caption, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(Theme.Space.md)
        .contentShape(Rectangle())
        .onTapGesture {
            SoundCenter.shared.tap()
            editingRate = rate
        }
    }

    // MARK: 模型映射行

    private func mappingRow(_ mapping: ModelMapping) -> some View {
        HStack(spacing: Theme.Space.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                    .fill(Theme.brandPink.opacity(0.18))
                Image(systemName: "arrow.left.and.right")
                    .font(Theme.display(.footnote, weight: .semibold))
                    .foregroundStyle(Theme.brandPink)
            }
            .frame(width: 34, height: 34)

            HStack(spacing: Theme.Space.xs) {
                Text(mapping.from)
                    .font(Theme.mono(.subheadline, weight: .bold))
                    .lineLimit(1)
                Image(systemName: "arrow.right")
                    .font(Theme.display(.caption, weight: .semibold))
                    .foregroundStyle(Theme.brandPink)
                Text(mapping.to)
                    .font(Theme.mono(.subheadline, weight: .bold))
                    .foregroundStyle(Theme.brandPink)
                    .lineLimit(1)
            }

            Spacer(minLength: Theme.Space.xs)

            Image(systemName: "chevron.right")
                .font(Theme.display(.caption, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(Theme.Space.md)
        .contentShape(Rectangle())
        .onTapGesture {
            SoundCenter.shared.tap()
            editingMapping = mapping
        }
    }

    // MARK: 页脚

    private var footer: some View {
        Text("额度 = 分组倍率 × 模型倍率 × (提示 + 补全 × 补全倍率) · one-api 模型倍率 / 模型映射本地移植")
            .font(Theme.display(.caption2))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, Theme.Space.sm)
    }
}

// MARK: - 模型倍率编辑器（新增 / 编辑）

struct ModelRateEditorView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var draft: ModelRate

    private var isNew: Bool { !store.data.modelRates.contains { $0.id == draft.id } }
    private var canSave: Bool { !draft.model.trimmingCharacters(in: .whitespaces).isEmpty }

    init(rate: ModelRate) {
        _draft = State(initialValue: rate)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            SectionHeader(title: isNew ? "新增倍率" : "编辑倍率", systemImage: "percent", color: Theme.warning)

                            formRow(title: "模型名") {
                                TextField("例如：gpt-4o-mini", text: $draft.model)
                                    .font(Theme.mono(.subheadline))
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                            }

                            formRow(title: "倍率（0 – 20，步进 0.1）") {
                                Stepper(value: $draft.rate, in: 0 ... 20, step: 0.1) {
                                    Text("\(String(format: "%.1f", draft.rate))×")
                                        .font(Theme.mono(.subheadline, weight: .bold))
                                        .foregroundStyle(Theme.warning)
                                }
                            }

                            formRow(title: "备注") {
                                TextField("可选，例如：按量计费 0.5 倍", text: $draft.note)
                                    .font(Theme.display(.caption))
                                    .autocorrectionDisabled()
                            }

                            Text("未单独设置倍率的模型，使用其所在渠道的倍率（渠道编辑器里的「渠道倍率」）计费。")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(spacing: Theme.Space.sm) {
                        Button { save() } label: {
                            Text(isNew ? "创建倍率" : "保存修改")
                                .font(Theme.display(.headline))
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!canSave)

                        if !isNew {
                            Button(role: .destructive) {
                                SoundCenter.shared.warning()
                                store.deleteModelRate(id: draft.id)
                                dismiss()
                            } label: {
                                Text("删除倍率")
                                    .font(Theme.display(.subheadline))
                                    .foregroundStyle(Theme.danger)
                            }
                        }
                    }
                }
                .padding(Theme.Space.lg)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            // 大标题规范：sheet 标题同样走 large 显示模式
            .navigationTitle(isNew ? "新增模型倍率" : "编辑模型倍率")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .font(Theme.display(.subheadline))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .font(Theme.display(.subheadline, weight: .semibold))
                        .disabled(!canSave)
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

    private func save() {
        var r = draft
        r.model = r.model.trimmingCharacters(in: .whitespaces)
        r.note = r.note.trimmingCharacters(in: .whitespaces)
        // one-api 约束：一个模型只允许一条倍率；同模型时合并到已有条目
        if let existing = store.data.modelRates.first(where: { $0.model == r.model && $0.id != r.id }) {
            r.id = existing.id
        }
        store.upsertModelRate(r)
        // 保存成功：系统成功触觉确认
        SoundCenter.shared.success()
        dismiss()
    }
}

// MARK: - 模型映射编辑器（新增 / 编辑）

struct ModelMappingEditorView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var draft: ModelMapping

    private var isNew: Bool { !store.data.modelMappings.contains { $0.id == draft.id } }
    private var canSave: Bool {
        !draft.from.trimmingCharacters(in: .whitespaces).isEmpty
            && !draft.to.trimmingCharacters(in: .whitespaces).isEmpty
    }

    init(mapping: ModelMapping) {
        _draft = State(initialValue: mapping)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    GlassCard {
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            SectionHeader(title: isNew ? "新增映射" : "编辑映射", systemImage: "arrow.left.and.right", color: Theme.brandPink)

                            formRow(title: "请求模型名（from）") {
                                TextField("例如：gpt-4", text: $draft.from)
                                    .font(Theme.mono(.subheadline))
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                            }

                            HStack {
                                Spacer()
                                Image(systemName: "arrow.down")
                                    .font(Theme.display(.footnote, weight: .semibold))
                                    .foregroundStyle(Theme.brandPink)
                            }

                            formRow(title: "重定向到（to）") {
                                TextField("例如：deepseek-chat", text: $draft.to)
                                    .font(Theme.mono(.subheadline))
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                            }

                            Text("设置后请求体会被重新构造，非必要不设置。")
                                .font(Theme.display(.caption2))
                                .foregroundStyle(Theme.warning)
                        }
                    }

                    VStack(spacing: Theme.Space.sm) {
                        Button { save() } label: {
                            Text(isNew ? "创建映射" : "保存修改")
                                .font(Theme.display(.headline))
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!canSave)

                        if !isNew {
                            Button(role: .destructive) {
                                SoundCenter.shared.warning()
                                store.deleteModelMapping(id: draft.id)
                                dismiss()
                            } label: {
                                Text("删除映射")
                                    .font(Theme.display(.subheadline))
                                    .foregroundStyle(Theme.danger)
                            }
                        }
                    }
                }
                .padding(Theme.Space.lg)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            // 大标题规范：sheet 标题同样走 large 显示模式
            .navigationTitle(isNew ? "新增模型映射" : "编辑模型映射")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .font(Theme.display(.subheadline))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .font(Theme.display(.subheadline, weight: .semibold))
                        .disabled(!canSave)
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

    private func save() {
        var m = draft
        m.from = m.from.trimmingCharacters(in: .whitespaces)
        m.to = m.to.trimmingCharacters(in: .whitespaces)
        // one-api 约束：同一个 from 只保留一条映射；同 from 时合并到已有条目
        if let existing = store.data.modelMappings.first(where: { $0.from == m.from && $0.id != m.id }) {
            m.id = existing.id
        }
        store.upsertModelMapping(m)
        // 保存成功：系统成功触觉确认
        SoundCenter.shared.success()
        dismiss()
    }
}

// MARK: - 预览

#Preview {
    NavigationStack {
        ModelsView()
            .environment(DataStore())
    }
}