//
//  TokensView.swift
//  RabbitGateway
//
//  令牌管理：one-api「令牌 / Tokens」（token 表）的 1:1 本地移植。
//  对应后端表 token：名称、API Key（sk-…，可一键复制到剪贴板）、分组、
//  剩余额度 / 已用额度（无限额度）、有效期（过期即自动失效）、允许 / 禁止的
//  模型、启用开关。本地单一账户、无登录，数据只保存在本机沙盒。
//
//  【本轮 · iPhone App 增强：IP 限制 / 速率限制 / 额度周期重置】
//  one-api 的 token 表之外补上三组本地增强设置（写入 Token 既有字段，保存仍走
//  store.upsertToken / deleteToken，删除与保存的触觉反馈不变）：
//  - IP 限制（allowedIPs）：留空 = 不限制；支持 IPv4 / CIDR，如 192.168.1.0/24。
//    列表逐行展示 + 删除，底部「添加 IP 或 CIDR」输入框（键盘 .numbersAndPunctuation）。
//  - 速率限制：每分钟请求上限 RPM（rateLimitPerMin，0...600）与每分钟 Tokens 上限
//    TPM（tokenLimitPerMin，步进 1000，0...1_000_000）；0 = 不限，数值用等宽字体。
//  - 额度周期重置（quotaResetDay，1...28）：到日后令牌剩余额度恢复为「新令牌初始额度」，
//    当月只重置一次；重置记录（lastResetMonth，如 "2025-11"）存在本机，UI 只读展示。
//  令牌行信息展示：有限流时显示小胶囊「RPM 20」「TPM 5k」，有 IP 限制时显示
//  「IP 限制 N 条」，有周期重置时显示「每月 D 日重置 · 下次 2025-12」；无设置时不显示。
//
//  【本轮 · iOS 规范化改造（HIG 原生范式）】
//  - 主列表改为苹果原生范式：List + .listStyle(.insetGrouped) +
//    .scrollContentBackground(.hidden)，让品牌渐变背景透出；行背景统一
//    .listRowBackground(磨砂圆角) + .listRowInsets 控制行间距，
//    不再用 ScrollView + LazyVStack 手搓行。统计磁贴 / SectionHeader 仍是
//    GlassCard 分区，只是整体放进原生 List 的 Section。
//  - 搜索换成系统原生：.searchable(placement: .navigationBarDrawer(displayMode: .always))，
//    删掉自绘搜索框。
//  - 下拉刷新：.refreshable —— 令牌页刷新即重新读 store（@Observable 会即时反映）并重算统计。
//  - 原生滑动操作：.swipeActions(edge: .trailing) 删除（role: .destructive）；
//    .swipeActions(edge: .leading) 启用 / 停用。contextMenu 保留编辑 / 复制 Key / 删除。
//  - 大标题：.navigationTitle + 默认 large 显示模式；删掉 .inline 与
//    .toolbarBackground(.hidden) 旧写法，NavigationStack 保留。
//  - 触觉反馈：行点选 / 开关 / 复制 / 筛选用 SoundCenter.shared.tap() 或 .selection()，
//    删除 SoundCenter.shared.warning()，保存成功 SoundCenter.shared.success()。
//  - 动态字体：全部走 Theme.display(.textStyle) / Theme.mono(.textStyle)，不再写死字号。
//  - 编辑器 sheet 内部保持 ScrollView + GlassCard 表单，但 navigationTitle 同样走
//    大标题规范，保存 / 删除加触觉。
//

import SwiftUI
import UIKit

// MARK: - 每月额度重置的月份推算（展示用，格式与 DataStore.monthID 一致： "2025-11"）

/// 当前月份标识，如 "2025-11"
private func currentMonthID() -> String {
    let c = Calendar.current.dateComponents([.year, .month], from: Date())
    return String(format: "%04d-%02d", c.year ?? 1970, c.month ?? 1)
}

/// 下一个月份标识（12 月跨年：2025-12 → 2026-01）
private func nextMonthID(after monthID: String) -> String {
    let parts = monthID.split(separator: "-")
    let year = Int(parts.first ?? "") ?? 1970
    let month = parts.count > 1 ? (Int(parts[1]) ?? 1) : 1
    return month >= 12
        ? String(format: "%04d-%02d", year + 1, 1)
        : String(format: "%04d-%02d", year, month + 1)
}

/// 令牌的下次重置月份：本月还没重置过 → 本月；已重置过 → 下个月
private func nextResetMonth(for token: Token) -> String {
    let current = currentMonthID()
    guard let last = token.lastResetMonth, last == current else { return current }
    return nextMonthID(after: current)
}

/// IP / CIDR 输入是否为可识别格式（宽松校验：只过滤明显无法识别的字符）
private func isValidIPEntry(_ raw: String) -> Bool {
    let entry = raw.trimmingCharacters(in: .whitespaces)
    guard !entry.isEmpty else { return false }
    // 只允许 IPv4 / IPv6 地址与 CIDR 相关字符（数字、点、冒号、斜杠、十六进制字母）
    let allowed = CharacterSet(charactersIn: "0123456789abcdefABCDEF.:/")
    if entry.rangeOfCharacter(from: allowed.inverted) != nil { return false }
    if entry.contains("/") {
        let parts = entry.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let bits = Int(parts[1]), (0 ... 128).contains(bits) else { return false }
    }
    return true
}

