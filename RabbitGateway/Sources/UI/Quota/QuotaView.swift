//
//  QuotaView.swift
//  RabbitGateway
//
//  额度页 —— one-api「查看额度明细（额度流水）+ 兑换码管理 + 兑换」的 iPhone 本地移植。
//  本地单账户（无登录、无服务器）：剩余额度大数字 / 总额度 / 已用额度 / 使用率 / 流水按类型筛选与搜索 /
//  兑换码批量生成、分享、复制、输入兑换码立即入账。所有数据都来自 DataStore，只保存在本机。
//
//  本轮 · iOS 规范化改造（苹果官方审美 / HIG 原生范式）：
//  1) 整页改为 NavigationStack + List：.listStyle(.insetGrouped) + .scrollContentBackground(.hidden)，
//     让 OceanBackground 透出来；页面标题用大标题「额度」（删掉 .inline 覆盖）。
//  2) 流水 / 兑换码列表行全部换成苹果原生范式：自制 .listRowInsets 精致间距 + .listRowBackground(
//     RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(.ultraThinMaterial))，
//     并隐藏系统分隔线；账户卡 / 统计磁贴 / 兑换码生成区 / 兑换区继续用 GlassCard 分区（行背景透明、
//     自成一张悬浮卡，与材质行外侧留白对齐）。
//  3) 流水筛选 chips 保留；搜索改用系统 .searchable（不再自绘搜索框）。
//  4) 兑换码行新增系统 .swipeActions(edge: .trailing) 复制（删除兑换码暂无 store API，不新增删除逻辑），
//     另有行内「复制」按钮；兑换成功 / 失败、生成、点按流水行分别接入 SoundCenter 对应语义反馈。
//  5) 字体只用 Theme.display / Theme.mono（基于 textStyle 的动态字体），不写死字号；
//     浅色 / 深色都只用语义色与自适应材质（渐变按钮上的白字除外），不写死白字。
//

import SwiftUI
import UIKit

// MARK: - Alert 载体

/// 生成成功 / 兑换成功 / 失败共用的 alert（由额度页统一弹出）
struct QuotaAlert: Identifiable {
    var id = UUID()
    var title: String
    var message: String
    var success = false
}

// MARK: - 额度页（列表容器）