// MARK: - 令牌列表

struct TokensView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.colorScheme) private var scheme

    @State private var keyword = ""
    @State private var filter: TokenFilter = .all
    @State private var editing: Token?
    @State private var pendingDelete: Token?
    @State private var toast: String?

    // 与 one-api 后台一致的查看维度
    enum TokenFilter: String, CaseIterable {
        case all = "全部"
        case usable = "可用"
        case expired = "已过期"

        var symbol: String {
            switch self {
            case .all: return "tray.full.fill"
            case .usable: return "checkmark.circle.fill"
            case .expired: return "exclamationmark.circle.fill"
            }
        }
    }

    private var tokens: [Token] { store.data.tokens }
    private var settings: Settings { store.data.settings }
    private var inUSD: Bool { settings.quotaInUSD }
    private var usableCount: Int { tokens.filter(\.isUsable).count }
    private var totalRemaining: Double { tokens.reduce(0) { $0 + $1.remainQuota } }

    private var filtered: [Token] {
        var list = tokens
        let k = keyword.trimmingCharacters(in: .whitespaces).lowercased()
        if !k.isEmpty {
            // 系统搜索覆盖名称与 Key（Key 打码展示，这里用完整值匹配）
            list = list.filter { $0.name.lowercased().contains(k) || $0.key.lowercased().contains(k) }
        }
        switch filter {
        case .all: break
        case .usable: list = list.filter(\.isUsable)
        case .expired: list = list.filter(\.isExpired)
        }
        return list.sorted { $0.createdAt > $1.createdAt }
    }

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

    var body: some View {
        NavigationStack {
            List {
                // 品牌头部：兔子标识 + 概览（大标题由导航栏承担）
                Section {
                    DashboardHeroHeader(title: "令牌", subtitle: "\(tokens.count) 个令牌 · 本地可用 · 可设 IP / 速率 / 周期重置")
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: Theme.Space.xs, bottom: 0, trailing: Theme.Space.xs))
                }

                // 统计磁贴（GlassCard 分区）
                Section {
                    stats
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: Theme.Space.sm, bottom: Theme.Space.xs, trailing: Theme.Space.sm))
                }

                // 筛选（全部 / 可用 / 已过期）
                Section {
                    filterBar
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: Theme.Space.sm, bottom: Theme.Space.xs, trailing: Theme.Space.sm))
                }

                // 令牌主列表（原生 List 行）
                Section {
                    if filtered.isEmpty {
                        emptyState
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    } else {
                        ForEach(filtered) { token in
                            tokenRow(token)
                                .listRowBackground(glassRowBackground)
                                .listRowInsets(rowInsets)
                                .listRowSeparator(.hidden)
                                // 右滑：删除（destructive）
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        SoundCenter.shared.tap()
                                        pendingDelete = token
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                                // 左滑：启用 / 停用
                                .swipeActions(edge: .leading) {
                                    Button {
                                        toggleEnabled(token)
                                    } label: {
                                        Label(
                                            token.enabled ? "停用" : "启用",
                                            systemImage: token.enabled ? "pause.circle" : "play.circle"
                                        )
                                    }
                                    .tint(token.enabled ? Theme.warning : Theme.success)
                                }
                                // 长按：编辑 / 复制 Key / 删除
                                .contextMenu {
                                    Button {
                                        SoundCenter.shared.tap()
                                        editing = token
                                    } label: {
                                        Label("编辑", systemImage: "pencil")
                                    }
                                    Button {
                                        copyKey(token)
                                    } label: {
                                        Label("复制 API Key", systemImage: "doc.on.doc")
                                    }
                                    Button(role: .destructive) {
                                        pendingDelete = token
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                } header: {
                    SectionHeader(title: "令牌", systemImage: "key.fill", color: Theme.brandPurple) {
                        Text("\(filtered.count) / \(tokens.count)")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    footer
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                // 下拉刷新 = 重新读 store（@Observable 会即时反映）并重算统计
                SoundCenter.shared.tap()
                _ = store.stats()
                showToast("已刷新")
            }
            // 系统原生搜索（导航栏抽屉样式，常驻显示）
            .searchable(
                text: $keyword,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索令牌…"
            )
            .navigationTitle(L10nText("nav.tokens"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        SoundCenter.shared.tap()
                        editing = newToken()
                    } label: {
                        Label("新增令牌", systemImage: "plus")
                            .font(Theme.display(.subheadline, weight: .semibold))
                    }
                }
            }
            .sheet(item: $editing) { token in
                TokenEditorSheet(token: token)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .confirmationDialog(
                "删除令牌",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除「\(pendingDelete?.name.isEmpty == false ? pendingDelete?.name ?? "" : "未命名令牌")」", role: .destructive) {
                    if let token = pendingDelete {
                        SoundCenter.shared.warning()
                        store.deleteToken(id: token.id)
                        showToast("已删除「\(token.name.isEmpty ? "未命名令牌" : token.name)」")
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            } message: {
                Text("删除后不可恢复，使用该 Key 的请求将立即失效。")
            }
        }
        .overlay(alignment: .bottom) {
            toastView
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: toast ?? "")
    }

    // MARK: 顶部统计卡

    private var stats: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: Theme.Space.sm),
                GridItem(.flexible(), spacing: Theme.Space.sm),
                GridItem(.flexible(), spacing: Theme.Space.sm)
            ],
            spacing: Theme.Space.sm
        ) {
            StatTile(title: "令牌总数", value: "\(tokens.count)", systemImage: "key.fill", tint: Theme.brandPurple)
            StatTile(title: "可用令牌", value: "\(usableCount)", systemImage: "checkmark.circle.fill", tint: Theme.success)
            StatTile(title: "总剩余额度", value: Theme.formatQuota(totalRemaining, inUSD: inUSD), systemImage: "dollarsign.circle.fill", tint: Theme.info)
        }
    }

    // MARK: 筛选

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.sm) {
                ForEach(TokenFilter.allCases, id: \.self) { item in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            filter = item
                            SoundCenter.shared.select()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.symbol)
                                .font(Theme.display(.caption, weight: .semibold))
                            Text(item.rawValue)
                                .font(Theme.display(.caption, weight: .medium))
                        }
                        .padding(.horizontal, Theme.Space.sm)
                        .padding(.vertical, 7)
                        .background {
                            if filter == item {
                                Capsule().fill(Theme.brandGradient)
                            } else {
                                Capsule().fill(.ultraThinMaterial)
                            }
                        }
                        .overlay(Capsule().stroke(Theme.glassBorder(scheme), lineWidth: 1))
                        .foregroundStyle(filter == item ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    // MARK: 空状态 / 页脚

    @ViewBuilder
    private var emptyState: some View {
        if tokens.isEmpty {
            EmptyStateView(
                systemImage: "key.fill",
                title: "还没有令牌",
                message: "令牌是本地客户端调用网关的凭证。创建后即可用于试式调试，支持分组、额度上限、有效期、IP / 速率限制与每月额度重置。",
                action: { editing = newToken() },
                actionTitle: "新增令牌"
            )
        } else {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: "没有匹配的令牌",
                message: "换个关键词或筛选条件试试。"
            )
        }
    }

    private var footer: some View {
        Text("RabbitGateway 1.0 (1) · iOS 17+ · 令牌功能参考 one-api (MIT) 移植")
            .font(Theme.display(.caption2))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, Theme.Space.sm)
    }

    // MARK: 列表行

    private func tokenRow(_ token: Token) -> some View {
        HStack(alignment: .top, spacing: Theme.Space.md) {
            // 图标
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.squircle, style: .continuous)
                    .fill(Theme.brandPurple.opacity(0.20))
                Image(systemName: "key.fill")
                    .font(Theme.display(.footnote, weight: .semibold))
                    .foregroundStyle(Theme.brandPurple)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 4) {
                // 名称 + 状态
                HStack(spacing: Theme.Space.xs) {
                    Text(token.name.isEmpty ? "未命名令牌" : token.name)
                        .font(Theme.display(.subheadline, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: Theme.Space.xs)
                    statusPill(for: token)
                }

                // Key（打码）+ 复制
                HStack(spacing: Theme.Space.xs) {
                    Text(maskKey(token.key))
                        .font(Theme.mono(.footnote))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button {
                        copyKey(token)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(Theme.display(.caption, weight: .semibold))
                            .foregroundStyle(Theme.brandCyan)
                    }
                    .buttonStyle(.plain)
                }

                // 分组 / 允许模型数
                HStack(spacing: Theme.Space.xs) {
                    TagChip(text: token.group, color: Theme.brandPurple)
                    TagChip(
                        text: token.allowedModels.isEmpty ? "全部模型" : "\(token.allowedModels.count) 个模型",
                        color: Theme.brandCyan
                    )
                    Spacer(minLength: 0)
                }

                // 速率 / IP 限制 / 周期重置（无相关设置时整行不显示）
                restrictionRow(token)

                // 额度：剩余 / 已用
                HStack(spacing: Theme.Space.xs) {
                    Text(token.unlimitedQuota ? "无限额度" : "剩余 " + Theme.formatQuota(token.remainQuota, inUSD: inUSD))
                        .font(Theme.display(.caption, weight: .medium))
                        .foregroundStyle(token.unlimitedQuota || token.remainQuota > 0 ? Theme.success : Theme.danger)
                    Text("已用 " + Theme.formatQuota(token.usedQuota, inUSD: inUSD))
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                // 有效期
                expiryLabel(token)
            }

            // 行尾开关：启用 / 停用
            Toggle("", isOn: toggleBinding(token))
                .labelsHidden()
                .tint(Theme.brandBlue)
        }
        .padding(Theme.Space.md)
        .contentShape(Rectangle())
        .onTapGesture {
            SoundCenter.shared.tap()
            editing = token
        }
    }

    @ViewBuilder
    private func statusPill(for token: Token) -> some View {
        if token.isExpired {
            StatusPill(text: "已过期", color: Theme.danger)
        } else if !token.enabled {
            StatusPill(text: "禁用", color: Color.secondary)
        } else {
            StatusPill(text: "启用", color: Theme.success)
        }
    }

    // MARK: 限流 / IP 限制 / 周期重置 展示

    /// 限流小胶囊：语义标签 + 等宽数值（与 TagChip 同一视觉语言）
    private func limitCapsule(title: String, value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(Theme.display(.caption2, weight: .semibold))
            Text(value)
                .font(Theme.mono(.caption2))
        }
        .foregroundStyle(color)
        .padding(.horizontal, Theme.Space.sm)
        .padding(.vertical, 4)
        .background(Capsule().fill(color.opacity(0.14)))
        .overlay(Capsule().stroke(color.opacity(0.30), lineWidth: 1))
    }

    /// 令牌的三组上限设置展示：无设置时不渲染
    @ViewBuilder
    private func restrictionRow(_ token: Token) -> some View {
        let hasLimit = token.rateLimitPerMin > 0 || token.tokenLimitPerMin > 0 || !token.allowedIPs.isEmpty
        if hasLimit || token.quotaResetDay > 0 {
            VStack(alignment: .leading, spacing: 6) {
                if hasLimit {
                    HStack(spacing: Theme.Space.xs) {
                        if token.rateLimitPerMin > 0 {
                            limitCapsule(title: "RPM", value: "\(token.rateLimitPerMin)", color: Theme.warning)
                        }
                        if token.tokenLimitPerMin > 0 {
                            limitCapsule(title: "TPM", value: Theme.formatTokenCount(token.tokenLimitPerMin), color: Theme.warning)
                        }
                        if !token.allowedIPs.isEmpty {
                            limitCapsule(title: "IP 限制", value: "\(token.allowedIPs.count) 条", color: Theme.brandCyan)
                        }
                        Spacer(minLength: 0)
                    }
                }
                if token.quotaResetDay > 0 {
                    HStack(spacing: Theme.Space.xs) {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(Theme.display(.caption2))
                        Text("每月 \(token.quotaResetDay) 日重置")
                            .font(Theme.display(.caption2, weight: .medium))
                        Text("· 下次 \(nextResetMonth(for: token))")
                            .font(Theme.mono(.caption2))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Theme.info)
                }
            }
        }
    }

    @ViewBuilder
    private func expiryLabel(_ token: Token) -> some View {
        if let expiredAt = token.expiredAt {
            if token.isExpired {
                Label("已过期", systemImage: "exclamationmark.circle")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(Theme.danger)
            } else {
                let days = Calendar.current.dateComponents([.day], from: Date(), to: expiredAt).day ?? 0
                if days <= 7 {
                    Label(days <= 1 ? "即将过期" : "\(days) 天后过期", systemImage: "clock")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(Theme.warning)
                } else {
                    Label(expiredAt.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Label("永不过期", systemImage: "infinity")
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: 提示条

    @ViewBuilder
    private var toastView: some View {
        if let toast {
            Text(toast)
                .font(Theme.display(.subheadline, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, Theme.Space.lg)
                .padding(.vertical, Theme.Space.sm)
                .background(Theme.brandGradient, in: Capsule())
                .shadow(color: Theme.brandBlue.opacity(0.40), radius: 14, y: 6)
                .padding(.bottom, Theme.Space.xl)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: 辅助

    private func newToken() -> Token {
        Token(name: "", key: "", group: "default", remainQuota: settings.initialTokenQuota)
    }

    private func maskKey(_ key: String) -> String {
        guard key.count > 10 else { return String(repeating: "•", count: max(1, key.count)) }
        return key.prefix(6) + "…" + key.suffix(4)
    }

    /// 行内开关绑定：切换即写入 store 并给轻触觉
    private func toggleBinding(_ token: Token) -> Binding<Bool> {
        Binding(
            get: { token.enabled },
            set: { newValue in
                var updated = token
                updated.enabled = newValue
                store.upsertToken(updated)
                SoundCenter.shared.tap()
            }
        )
    }

    /// 左滑「启用 / 停用」动作
    private func toggleEnabled(_ token: Token) {
        var updated = token
        updated.enabled.toggle()
        store.upsertToken(updated)
        SoundCenter.shared.tap()
    }

    private func copyKey(_ token: Token) {
        UIPasteboard.general.string = token.key
        SoundCenter.shared.tap()
        showToast("已复制")
    }

    private func showToast(_ message: String) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { toast = message }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if toast == message {
                await MainActor.run {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { toast = nil }
                }
            }
        }
    }
}

// MARK: - 令牌编辑器（新增 / 编辑同一表单；sheet 内保持 GlassCard 表单）

struct TokenEditorSheet: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State var draft: Token
    @State private var quotaText: String
    @State private var hasExpiry: Bool
    @State private var expiryDate: Date
    @State private var keyCopied = false
    @State private var ipInput = ""      // IP / CIDR 输入框
    @State private var ipHint: String?    // 输入格式提示（可识别 / 重复）

    init(token: Token) {
        _draft = State(initialValue: token)
        _quotaText = State(initialValue: String(format: "%.0f", token.remainQuota))
        _hasExpiry = State(initialValue: token.expiredAt != nil)
        _expiryDate = State(initialValue: token.expiredAt ?? Date().addingTimeInterval(30 * 86_400))
    }

    private var isNew: Bool { store.token(id: draft.id) == nil }

    /// 允许 / 禁止模型的来源：所有渠道 models 汇总去重排序
    private var allModels: [String] {
        var set = Set<String>()
        for channel in store.data.channels { set.formUnion(channel.models) }
        return set.sorted()
    }

    private var parsedQuota: Double {
        let cleaned = quotaText.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: "")
        return max(0, Double(cleaned) ?? draft.remainQuota)
    }

    /// 带触觉反馈的开关绑定（HIG：开关切换给一次轻触觉）
    private func hapticToggle(_ value: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { value.wrappedValue },
            set: { newValue in
                value.wrappedValue = newValue
                SoundCenter.shared.tap()
            }
        )
    }

    // MARK: 周期重置开关（quotaResetDay 为唯一真源）

    /// 每月自动重置额度：开启时落到 quotaResetDay 的 1...28，关闭置 0
    private var resetEnabled: Binding<Bool> {
        Binding(
            get: { draft.quotaResetDay > 0 },
            set: { on in
                draft.quotaResetDay = on ? 1 : 0
                SoundCenter.shared.tap()
            }
        )
    }

    // MARK: IP 限制输入

    private var trimmedIPInput: String {
        ipInput.trimmingCharacters(in: .whitespaces)
    }

    private var canAddIP: Bool {
        isValidIPEntry(trimmedIPInput)
    }

    private func addIP() {
        let entry = trimmedIPInput
        guard isValidIPEntry(entry) else {
            ipHint = "格式无法识别，试试 192.168.1.0/24"
            SoundCenter.shared.warning()
            return
        }
        if draft.allowedIPs.contains(entry) {
            ipHint = "该地址已在列表中"
            SoundCenter.shared.warning()
            return
        }
        draft.allowedIPs.append(entry)
        draft.allowedIPs.sort()
        ipInput = ""
        ipHint = nil
        SoundCenter.shared.tap()
    }

    private func removeIP(at index: Int) {
        guard draft.allowedIPs.indices.contains(index) else { return }
        draft.allowedIPs.remove(at: index)
        SoundCenter.shared.tap()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    if !isNew, !draft.key.isEmpty { keyCard }
                    basicsCard
                    quotaCard
                    expiryCard
                    ipLimitCard
                    rateLimitCard
                    quotaResetCard
                    allowedCard
                    bannedCard

                    VStack(spacing: Theme.Space.sm) {
                        Button {
                            save()
                        } label: {
                            Text(isNew ? "创建令牌" : "保存修改")
                                .font(Theme.display(.headline))
                        }
                        .buttonStyle(PrimaryButtonStyle())

                        if !isNew {
                            Button(role: .destructive) {
                                SoundCenter.shared.warning()
                                store.deleteToken(id: draft.id)
                                dismiss()
                            } label: {
                                Text("删除令牌")
                                    .font(Theme.display(.subheadline))
                                    .foregroundStyle(Theme.danger)
                            }
                        }
                    }
                    .padding(.top, Theme.Space.xs)
                }
                .padding(Theme.Space.lg)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            // 大标题规范：sheet 标题同样走 large 显示模式
            .navigationTitle(isNew ? "新增令牌" : "编辑令牌")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .font(Theme.display(.subheadline))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .font(Theme.display(.subheadline, weight: .semibold))
                }
            }
        }
    }

    // MARK: Key（仅编辑时可见，创建后不可修改）

    private var keyCard: some View {
        GlassCard(padding: Theme.Space.md) {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                SectionHeader(title: "API Key", systemImage: "key.fill", color: Theme.brandCyan)
                HStack(spacing: Theme.Space.sm) {
                    Text(maskKey(draft.key))
                        .font(Theme.mono(.footnote))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: Theme.Space.xs)
                    Button(keyCopied ? "已复制" : "复制") { copyKey() }
                        .font(Theme.display(.caption, weight: .medium))
                        .foregroundStyle(keyCopied ? Theme.success : Theme.brandBlue)
                        .buttonStyle(.plain)
                }
                Text("API Key 创建后不可修改，可用于任意 OpenAI 兼容客户端。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 基本信息

    private var basicsCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "基本信息", systemImage: "tag.fill", color: Theme.brandBlue)

                field(title: "名称") {
                    TextField("例如：iPhone 调试", text: $draft.name)
                        .font(Theme.display(.subheadline))
                        .autocorrectionDisabled()
                        .padding(Theme.Space.sm)
                        .glassRow(cornerRadius: Theme.Radius.chip)
                }

                field(title: "分组") {
                    Menu {
                        ForEach(store.data.groups, id: \.id) { group in
                            Button {
                                draft.group = group.name
                                SoundCenter.shared.select()
                            } label: {
                                if draft.group == group.name {
                                    Label("\(group.name) · \(String(format: "%.1f", group.rate))×", systemImage: "checkmark")
                                } else {
                                    Text("\(group.name) · \(String(format: "%.1f", group.rate))×")
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: Theme.Space.sm) {
                            Image(systemName: "square.grid.2x2")
                                .foregroundStyle(Theme.brandPurple)
                            Text(draft.group.isEmpty ? "default" : draft.group)
                                .font(Theme.display(.subheadline, weight: .medium))
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(Theme.display(.caption))
                                .foregroundStyle(.secondary)
                        }
                        .padding(Theme.Space.sm)
                        .glassRow(cornerRadius: Theme.Radius.chip)
                    }
                }

                Toggle(isOn: hapticToggle($draft.enabled)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("启用令牌")
                            .font(Theme.display(.subheadline))
                        Text("关闭后该 Key 立即停用（状态显示为禁用）")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(Theme.brandBlue)
            }
        }
    }

    // MARK: 额度

    private var quotaCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "额度", systemImage: "dollarsign.circle.fill", color: Theme.success)

                Toggle(isOn: hapticToggle($draft.unlimitedQuota)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("无限额度")
                            .font(Theme.display(.subheadline))
                        Text("开启后该令牌不受额度上限约束")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(Theme.brandBlue)

                if draft.unlimitedQuota {
                    Label("该令牌为无限额度", systemImage: "infinity")
                        .font(Theme.display(.caption))
                        .foregroundStyle(Theme.success)
                } else {
                    field(title: "额度上限（500,000 额度点 = 1 美元）") {
                        TextField("500000", text: $quotaText)
                            .font(Theme.display(.subheadline))
                            .keyboardType(.numberPad)
                            .autocorrectionDisabled()
                            .padding(Theme.Space.sm)
                            .glassRow(cornerRadius: Theme.Radius.chip)
                    }
                    HStack(spacing: Theme.Space.xs) {
                        Text("≈ \(Theme.formatQuota(parsedQuota, inUSD: true))")
                            .font(Theme.display(.caption, weight: .medium))
                            .foregroundStyle(Theme.success)
                        Text("1 美元 = 500,000 额度")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: 有效期

    private var expiryCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "有效期", systemImage: "hourglass", color: Theme.warning)

                Toggle(isOn: hapticToggle(Binding(get: { !hasExpiry }, set: { hasExpiry = !$0 }))) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("永不过期")
                            .font(Theme.display(.subheadline))
                        Text("关闭后可指定该令牌的自动失效时间")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(Theme.brandBlue)

                if hasExpiry {
                    DatePicker("过期时间", selection: $expiryDate, displayedComponents: [.dateAndTime])
                        .font(Theme.display(.subheadline))
                        .tint(Theme.brandBlue)
                    Text("到期后状态变为「已过期」，Key 自动失效。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                } else {
                    HStack {
                        Label("该令牌永不过期", systemImage: "infinity")
                            .font(Theme.display(.caption))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("设置过期时间") {
                            hasExpiry = true
                            SoundCenter.shared.tap()
                        }
                        .font(Theme.display(.caption, weight: .medium))
                        .foregroundStyle(Theme.brandBlue)
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: IP 限制（allowedIPs：留空 = 不限制）

    private var ipLimitCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "IP 限制", systemImage: "network", color: Theme.brandCyan) {
                    if !draft.allowedIPs.isEmpty {
                        Button("清空") {
                            draft.allowedIPs = []
                            SoundCenter.shared.tap()
                        }
                        .font(Theme.display(.caption2, weight: .medium))
                        .foregroundStyle(Theme.danger)
                        .buttonStyle(.plain)
                    }
                }

                Text("留空 = 不限制；支持 IPv4 / CIDR，如 192.168.1.0/24。只允许列出的来源地址使用该 Key。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)

                if draft.allowedIPs.isEmpty {
                    Text("尚未添加 IP，所有客户端都可使用该 Key。")
                        .font(Theme.display(.caption))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: Theme.Space.xs) {
                        ForEach(Array(draft.allowedIPs.indices), id: \.self) { index in
                            HStack(spacing: Theme.Space.sm) {
                                Text(draft.allowedIPs[index])
                                    .font(Theme.mono(.footnote))
                                    .lineLimit(1)
                                Spacer(minLength: Theme.Space.xs)
                                Button {
                                    removeIP(at: index)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .font(Theme.display(.subheadline))
                                        .foregroundStyle(Theme.danger)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, Theme.Space.sm)
                            .padding(.vertical, Theme.Space.xs)
                            .glassRow(cornerRadius: Theme.Radius.chip)
                        }
                    }
                }

                HStack(spacing: Theme.Space.sm) {
                    TextField("添加 IP 或 CIDR", text: $ipInput)
                        .font(Theme.mono(.subheadline))
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.done)
                        .onSubmit { addIP() }
                        .padding(Theme.Space.sm)
                        .glassRow(cornerRadius: Theme.Radius.chip)

                    Button("添加") { addIP() }
                        .font(Theme.display(.subheadline, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, Theme.Space.md)
                        .padding(.vertical, Theme.Space.sm)
                        .background {
                            if canAddIP {
                                Capsule().fill(Theme.brandGradient)
                            } else {
                                Capsule().fill(Color.secondary.opacity(0.25))
                            }
                        }
                        .disabled(!canAddIP)
                }

                if let ipHint {
                    Text(ipHint)
                        .font(Theme.display(.caption2))
                        .foregroundStyle(Theme.warning)
                }
            }
        }
    }

    // MARK: 速率限制（RPM / TPM，0 = 不限）

    private var rateLimitCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "速率限制", systemImage: "speedometer", color: Theme.warning) {
                    Text((draft.rateLimitPerMin > 0 || draft.tokenLimitPerMin > 0) ? "已启用" : "未启用")
                        .font(Theme.display(.caption2))
                        .foregroundStyle((draft.rateLimitPerMin > 0 || draft.tokenLimitPerMin > 0) ? Theme.warning : Color.secondary)
                }

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Stepper(value: $draft.rateLimitPerMin, in: 0 ... 600) {
                        HStack(spacing: Theme.Space.xs) {
                            Text("每分钟请求上限")
                                .font(Theme.display(.subheadline))
                            Spacer(minLength: Theme.Space.xs)
                            Text(draft.rateLimitPerMin == 0 ? "不限" : "\(draft.rateLimitPerMin) RPM")
                                .font(Theme.mono(.caption))
                                .foregroundStyle(draft.rateLimitPerMin == 0 ? Color.secondary : Theme.warning)
                        }
                    }
                    .tint(Theme.brandBlue)
                    .onChange(of: draft.rateLimitPerMin) { SoundCenter.shared.tap() }
                    Text("该 Key 每分钟最多发起的请求数；0 = 不限。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Stepper(value: $draft.tokenLimitPerMin, in: 0 ... 1_000_000, step: 1000) {
                        HStack(spacing: Theme.Space.xs) {
                            Text("每分钟 Tokens 上限")
                                .font(Theme.display(.subheadline))
                            Spacer(minLength: Theme.Space.xs)
                            Text(draft.tokenLimitPerMin == 0 ? "不限" : "\(Theme.formatTokenCount(draft.tokenLimitPerMin)) TPM")
                                .font(Theme.mono(.caption))
                                .foregroundStyle(draft.tokenLimitPerMin == 0 ? Color.secondary : Theme.warning)
                        }
                    }
                    .tint(Theme.brandBlue)
                    .onChange(of: draft.tokenLimitPerMin) { SoundCenter.shared.tap() }
                    Text("该 Key 每分钟消耗的 Tokens 总量上限，步进 1000；0 = 不限。")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: 额度周期重置（quotaResetDay 1...28，0 = 不重置）

    private var quotaResetCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "额度周期重置", systemImage: "arrow.clockwise.circle.fill", color: Theme.info) {
                    Text(draft.quotaResetDay > 0 ? "已开启" : "未开启")
                        .font(Theme.display(.caption2))
                        .foregroundStyle(draft.quotaResetDay > 0 ? Theme.info : Color.secondary)
                }

                Toggle(isOn: hapticToggle(resetEnabled)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("每月自动重置额度")
                            .font(Theme.display(.subheadline))
                        Text("关闭后额度只随调用消耗，不会按月恢复")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(Theme.brandBlue)

                if draft.quotaResetDay > 0 {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Stepper(value: $draft.quotaResetDay, in: 1 ... 28) {
                            HStack(spacing: Theme.Space.xs) {
                                Text("重置日")
                                    .font(Theme.display(.subheadline))
                                Spacer(minLength: Theme.Space.xs)
                                Text("每月 \(draft.quotaResetDay) 日")
                                    .font(Theme.mono(.caption))
                                    .foregroundStyle(Theme.info)
                            }
                        }
                        .tint(Theme.brandBlue)
                        .onChange(of: draft.quotaResetDay) { SoundCenter.shared.tap() }

                        Text("到日后令牌剩余额度恢复为「新令牌初始额度」，当月只重置一次；重置记录存在本机。")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)

                        HStack(spacing: Theme.Space.xs) {
                            Text(lastResetText(draft.lastResetMonth))
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                            Text("· 下次 \(nextResetMonth(for: draft))")
                                .font(Theme.mono(.caption2))
                                .foregroundStyle(Theme.info)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    /// 上次重置月份的人读文案（无记录时说明本机尚未重置过）
    private func lastResetText(_ month: String?) -> String {
        guard let month, !month.isEmpty else { return "尚未在本机重置过" }
        return "上次重置 \(month)"
    }

    // MARK: 允许的模型

    private var allowedCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "允许的模型", systemImage: "checkmark.seal.fill", color: Theme.brandCyan) {
                    HStack(spacing: Theme.Space.sm) {
                        Text("\(draft.allowedModels.count)/\(allModels.count)")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                        Button("全部允许") {
                            draft.allowedModels = []
                            SoundCenter.shared.tap()
                        }
                            .font(Theme.display(.caption2, weight: .medium))
                            .foregroundStyle(Theme.brandCyan)
                            .buttonStyle(.plain)
                    }
                }

                if allModels.isEmpty {
                    Text("当前没有可选模型。所有渠道里的模型汇总去重后会出现在这里；留空表示允许该令牌访问全部模型。")
                        .font(Theme.display(.caption))
                        .foregroundStyle(.secondary)
                } else {
                    modelChips(
                        models: allModels,
                        selected: draft.allowedModels,
                        tint: Theme.brandCyan,
                        toggle: { model in toggleAllowed(model) }
                    )
                }
            }
        }
    }

    // MARK: 禁止的模型（可选）

    private var bannedCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                SectionHeader(title: "禁止的模型（可选）", systemImage: "nosign", color: Theme.danger) {
                    HStack(spacing: Theme.Space.sm) {
                        Text("\(draft.bannedModels.count)")
                            .font(Theme.display(.caption2))
                            .foregroundStyle(.secondary)
                        if !draft.bannedModels.isEmpty {
                            Button("清空") {
                                draft.bannedModels = []
                                SoundCenter.shared.tap()
                            }
                                .font(Theme.display(.caption2, weight: .medium))
                                .foregroundStyle(Theme.danger)
                                .buttonStyle(.plain)
                        }
                    }
                }

                if allModels.isEmpty {
                    Text("暂无可选模型。")
                        .font(Theme.display(.caption))
                        .foregroundStyle(.secondary)
                } else {
                    modelChips(
                        models: allModels,
                        selected: draft.bannedModels,
                        tint: Theme.danger,
                        toggle: { model in toggleBanned(model) }
                    )
                }

                Text("禁止的模型优先级更高：即使允许列表为空（全部允许），被禁止的模型依然不可用。")
                    .font(Theme.display(.caption2))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 片段

    private func field<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Theme.display(.caption2))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func modelChips(
        models: [String],
        selected: [String],
        tint: Color,
        toggle: @escaping (String) -> Void
    ) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: Theme.Space.xs)], spacing: Theme.Space.xs) {
            ForEach(models, id: \.self) { model in
                let isOn = selected.contains(model)
                Button {
                    toggle(model)
                } label: {
                    HStack(spacing: 4) {
                        if isOn {
                            Image(systemName: "checkmark")
                                .font(Theme.display(.caption2, weight: .bold))
                        }
                        Text(model)
                            .lineLimit(1)
                    }
                    .font(Theme.display(.caption2))
                    .padding(.horizontal, Theme.Space.sm)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        if isOn {
                            Capsule().fill(tint.opacity(0.22))
                        } else {
                            Capsule().fill(.ultraThinMaterial)
                        }
                    }
                    .overlay(Capsule().stroke(tint.opacity(isOn ? 0.55 : 0.18), lineWidth: 1))
                    .foregroundStyle(isOn ? tint : Color.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 动作

    private func toggleAllowed(_ model: String) {
        SoundCenter.shared.tap()
        if draft.allowedModels.contains(model) {
            draft.allowedModels.removeAll { $0 == model }
        } else {
            draft.allowedModels.append(model)
            draft.allowedModels.sort()
        }
    }

    private func toggleBanned(_ model: String) {
        SoundCenter.shared.tap()
        if draft.bannedModels.contains(model) {
            draft.bannedModels.removeAll { $0 == model }
        } else {
            draft.bannedModels.append(model)
            draft.bannedModels.sort()
        }
    }

    private func maskKey(_ key: String) -> String {
        guard key.count > 10 else { return String(repeating: "•", count: max(1, key.count)) }
        return key.prefix(6) + "…" + key.suffix(4)
    }

    private func copyKey() {
        UIPasteboard.general.string = draft.key
        SoundCenter.shared.tap()
        keyCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            keyCopied = false
        }
    }

    private func save() {
        if isNew {
            // createToken 自动生成 key 与初始额度，再用草稿覆盖其余字段
            var token = store.createToken(name: draft.name, group: draft.group)
            token.unlimitedQuota = draft.unlimitedQuota
            if !draft.unlimitedQuota { token.remainQuota = parsedQuota }
            token.expiredAt = hasExpiry ? expiryDate : nil
            token.allowedModels = draft.allowedModels
            token.bannedModels = draft.bannedModels
            token.enabled = draft.enabled
            // 本轮三组设置：IP 限制 / 速率限制 / 额度周期重置
            token.allowedIPs = draft.allowedIPs
            token.rateLimitPerMin = draft.rateLimitPerMin
            token.tokenLimitPerMin = draft.tokenLimitPerMin
            token.quotaResetDay = draft.quotaResetDay
            store.upsertToken(token)
        } else {
            var token = draft
            if !token.unlimitedQuota { token.remainQuota = parsedQuota }
            token.expiredAt = hasExpiry ? expiryDate : nil
            // draft 已带 allowedIPs / rateLimitPerMin / tokenLimitPerMin / quotaResetDay
            // （lastResetMonth 保留原值，只读展示）
            store.upsertToken(token)
        }
        // 保存成功：系统成功触觉确认
        SoundCenter.shared.success()
        dismiss()
    }
}

#Preview {
    NavigationStack {
        TokensView()
            .environment(DataStore())
    }
}