/// 额度明细 + 兑换码管理：账户卡、统计磁贴、流水（类型筛选 + 搜索）、
/// 兑换码生成 / 分享 / 复制（系统滑行）/ 兑换入账。
struct QuotaView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @State private var kindFilter: LedgerFilter = .all
    @State private var searchText = ""
    @State private var alert: QuotaAlert?

    /// 流水类型筛选（对应 one-api 额度明细的类型维度）
    private enum LedgerFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case consume = "消耗"
        case redeem = "兑换"
        case initial = "初始"
        case refund = "返还"

        var id: String { rawValue }

        var systemImage: String {
            switch self {
            case .all: return "tray.full.fill"
            case .consume: return "arrow.down.circle.fill"
            case .redeem: return "gift.fill"
            case .initial: return "sparkles"
            case .refund: return "arrow.uturn.backward.circle.fill"
            }
        }

        /// nil = 不过滤
        var kind: LedgerKind? {
            switch self {
            case .all: return nil
            case .consume: return .consume
            case .redeem: return .redeem
            case .initial: return .initial
            case .refund: return .refund
            }
        }
    }

    // MARK: 数据

    private var settings: Settings { store.data.settings }
    private var account: Account { store.data.account }
    private var inUSD: Bool { settings.quotaInUSD }

    /// 流水（新的在前；先按类型筛选，再按关键字搜索 渠道 / 模型 / 令牌 / 备注）
    private var entries: [QuotaLedgerEntry] {
        var list = store.data.ledger
        if let kind = kindFilter.kind {
            list = list.filter { $0.kind == kind }
        }
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !keyword.isEmpty {
            list = list.filter { entry in
                let haystack = [entry.channelName, entry.model, entry.tokenName, entry.note]
                    .compactMap { $0 }
                    .joined(separator: " ")
                return haystack.localizedCaseInsensitiveContains(keyword)
            }
        }
        return list
    }

    /// 从本地流水汇总：isIncome = 只算入账 / 只算消耗；sameMonthOnly = 只算本月
    private func ledgerTotal(isIncome: Bool, sameMonthOnly: Bool) -> Double {
        var total = 0.0
        let calendar = Calendar.current
        let now = Date()
        for entry in store.data.ledger {
            guard entry.kind.isIncome == isIncome else { continue }
            if sameMonthOnly, !calendar.isDate(entry.date, equalTo: now, toGranularity: .month) { continue }
            total += abs(entry.amount)
        }
        return total
    }

    /// 累计条数（调用消耗条数，one-api 日志条数的本地口径）
    private var callCount: Int {
        store.data.ledger.reduce(0) { $1.kind == .consume ? $0 + 1 : $0 }
    }

    private var usedRatio: CGFloat {
        guard account.quota > 0 else { return 0 }
        return CGFloat(min(1, max(0, account.usedQuota / account.quota)))
    }

    // MARK: 页面

    var body: some View {
        NavigationStack {
            List {
                heroSection
                accountSection
                statsSection
                ledgerSection
                // 兑换码三个分区（生成 / 列表 / 兑换）以 Section 形式直接嵌进本列表
                RedemptionCodesView(alert: $alert)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(Text(L10n.t("nav.quota")))
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(.hidden, for: .navigationBar)
            // 流水搜索：系统 .searchable，不再自绘搜索框
            .searchable(text: $searchText, prompt: "搜索渠道 / 模型 / 令牌 / 备注")
            .alert(item: $alert) { item in
                Alert(
                    title: Text(item.title),
                    message: Text(item.message),
                    dismissButton: .default(Text("好"))
                )
            }
        }
    }

    // MARK: - 分区（账户卡 / 统计磁贴 / 流水 自成一区，间距由行修饰器统一控制）

    private var heroSection: some View {
        Section {
            DashboardHeroHeader(title: "额度明细", subtitle: "本地单账户 · 流水 / 兑换码 / 兑换入账")
                .plainListRow()
        }
    }

    private var accountSection: some View {
        Section {
            accountCard
                .plainListRow()
        }
    }

    private var statsSection: some View {
        Section {
            statsGrid
                .plainListRow()
        }
    }

    private var ledgerSection: some View {
        Section {
            SectionHeader(title: "额度流水", systemImage: "list.bullet.rectangle.portrait.fill", color: Theme.brandBlue) {
                Text("\(entries.count) 条")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
            .plainListRow()

            filterChips
                .plainListRow()

            if entries.isEmpty {
                ledgerEmptyState
                    .plainListRow()
            } else {
                ForEach(entries) { entry in
                    ledgerRow(entry)
                }
            }
        }
    }

    // MARK: 账户卡

    private var accountCard: some View {
        GlassCard(padding: Theme.Space.lg, tint: Theme.brandPurple) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "本地账户", systemImage: "dollarsign.circle.fill", color: Theme.success) {
                    StatusPill(text: inUSD ? "美元计费" : "额度计数", color: Theme.brandCyan)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("剩余额度")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                    Text(Theme.formatQuota(account.remainQuota, inUSD: inUSD))
                        .font(Theme.display(.largeTitle, weight: .bold))
                        .foregroundStyle(.primary)
                        .minimumScaleFactor(0.6)
                    Text(inUSD
                         ? "≈ \(Theme.formatQuota(account.remainQuota, inUSD: false)) 额度点"
                         : "≈ \(Theme.formatQuota(account.remainQuota, inUSD: true)) 美元")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: Theme.Space.lg) {
                    quotaBlock(title: "总额度", value: Theme.formatQuota(account.quota, inUSD: inUSD), tint: .primary)
                    quotaBlock(title: "已用额度", value: Theme.formatQuota(account.usedQuota, inUSD: inUSD), tint: Theme.danger)
                    quotaBlock(title: "使用率", value: "\(Int(usedRatio * 100))%", tint: Theme.brandCyan)
                    Spacer(minLength: 0)
                }

                // 使用率进度条（轨道用语义色，浅色 / 深色都清晰）
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.12))
                        Capsule()
                            .fill(Theme.brandGradient)
                            .frame(width: max(6, geo.size.width * usedRatio))
                    }
                    .frame(height: 8)
                }
                .frame(height: 8)
                .animation(.easeInOut(duration: 0.4), value: usedRatio)
            }
        }
    }

    private func quotaBlock(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            Text(value)
                .font(Theme.mono(.subheadline, weight: .semibold))
                .foregroundStyle(tint)
        }
    }

    // MARK: 统计磁贴（本月消耗 / 本月入账 / 累计条数 / 累计消耗，全部来自本地流水）

    private var statsGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: Theme.Space.sm),
                GridItem(.flexible(), spacing: Theme.Space.sm)
            ],
            spacing: Theme.Space.sm
        ) {
            StatTile(
                title: "本月消耗",
                value: Theme.formatQuota(ledgerTotal(isIncome: false, sameMonthOnly: true), inUSD: inUSD),
                systemImage: "calendar.badge.clock",
                tint: Theme.danger
            )
            StatTile(
                title: "本月入账",
                value: Theme.formatQuota(ledgerTotal(isIncome: true, sameMonthOnly: true), inUSD: inUSD),
                systemImage: "arrow.down.circle.fill",
                tint: Theme.success
            )
            StatTile(
                title: "累计条数",
                value: "\(callCount)",
                systemImage: "number",
                tint: Theme.info
            )
            StatTile(
                title: "累计消耗",
                value: Theme.formatQuota(ledgerTotal(isIncome: false, sameMonthOnly: false), inUSD: inUSD),
                systemImage: "flame.fill",
                tint: Theme.warning
            )
        }
    }

    // MARK: 流水筛选 chips（全部 / 消耗 / 兑换 / 初始 / 返还）

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.xs) {
                ForEach(LedgerFilter.allCases) { filter in
                    Button {
                        kindFilter = filter
                        SoundCenter.shared.select()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: filter.systemImage)
                                .font(Theme.display(.caption2, weight: .semibold))
                            Text(filter.rawValue)
                                .font(Theme.display(.caption, weight: .medium))
                        }
                        .padding(.horizontal, Theme.Space.sm)
                        .padding(.vertical, 7)
                        .background {
                            ZStack {
                                if kindFilter == filter {
                                    Capsule().fill(Theme.brandGradient)
                                } else {
                                    Capsule().fill(.ultraThinMaterial)
                                }
                            }
                        }
                        .overlay(
                            Capsule().stroke(
                                kindFilter == filter
                                    ? Color.white.opacity(0.30)
                                    : (scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10)),
                                lineWidth: 1
                            )
                        )
                        .foregroundStyle(kindFilter == filter ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 1)
        }
    }

    // MARK: 流水空态

    @ViewBuilder
    private var ledgerEmptyState: some View {
        if store.data.ledger.isEmpty {
            EmptyStateView(
                systemImage: "tray.fill",
                title: "还没有额度流水",
                message: "产生调用或兑换兑换码后，这里会按时间倒序记录每一笔入账与消耗。"
            )
        } else {
            EmptyStateView(
                systemImage: "line.3.horizontal.decrease.circle",
                title: "没有匹配的流水",
                message: "换个类型或关键字试试，也可以重置当前筛选。",
                action: {
                    kindFilter = .all
                    searchText = ""
                },
                actionTitle: "重置筛选"
            )
        }
    }

    // MARK: 单条流水（原生列表行：材质圆角背景 + 自制间距 + 轻触觉）

    private func ledgerRow(_ entry: QuotaLedgerEntry) -> some View {
        let income = entry.kind.isIncome
        return HStack(spacing: Theme.Space.sm) {
            // 类型图标
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                    .fill(entry.kind.chipColor.opacity(0.18))
                Image(systemName: entry.kind.systemImage)
                    .font(Theme.display(.caption, weight: .semibold))
                    .foregroundStyle(entry.kind.chipColor)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.channelName ?? entry.model ?? entry.note ?? "本地账户")
                    .font(Theme.display(.subheadline, weight: .semibold))
                    .lineLimit(1)
                if !entry.subtitleLine.isEmpty {
                    Text(entry.subtitleLine)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: Theme.Space.xs) {
                    Text(entry.date, format: .dateTime.month().day().hour().minute())
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.tertiary)
                    TagChip(text: entry.kind.chipText, color: entry.kind.chipColor)
                }
            }

            Spacer(minLength: Theme.Space.xs)

            VStack(alignment: .trailing, spacing: 3) {
                Text("\(entry.amount >= 0 ? "+" : "-")\(Theme.formatQuota(abs(entry.amount), inUSD: inUSD))")
                    .font(Theme.mono(.subheadline, weight: .bold))
                    .foregroundStyle(income ? Theme.success : Theme.danger)
                Text(income ? "入账" : "消耗")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Theme.Space.xs)
        // 原生列表行：自制精致间距 + 玻璃材质行背景 + 隐藏分隔线
        .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: Theme.Space.sm, bottom: Theme.Space.xs, trailing: Theme.Space.sm))
        .listRowBackground(
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .listRowSeparator(.hidden)
        .contentShape(Rectangle())
        .onTapGesture { SoundCenter.shared.tap() }
    }
}

// MARK: - 兑换码卡片（生成 / 列表 / 兑换）

/// 兑换码管理（one-api user_redemption）：生成区（数量 Stepper + 面额输入 + 快捷面额）、
/// 兑换码列表（等宽码 / 面额 / 状态 / 使用时间 / 系统滑行复制）、兑换区（兑换入账）。
/// 以 Section 形式直接嵌进额度页的 List：生成区 / 兑换区是 GlassCard 表单，列表是原生行。
struct RedemptionCodesView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    /// 生成 / 兑换结果 alert（由额度页统一弹出）
    @Binding var alert: QuotaAlert?

    /// 面额快捷选项
    private struct QuickQuota: Identifiable {
        let label: String
        let value: Double
        var id: String { label }
    }

    @State private var generateCount = 5            // 数量 Stepper：1...100
    @State private var quotaInput = "500000"        // 每个面额（1 美元 = 500,000 额度）
    @State private var redeemInput = ""
    @State private var lastGenerated: [RedemptionCode] = []
    @State private var copiedID: RedemptionCode.ID?

    /// 面额快捷选项（1 美元 = 500,000 额度）
    private let quickQuotas: [QuickQuota] = [
        QuickQuota(label: "$0.1", value: 50_000),
        QuickQuota(label: "$1", value: 500_000),
        QuickQuota(label: "$5", value: 2_500_000),
        QuickQuota(label: "$10", value: 5_000_000),
        QuickQuota(label: "$50", value: 25_000_000)
    ]

    private var inUSD: Bool { store.data.settings.quotaInUSD }

    private var parsedQuota: Double? {
        let text = quotaInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let value = Double(text), value > 0 else { return nil }
        return value
    }

    /// 兑换码列表（新的在前）
    private var codes: [RedemptionCode] {
        store.data.redemptions.sorted { $0.createdAt > $1.createdAt }
    }

    private var unusedCount: Int {
        store.data.redemptions.reduce(0) { $1.status == .unused ? $0 + 1 : $0 }
    }

    /// 最近一批生成码的分享文本
    private var generatedText: String {
        lastGenerated
            .map { "\($0.code)  \(Theme.formatQuota($0.quota, inUSD: inUSD))" }
            .joined(separator: "\n")
    }

    // MARK: 分区（生成区 / 兑换码列表 / 兑换区，直接嵌进额度页的 List）

    @ViewBuilder
    var body: some View {
        generateSection
        codesSection
        redeemSection
    }

    // MARK: 生成区

    private var generateSection: some View {
        Section {
            generateCard
                .plainListRow()
        }
    }

    private var generateCard: some View {
        GlassCard(padding: Theme.Space.lg, tint: Theme.brandCyan) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "生成兑换码", systemImage: "gift.fill", color: Theme.brandCyan) {
                    Text("未使用 \(unusedCount)")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                // 数量
                HStack(spacing: Theme.Space.sm) {
                    Text("数量")
                        .font(Theme.display(.subheadline))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Theme.Space.xs)
                    Text("\(generateCount) 个")
                        .font(Theme.display(.subheadline, weight: .semibold))
                        .monospacedDigit()
                    Stepper("数量", value: $generateCount, in: 1 ... 100)
                        .labelsHidden()
                        .font(Theme.display(.subheadline, weight: .semibold))
                }

                // 每个面额
                HStack(spacing: Theme.Space.sm) {
                    Text("面额")
                        .font(Theme.display(.subheadline))
                        .foregroundStyle(.secondary)
                    TextField("500000", text: $quotaInput)
                        .font(Theme.mono(.subheadline, weight: .semibold))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity)
                    Text("额度点")
                        .font(Theme.display(.caption))
                        .foregroundStyle(.secondary)
                }

                // 面额快捷选项
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.xs) {
                        ForEach(quickQuotas) { item in
                            Button {
                                quotaInput = String(format: "%.0f", item.value)
                                SoundCenter.shared.select()
                            } label: {
                                Text(item.label)
                                    .font(Theme.display(.caption, weight: .medium))
                                    .padding(.horizontal, Theme.Space.sm)
                                    .padding(.vertical, 6)
                                    .background {
                                        ZStack {
                                            if parsedQuota == item.value {
                                                Capsule().fill(Theme.brandGradient)
                                            } else {
                                                Capsule().fill(.ultraThinMaterial)
                                            }
                                        }
                                    }
                                    .overlay(
                                        Capsule().stroke(
                                            parsedQuota == item.value
                                                ? Color.white.opacity(0.30)
                                                : (scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10)),
                                            lineWidth: 1
                                        )
                                    )
                                    .foregroundStyle(parsedQuota == item.value ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 1)
                }

                if let quota = parsedQuota {
                    Text("每个 ≈ \(Theme.formatQuota(quota, inUSD: true)) · \(generateCount) 个共 \(Theme.formatQuota(quota * Double(generateCount), inUSD: inUSD))")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                } else {
                    Text("请输入大于 0 的面额（1 美元 = 500,000 额度）")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(Theme.warning)
                }

                // 生成 + 分享
                HStack(spacing: Theme.Space.sm) {
                    Button {
                        generate()
                    } label: {
                        Label("生成兑换码", systemImage: "sparkles")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(parsedQuota == nil)

                    if !lastGenerated.isEmpty {
                        ShareLink(item: generatedText) {
                            Label("分享", systemImage: "square.and.arrow.up")
                                .font(Theme.display(.headline))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(
                                    Capsule().stroke(
                                        scheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.10),
                                        lineWidth: 1
                                    )
                                )
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }
        }
    }

    // MARK: 兑换码列表

    private var codesSection: some View {
        Section {
            SectionHeader(title: "兑换码", systemImage: "ticket.fill", color: Theme.brandPurple) {
                Text("\(codes.count) 个")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
            .plainListRow()

            if codes.isEmpty {
                EmptyStateView(
                    systemImage: "ticket.fill",
                    title: "还没有兑换码",
                    message: "one-api 的兑换码可以发给自己或朋友；本地版只在本机生成、分享与兑换。"
                )
                .plainListRow()
            } else {
                ForEach(codes) { code in
                    codeRow(code)
                }
            }
        }
    }

    /// 单个兑换码：等宽码（可复制）/ 面额 / 状态 / 使用时间；尾随滑行提供「复制」
    private func codeRow(_ code: RedemptionCode) -> some View {
        HStack(spacing: Theme.Space.sm) {
            VStack(alignment: .leading, spacing: 4) {
                Text(code.code)
                    .font(Theme.mono(.subheadline, weight: .semibold))
                    .tracking(1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .textSelection(.enabled)
                HStack(spacing: Theme.Space.xs) {
                    Text(Theme.formatQuota(code.quota, inUSD: inUSD))
                        .font(Theme.mono(.caption, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let usedAt = code.usedAt {
                        HStack(spacing: 3) {
                            Image(systemName: "clock.fill")
                                .font(Theme.display(.caption2, weight: .semibold))
                            Text(usedAt, format: .dateTime.month().day().hour().minute())
                        }
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                    } else {
                        Text(code.createdAt, format: .dateTime.month().day())
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Spacer(minLength: Theme.Space.xs)

            StatusPill(text: code.status.rawValue, color: statusColor(code.status), filled: code.status == .expired)

            copyButton(code)
        }
        .padding(.horizontal, Theme.Space.xs)
        // 原生列表行：自制精致间距 + 玻璃材质行背景 + 隐藏分隔线
        .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: Theme.Space.sm, bottom: Theme.Space.xs, trailing: Theme.Space.sm))
        .listRowBackground(
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .listRowSeparator(.hidden)
        // 系统滑行操作：复制（删除兑换码暂无 store API，不新增删除逻辑）
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                copy(code)
            } label: {
                Label("复制", systemImage: "doc.on.doc")
            }
            .tint(Theme.brandBlue)
        }
    }

    private func statusColor(_ status: RedemptionStatus) -> Color {
        switch status {
        case .unused: return Theme.success
        case .used: return Theme.info
        case .expired: return Theme.danger
        }
    }

    /// 行内复制按钮（不用滑行也能复制）
    private func copyButton(_ code: RedemptionCode) -> some View {
        Button {
            copy(code)
        } label: {
            Image(systemName: copiedID == code.id ? "checkmark" : "doc.on.doc")
                .font(Theme.display(.caption, weight: .semibold))
                .foregroundStyle(copiedID == code.id ? Theme.success : Theme.brandCyan)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    /// 复制到剪贴板（UIPasteboard）+ 触觉确认
    private func copy(_ code: RedemptionCode) {
        UIPasteboard.general.string = code.code
        copiedID = code.id
        SoundCenter.shared.tap()
    }

    // MARK: 兑换区

    private var redeemSection: some View {
        Section {
            redeemCard
                .plainListRow()
        }
    }

    private var redeemCard: some View {
        GlassCard(padding: Theme.Space.lg, tint: Theme.success) {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "兑换", systemImage: "giftcard.fill", color: Theme.success)

                TextField("输入兑换码", text: $redeemInput)
                    .font(Theme.mono(.subheadline, weight: .medium))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.go)
                    .onSubmit { redeem() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Space.sm)
                    .glassRow(cornerRadius: Theme.Radius.chip)

                Button {
                    redeem()
                } label: {
                    Text("兑换")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(redeemInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Text("兑换后面额立即入账本地账户，并写入一条「兑换」流水（不区分大小写）。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 动作

    private func generate() {
        guard let quota = parsedQuota else { return }
        let codes = store.generateRedemptionCodes(count: generateCount, quota: quota)
        lastGenerated = codes
        SoundCenter.shared.send()
        alert = QuotaAlert(
            title: "已生成 \(codes.count) 个兑换码",
            message: "每个面额 \(Theme.formatQuota(quota, inUSD: inUSD))，共 \(Theme.formatQuota(quota * Double(codes.count), inUSD: inUSD))。",
            success: true
        )
    }

    private func redeem() {
        let target = redeemInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        do {
            let code = try store.redeem(target)
            redeemInput = ""
            SoundCenter.shared.success()
            alert = QuotaAlert(
                title: "兑换成功",
                message: "入账 \(Theme.formatQuota(code.quota, inUSD: inUSD))，当前剩余 \(Theme.formatQuota(store.data.account.remainQuota, inUSD: inUSD))。",
                success: true
            )
        } catch let error as DataStore.RedeemError {
            SoundCenter.shared.failure()
            alert = QuotaAlert(title: "兑换失败", message: error.errorDescription ?? "未知错误")
        } catch {
            SoundCenter.shared.failure()
            alert = QuotaAlert(title: "兑换失败", message: error.localizedDescription)
        }
    }
}

// MARK: - 列表行的原生间距（GlassCard 分区行 / 标题行 / 空态行共用）

private extension View {
    /// 透明行背景 + 隐藏系统分隔线 + 统一精致留白（insetGrouped 下与材质行外侧对齐）
    func plainListRow() -> some View {
        self
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: Theme.Space.sm, bottom: Theme.Space.xs, trailing: Theme.Space.sm))
    }
}

// MARK: - 流水类型的展示辅助

private extension LedgerKind {
    /// 标签短文案
    var chipText: String {
        switch self {
        case .initial: return "初始"
        case .consume: return "消耗"
        case .redeem: return "兑换"
        case .recharge: return "充值"
        case .refund: return "返还"
        }
    }

    var systemImage: String {
        switch self {
        case .initial: return "sparkles"
        case .consume: return "arrow.up.circle.fill"
        case .redeem: return "gift.fill"
        case .recharge: return "plus.circle.fill"
        case .refund: return "arrow.uturn.backward.circle.fill"
        }
    }

    var chipColor: Color {
        switch self {
        case .initial: return Theme.brandCyan
        case .consume: return Theme.danger
        case .redeem: return Theme.success
        case .recharge: return Theme.brandBlue
        case .refund: return Theme.warning
        }
    }
}

private extension QuotaLedgerEntry {
    /// 次要信息行：模型 · 令牌 · 备注
    var subtitleLine: String {
        var parts: [String] = []
        if let model, !model.isEmpty { parts.append("模型 \(model)") }
        if let tokenName, !tokenName.isEmpty { parts.append("令牌 \(tokenName)") }
        if let note, !note.isEmpty { parts.append(note) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 预览

#Preview {
    QuotaView()
        .environment(DataStore())
}